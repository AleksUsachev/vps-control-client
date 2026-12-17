import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_vless/flutter_vless.dart';
import 'runtime_diagnostics.dart';

abstract class DesktopBackend {
  Future<void> initialize();
  Future<bool> requestPermission();
  Future<String> start(String name,String config);
  Future<void> stop();
  Future<String> version();
  Future<String> snapshot();
  Future<bool> idleConfirmed();
  Future<void> dispose();
}
DesktopBackend createDesktopBackend(void Function(VlessStatus) status) =>
    Platform.isWindows ? WindowsBackend(status) : LinuxBackend(status);

class WindowsBackend implements DesktopBackend {
  late final FlutterVless core;
  VlessConnectionState current=VlessConnectionState.unknown;
  bool clean=false,initialized=false,stopping=false;
  final void Function(VlessStatus) onStatus;
  WindowsBackend(this.onStatus) {
    core=FlutterVless(options:const VlessOptions(
      reconnect:ReconnectOptions(enabled:true),
      protection:ProtectionOptions(killSwitch:KillSwitchPolicy.platformDefault),
    ),onStatusChanged:(s){
      current=s.connectionState;
      if(current!=VlessConnectionState.disconnected)clean=false;
      onStatus(current==VlessConnectionState.disconnected&&!clean&&!stopping?VlessStatus(state:'UNKNOWN'):s);
    });
  }
  @override Future<void> initialize()async{
    if(!initialized){await core.initializeVless();initialized=true;}
    // Recover this app's previous policy on cold start. WFP cleanup is native,
    // never a global firewall or route reset. No start is possible before this.
    await stop();
  }
  @override Future<bool> requestPermission()=>core.requestPermission();
  @override Future<String> start(String name,String config)async{
    clean=false;
    final r=await core.startVlessWithReport(remark:name,config:config,proxyOnly:false);
    return 'PREPARE: ${r.scope.name} · CORE: ${r.coreCheck.name}';
  }
  @override Future<void> stop()async{
    clean=false;stopping=true;
    try{
    await core.stopVless();
    final timer=Stopwatch()..start();
    while(current!=VlessConnectionState.disconnected&&timer.elapsed< const Duration(seconds:5)){
      await Future<void>.delayed(const Duration(milliseconds:100));
    }
    clean=current==VlessConnectionState.disconnected;
    if(!clean)throw StateError('stop not confirmed');
    onStatus(VlessStatus(state:'DISCONNECTED'));
    }finally{stopping=false;}
  }
  @override Future<String> version()=>core.getCoreVersion();
  @override Future<String> snapshot()=>core.getProviderDebugSnapshot();
  @override Future<bool> idleConfirmed()async=>clean&&current==VlessConnectionState.disconnected;
  @override Future<void> dispose()async{}
}

class LinuxBackend implements DesktopBackend {
  final void Function(VlessStatus) onStatus;
  LinuxBackend(this.onStatus);
  Socket? _socket;
  StreamSubscription<String>? _stream;
  final _pending=<int,Completer<Map<String,dynamic>>>{};
  Timer? _timer;
  bool _polling=false,_closing=false,_opening=false;
  int _id=0;
  bool _clean=false;
  String _diagnostic='SERVICE_UNAVAILABLE';
  static const _address='/run/vcc-client.sock';
  @override Future<void> initialize()async{
    await _connect();
    await _rpc('status');
    _timer?.cancel();
    _timer=Timer.periodic(const Duration(seconds:1),(_)=>unawaited(_poll()));
  }
  Future<void> _connect()async {
    if(_socket!=null)return;
    if(_opening||_closing)throw StateError('service unavailable');
    _opening=true;
    try{
      final s=await Socket.connect(InternetAddress(_address,type:InternetAddressType.unix),0,timeout:const Duration(seconds:3));
      if(_closing){s.destroy();throw StateError('closed');}
      _socket=s;
      _stream=s.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen(
        (line){if(_socket!=s)return;try{
          final r=jsonDecode(line) as Map<String,dynamic>;
          final c=_pending.remove(r['id']);
          if(c!=null&&!c.isCompleted)c.complete(r);
        }catch(_){_lost(s);}},onError:(Object _)=>_lost(s),onDone:()=>_lost(s),cancelOnError:true);
    }finally{_opening=false;}
  }
  void _lost(Socket s){
    if(_socket!=s)return;
    _socket=null;s.destroy();unawaited(_stream?.cancel());_stream=null;_clean=false;
    for(final c in _pending.values){if(!c.isCompleted)c.completeError(StateError('service unavailable'));}
    _pending.clear();
    _diagnostic='SERVICE_DISCONNECTED';
    if(!_closing)onStatus(VlessStatus(state:'UNKNOWN'));
  }
  Future<Map<String,dynamic>> _rpc(String op,{Object? config})async{
    await _connect();
    final s=_socket!;final id=++_id;final c=Completer<Map<String,dynamic>>();
    _pending[id]=c;
    try{
      s.writeln(jsonEncode({'id':id,'op':op,if(config!=null)'config':config}));
      final response=await c.future.timeout(Duration(seconds:op=='start'?40:8));
      final report=response['result'];
      if(report is! Map<String,dynamic>)throw const FormatException('native reply');
      _apply(report);
      // Preserve the native start cause even after the mandatory clean stop.
      if(response['error']!=null)throw PlatformException(code:linuxNativeFailureCode(response['error']));
      return report;
    }on TimeoutException{
      // Closing the lease forces the service to tear down, including a late start.
      _lost(s);rethrow;
    }finally{_pending.remove(id);}
  }
  void _apply(Map<String,dynamic> r){
    final state=r['state'];
    final d=r['diagnostic'];
    _diagnostic=d is String&&RegExp(r'^[A-Z_]{1,60}$').hasMatch(d)?d:'UNKNOWN';
    _clean=state=='DISCONNECTED';
    int n(String key)=>r[key] is int&&(r[key] as int)>=0?r[key] as int:0;
    onStatus(VlessStatus(state:const ['CONNECTED','CONNECTING','DISCONNECTING','DISCONNECTED'].contains(state)?state as String:'UNKNOWN',
      duration:n('duration'),download:n('download'),upload:n('upload'),downloadSpeed:n('downloadSpeed'),uploadSpeed:n('uploadSpeed')));
  }
  Future<void> _poll()async{
    if(_closing||_polling||_pending.isNotEmpty||_opening)return;
    _polling=true;
    try{await _rpc('status');}
    catch(_){_clean=false;onStatus(VlessStatus(state:'UNKNOWN'));}
    finally{_polling=false;}
  }
  @override Future<bool> requestPermission()async=>_socket!=null;
  @override Future<String> start(String name,String config)async{
    _clean=false;
    onStatus(VlessStatus(state:'CONNECTING'));
    await _rpc('start',config:jsonDecode(config));
    return _diagnostic;
  }
  @override Future<void> stop()async{await _rpc('stop');if(!_clean)throw StateError('cleanup unconfirmed');}
  @override Future<String> version()async=>'26.11.9 · TUN';
  @override Future<String> snapshot()async=>_diagnostic;
  @override Future<bool> idleConfirmed()async=>_clean;
  @override Future<void> dispose()async{
    _closing=true;_timer?.cancel();
    final s=_socket;if(s!=null)_lost(s);
  }
}
