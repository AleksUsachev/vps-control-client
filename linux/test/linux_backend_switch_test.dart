import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vless/flutter_vless.dart';
import 'package:vcc_client/desktop_backend.dart';

void main(){
  test('Unix socket switch drains outstanding heartbeat and does not poll while changing profile',()async{
    final dir=await Directory.systemTemp.createTemp('vcc-rpc-');
    final address='${dir.path}/control.sock';
    final server=await ServerSocket.bind(InternetAddress(address,type:InternetAddressType.unix),0);
    final events=<String>[], states=<VlessConnectionState>[];
    final heartbeatArrived=Completer<void>(), releaseHeartbeat=Completer<void>();
    final switchArrived=Completer<void>(), releaseSwitch=Completer<void>();
    final sockets=<Socket>[];
    String state='DISCONNECTED';
    var holdHeartbeat=true;
    final listener=server.listen((s){
      sockets.add(s);
      s.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen((line)async{
        final r=jsonDecode(line) as Map<String,dynamic>;
        final op=r['op'] as String;
        events.add(op);
        if(op=='status'&&state=='CONNECTED'&&holdHeartbeat){
          holdHeartbeat=false;heartbeatArrived.complete();await releaseHeartbeat.future;
        }
        if(op=='start'){state='CONNECTED';}
        if(op=='switch'){
          expect(r['config'],{'name':'B'});
          state='DISCONNECTED';switchArrived.complete();await releaseSwitch.future;state='CONNECTED';
        }
        if(op=='stop'){state='DISCONNECTED';}
        s.writeln(jsonEncode({'id':r['id'],'result':{'state':state,'diagnostic':'TEST_STATE'},'error':null}));
      });
    });
    final backend=LinuxBackend((s)=>states.add(s.connectionState),address:address,heartbeat:const Duration(milliseconds:20));
    try{
      await backend.initialize();
      await backend.start('A','{"name":"A"}');
      await heartbeatArrived.future.timeout(const Duration(seconds:3));
      final replacement=backend.switchProfile('B','{"name":"B"}');
      await Future<void>.delayed(const Duration(milliseconds:50));
      expect(events.where((e)=>e=='switch'),isEmpty);
      releaseHeartbeat.complete();
      await switchArrived.future.timeout(const Duration(seconds:3));
      final count=events.length;
      await Future<void>.delayed(const Duration(milliseconds:120));
      expect(events.length,count,reason:'no heartbeat or stop during replacement');
      releaseSwitch.complete();
      await replacement.timeout(const Duration(seconds:3));
      expect(states.last,VlessConnectionState.connected);
      expect(events.where((e)=>e=='switch').length,1);
      expect(events.where((e)=>e=='stop'),isEmpty);
      await backend.stop();
      expect(await backend.idleConfirmed(),isTrue);
    }finally{
      if(!releaseHeartbeat.isCompleted)releaseHeartbeat.complete();
      if(!releaseSwitch.isCompleted)releaseSwitch.complete();
      await backend.dispose();
      await listener.cancel();
      for(final s in sockets){s.destroy();}
      await server.close();await dir.delete(recursive:true);
    }
  });
}
