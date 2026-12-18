import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_vless/flutter_vless.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:window_manager/window_manager.dart';
import 'package:tray_manager/tray_manager.dart';
import 'desktop_backend.dart';
import 'desktop_preferences.dart';
import 'desktop_qr.dart';
import 'profiles.dart';
import 'profile_store.dart';
import 'profile_presentation.dart';
import 'exit_country.dart';
import 'runtime_diagnostics.dart';
import 'secure_store.dart';
import 'cloud_control.dart';
import 'localization.dart';
import 'vcc_ui.dart';

const appVersion='1.0.14';
Future<void> main(List<String> args)async{
  WidgetsFlutterBinding.ensureInitialized();
  // Only the installed Windows launcher invokes the same native stop path
  // after process exit. No GUI or profile access in recovery mode.
  if(Platform.isWindows&&args.contains('--recover')){
    final backend=WindowsBackend((_) {});
    try{await backend.initialize().timeout(const Duration(seconds:35));exit(0);}
    catch(_){exit(12);}
  }
  await windowManager.ensureInitialized();
  await windowManager.setPreventClose(true);
  const options=WindowOptions(size:Size(480,760),minimumSize:Size(370,520),center:true,title:'VPS Control Client');
  unawaited(windowManager.waitUntilReadyToShow(options,()async{
    await windowManager.show();await windowManager.focus();
  }));
  runApp(ValueListenableBuilder<bool>(valueListenable:vccEnglish,builder:(_,english,child)=>MaterialApp(
    debugShowCheckedModeBanner:false,title:'VPS Control Client',theme:vccTheme(),home:child),child:const Home()));
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override State<Home> createState()=>_HomeState();
}
class _HomeState extends State<Home> with WidgetsBindingObserver,WindowListener,TrayListener {
  final store=ProfileStore();
  final secure=const DesktopSecureStore();
  final cabinetPreference=const CabinetPreference(DesktopSecureStore());
  final windowsAutostart=WindowsAutostart();
  bool? hideCabinet;
  bool cabinetBusy=false,cabinetLoading=false,autostartBusy=false;
  final settingsChanges=ValueNotifier<int>(0);
  AutostartState? autostartState;
  final portals=<int,Uri>{};
  final names=<int,String>{};
  final suppressed=<Uri>{};
  final samplesDown=<double>[],samplesUp=<double>[];
  late final DesktopBackend core;
  VlessStatus status=VlessStatus();
  final traffic=ValueNotifier<VlessStatus>(VlessStatus());
  bool ready=false,observed=false,busy=false,recovery=false,libraryLoading=true,libraryWritable=false;
  bool cloudOpen=false,settingsOpen=false,startPending=false;
  int nativeStopInFlight=0;
  bool get nativeStopPending=>nativeStopInFlight>0;
  int? activeProfile;
  bool initializing=false,quitting=false;
  final probeClients=<HttpClient>{};
  Future<void> trayQueue=Future<void>.value();
  int statusRevision=0;
  int operationRevision=0;
  final exits=ValueNotifier<Map<int,ExitIdentity>>(<int,ExitIdentity>{});
  int exitGeneration=0;
  int? queriedProfile;
  String diagnostic='',coreVersion='—',notice='',exitDiagnostic='not requested';
  Future<void> saveQueue=Future<void>.value();
  bool get connected=>observed&&status.connectionState==VlessConnectionState.connected;
  bool get idle=>ready&&observed&&status.connectionState==VlessConnectionState.disconnected&&!busy&&!startPending&&!nativeStopPending&&!recovery;
  bool get editable=>idle&&libraryWritable&&!libraryLoading;
  bool get canPower=>!quitting&&ready&&!busy&&!startPending&&!nativeStopPending&&(idle?!libraryLoading&&store.selected!=null:observed||!libraryLoading);
  bool cloud(SavedProfile e)=>e.source!=null&&vccSubscription(e.source!)&&e.source!.pathSegments.length==2;
  String name(SavedProfile e)=>names[e.id]??'Профиль ${e.id}';
  String localized(String ru,String en)=>vccEnglish.value?en:ru;

  @override void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    core=createDesktopBackend(onNativeStatus);
    windowManager.addListener(this);
    trayManager.addListener(this);
    unawaited(loadLibrary());
    unawaited(loadCabinetPreference());
    unawaited(initVpn());
    updateTray();
  }
  @override void dispose(){
    exitGeneration++;for(final client in probeClients)client.close(force:true);probeClients.clear();
    exits.dispose();traffic.dispose();settingsChanges.dispose();
    windowManager.removeListener(this);trayManager.removeListener(this);
    unawaited(core.dispose());
    WidgetsBinding.instance.removeObserver(this);super.dispose();
  }
  void updateTray(){
    final state=recovery?'recovery':connected?'online':working?'working':'offline';
    final lang=vccEnglish.value;
    trayQueue=trayQueue.then((_)async{
      if(!mounted)return;
      try{
        await trayManager.setIcon('assets/tray/$state.${Platform.isWindows?"ico":"png"}');
        await trayManager.setContextMenu(Menu(items:[
          MenuItem(key:'show',label:lang?'Open':'Открыть'),
          MenuItem(key:'toggle',label:connected?(lang?'Disconnect':'Отключить VPN'):(lang?'Connect / restore':'Подключить / восстановить')),
          MenuItem.separator(),
          MenuItem(key:'quit',label:lang?'Quit':'Выход'),
        ]));
        if(Platform.isWindows)await trayManager.setToolTip('VPS Control Client');
      }catch(_){/* GNOME may not support tray; window remains available. */}
    });
  }
  @override void onTrayIconMouseDown(){unawaited(showWindow());}
  @override void onTrayIconRightMouseDown(){if(Platform.isWindows)unawaited(trayManager.popUpContextMenu());}
  @override void onTrayMenuItemClick(MenuItem item){
    if(item.key=='show')unawaited(showWindow());
    if(item.key=='toggle'&&canPower)unawaited(toggle());
    if(item.key=='quit')unawaited(quit());
  }
  Future<void> showWindow()async{await windowManager.show();await windowManager.focus();}
  @override void onWindowClose(){unawaited(quit());}
  Future<void> quit()async{
    if(quitting)return;quitting=true;
    try{
      // Do not race a late native start with a new stop.
      final clock=Stopwatch()..start();
      while((busy||startPending||nativeStopPending)&&clock.elapsed< const Duration(seconds:20)){
        await Future<void>.delayed(const Duration(milliseconds:100));
      }
      if(busy||startPending||nativeStopPending){
        showNotice(localized('Дождитесь завершения операции VPN.','Wait for the VPN operation to finish.'));return;
      }
      if(ready&&!idle){await stopVpn();}
      // Linux releases the lease when the socket closes. Windows' installed
      // launcher runs native recovery after every UI exit, including failure.
      await core.dispose();await trayManager.destroy().catchError((_){});await windowManager.destroy();
    }finally{quitting=false;}
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    // Foreground observation only; native service owns recovery.
    if(state==AppLifecycleState.resumed){
      unawaited(reconcileIdle());
      if(connected){if(exitDiagnostic=="unavailable")queriedProfile=null;maybeProbeExit();}
    }
  }
  void onNativeStatus(VlessStatus s){
    if(!mounted)return;
    statusRevision++;
    final wasConnected=connected;
    final stateChanged=!observed||status.connectionState!=s.connectionState;
    void apply(){
      status=s;observed=true;
      if(s.connectionState==VlessConnectionState.disconnected){
        recovery=false;activeProfile=null;samplesDown.clear();samplesUp.clear();
      }else if(s.connectionState==VlessConnectionState.connected){
        if(!wasConnected){samplesDown.clear();samplesUp.clear();}
        samplesDown.add(s.downloadSpeed.toDouble());samplesUp.add(s.uploadSpeed.toDouble());
        if(samplesDown.length>30)samplesDown.removeAt(0);
        if(samplesUp.length>30)samplesUp.removeAt(0);
      }
    }
    if(stateChanged){setState(apply);updateTray();}else{apply();}
    if(s.connectionState==VlessConnectionState.connected||stateChanged)traffic.value=s;
    if(wasConnected!=connected){
      if(!connected)invalidateExitProbe();
      else if(!busy&&!startPending)maybeProbeExit();
    }
  }
  Future<void> initVpn()async{
    if(initializing||ready)return;
    initializing=true;
    try{
      await core.initialize().timeout(const Duration(seconds:40));
      if(!mounted)return;
      setState((){ready=true;notice='';});
      unawaited(reconcileIdle());updateTray();
      try{final v=await core.version().timeout(const Duration(seconds:5));if(mounted)setState(()=>coreVersion=v);}catch(_){}
    }catch(_){if(mounted)setState(()=>notice=localized('VPN-служба недоступна. Проверьте установку приложения.','VPN service unavailable. Check the installation.'));}
    finally{initializing=false;if(mounted)setState((){});}
  }
  // Confirm only native-owned network cleanup.
  // Read only our own manager; do not touch any other VPN or its configuration.
  Future<bool> confirmedOwnedIdle()async{
    try{return await core.idleConfirmed().timeout(const Duration(seconds:3));}
    catch(_){return false;}
  }
  Future<void> reconcileIdle()async{
    if(!ready||busy||startPending||nativeStopPending)return;
    final revision=statusRevision,operation=operationRevision;
    if(!await confirmedOwnedIdle()||!mounted||busy||startPending||nativeStopPending||
       revision!=statusRevision||operation!=operationRevision)return;
    onNativeStatus(VlessStatus(state:'DISCONNECTED'));
  }
  void invalidateExitProbe(){for(final client in probeClients)client.close(force:true);probeClients.clear();exitGeneration++;queriedProfile=null;exitDiagnostic='not requested';}
  void clearExit(int id){
    if(exits.value.containsKey(id))exits.value=Map.of(exits.value)..remove(id);
  }
  void maybeProbeExit(){
    final id=activeProfile;
    if(!connected||id==null||queriedProfile==id)return;
    queriedProfile=id;exitDiagnostic='pending';
    final generation=++exitGeneration;
    unawaited(resolveExit(id,generation));
  }
  bool currentExitProbe(int id,int generation)=>mounted&&connected&&activeProfile==id&&exitGeneration==generation;
  Future<void> resolveExit(int id,int generation)async{
    // Post-connect, bounded, and best effort. Never gates or tears down VPN.
    for(var attempt=0;attempt<2;attempt++){
      if(!currentExitProbe(id,generation))return;
      ExitIdentity? value;
      try{
        value=parseExitTrace(await probeTrace(domain:false));
      }catch(_){}
      if(!currentExitProbe(id,generation))return;
      if(value!=null){
        exitDiagnostic='confirmed';
        setState(()=>exits.value={...exits.value,id:value!});
        return;
      }
      if(attempt==0)await Future<void>.delayed(const Duration(seconds:1));
    }
    if(currentExitProbe(id,generation))exitDiagnostic='unavailable';
  }
  Widget profileName(SavedProfile e,{int maxLines=1,TextStyle? style,TextAlign? textAlign}){
    final observedExit=exits.value[e.id];
    return Row(mainAxisSize:MainAxisSize.min,children:[
      if(observedExit!=null)...[VccCountryFlag(country:observedExit.country,height:19),const SizedBox(width:7)],
      Flexible(child:Text(tr(name(e)),maxLines:maxLines,overflow:TextOverflow.ellipsis,style:style,textAlign:textAlign)),
    ]);
  }
  Future<String?> probeTrace({required bool domain})async{
    if(!connected)return null;
    final generation=exitGeneration;
    final client=HttpClient()..connectionTimeout=const Duration(seconds:4);
    // No application-level proxy or fallback; use the system route under VPN.
    client.findProxy=(_)=>'DIRECT';
    probeClients.add(client);
    try{
      final url=Uri.parse(domain?'https://www.cloudflare.com/cdn-cgi/trace':'https://1.1.1.1/cdn-cgi/trace');
      final req=await client.getUrl(url).timeout(const Duration(seconds:5));
      if(!mounted||!connected||generation!=exitGeneration){req.abort();return null;}
      req.followRedirects=false;
      final r=await req.close().timeout(const Duration(seconds:5));
      if(r.statusCode!=200)return null;
      final bytes=<int>[];
      await for(final b in r.timeout(const Duration(seconds:5))){
        if(!mounted||!connected||generation!=exitGeneration||bytes.length+b.length>4096)return null;
        bytes.addAll(b);
      }
      return utf8.decode(bytes);
    }finally{client.close(force:true);probeClients.remove(client);}
  }
  Future<void> openVpnSettings()async{
    if(!ready){await initVpn();return;}
    if(recovery||!observed||status.connectionState==VlessConnectionState.unknown){await stopVpn();return;}
    await showDialog<void>(context:context,builder:(c)=>AlertDialog(
      title:Text(localized('Защита сети','Network protection')),
      content:Text(Platform.isWindows?localized('Windows защищает трафик во время VPN. При остановке VCC снимает только собственную защиту.','Windows protects traffic during VPN. Stop releases only VCC protection.'):localized('Linux: при остановке, потере сети или завершении клиента удаляются маршруты VCC. Постоянная блокировка интернета не включается.','Linux: VCC routes are removed on stop, network loss or client exit. No persistent internet block is enabled.')),
      actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const VccText('Закрыть'))]));
  }
  void showNotice(String value){
    if(!mounted)return;
    setState(()=>notice=value);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content:VccText(value),duration:const Duration(seconds:3)));
  }
  Future<void> loadLibrary()async{
    try{
      final raw=await secure.read(profileLibraryKey);
      if(!mounted)return;
      if(raw!=null){
        final data=jsonDecode(raw);
        if(data is! Map<String,dynamic>||data['version']!=1||data['profiles'] is! Map<String,dynamic>)throw const FormatException('library');
        final candidate=ProfileStore()..restore(data['profiles'] as Map<String,dynamic>);
        final pn=<int,String>{},pp=<int,Uri>{},ss=<Uri>{};
        final oldNames=data['names'],oldPortals=data['portals'];
        for(final e in candidate.items){
          final n=oldNames is Map?oldNames['${e.id}']:null;
          if(n is String&&n.trim().isNotEmpty&&n.length<=48)pn[e.id]=n;
          final p=oldPortals is Map?oldPortals['${e.id}']:null;
          final u=p is String?Uri.tryParse(p):null;
          if(u!=null&&portalUrl(u)&&cloud(e))pp[e.id]=u;
        }
        final oldSuppressed=data['suppressed'];
        if(oldSuppressed is List){for(final v in oldSuppressed.whereType<String>()){final u=Uri.tryParse(v);if(u!=null&&vccSubscription(u))ss.add(u);}}
        store.restore(candidate.snapshot());names.addAll(pn);portals.addAll(pp);suppressed.addAll(ss);
        vccEnglish.value=data['language']=='en';
      }
      libraryWritable=true;
    }catch(_){if(mounted)notice=localized('Защищённое хранилище недоступно. Данные не перезаписаны.','Secure storage unavailable. Existing data was not overwritten.');}
    finally{if(mounted)setState(()=>libraryLoading=false);}
  }
  String snapshot()=>jsonEncode({'version':1,'language':vccEnglish.value?'en':'ru','profiles':store.snapshot(),'names':{for(final e in names.entries)'${e.key}':e.value},'portals':{for(final e in portals.entries)'${e.key}':e.value.toString()},'suppressed':suppressed.map((e)=>e.toString()).toList()});
  Future<void> saveLibrary(){
    if(!libraryWritable)return Future<void>.value();
    final raw=snapshot();
    saveQueue=saveQueue.then((_)async{
      try{await secure.write(profileLibraryKey,raw);}
      catch(_){if(mounted)setState((){libraryWritable=false;notice=localized('Не удалось сохранить изменения. Перезапустите приложение.','Could not save changes. Relaunch the app.');});}
    });
    return saveQueue;
  }
  void choose(int id){if(!editable)return;setState(()=>store.select(id));unawaited(saveLibrary());}

  Future<bool> importText(String text,{bool refresh=false})async{
    if(!editable)return false;
    setState((){busy=true;notice='';});
    try{
      final u=Uri.tryParse(text.trim());
      final portalInput=parsePortalInput(text);
      if(portalInput!=null||(u!=null&&['http','https'].contains(u.scheme)&&portalPath(u))){
        if(portalInput==null)throw const ImportFailure('Нужна защищённая ссылка кабинета vps-control.cc.');
        final link=portalInput.url;
        final e=store.selected;
        if(e==null||!cloud(e))throw const ImportFailure('Сначала импортируйте VPN-профиль VCC.');
        if(portals[e.id]!=link)await secure.remove(portalSessionKey(e.source!));
        if(!mounted)return false;
        setState((){portals[e.id]=link;suppressed.remove(e.source);});
      }else{
        final isHttp=u!=null&&['https','http'].contains(u.scheme);
        final data=isHttp?await fetchSubscription(u):null;
        final parsed=parseProfiles(data?.body??text);
        if(!mounted)return false;
        final previous=<Uri,Uri>{for(final e in store.items)if(e.source!=null&&portals[e.id]!=null)e.source!:portals[e.id]!};
        final oldConfigs={for(final e in store.items)e.id:e.profile.config};
        setState((){
          store.merge(parsed,source:isHttp?u:null,selectImported:!refresh);
          final ids=store.items.map((e)=>e.id).toSet();
          names.removeWhere((id,_)=>!ids.contains(id));
          portals.removeWhere((id,_)=>!ids.contains(id));
          exits.value=Map.of(exits.value)..removeWhere((id,_)=>!ids.contains(id)||store.items.any((e)=>e.id==id&&oldConfigs[id]!=e.profile.config));
          if(isHttp&&vccSubscription(u)&&!suppressed.contains(u)){
            final hint=data?.portal??previous[u];
            if(hint!=null){for(final e in store.items.where((e)=>cloud(e)&&e.source==u)){portals.putIfAbsent(e.id,()=>hint);}}
          }
          notice=localized('Профили обновлены','Profiles updated');
        });
      }
      await saveLibrary();return libraryWritable;
    }on ImportFailure catch(e){showNotice(e.message);}
    on HandshakeException{showNotice(localized('Ошибка TLS подписки','Subscription TLS error'));}
    on TimeoutException{showNotice(localized('Истекло время ожидания подписки','Subscription timed out'));}
    catch(_){showNotice(localized('Не удалось импортировать профиль','Could not import profile'));}
    finally{if(mounted)setState(()=>busy=false);updateTray();}
    return false;
  }
  Future<void> paste()async{if(!editable)return;final data=await Clipboard.getData(Clipboard.kTextPlain);if(data?.text!=null)await importText(data!.text!);}
  Future<void> input()async{
    if(!editable)return;
    String value='';
    final s=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const VccText('Подписка / JSON / ссылка'),content:TextField(onChanged:(v)=>value=v,maxLines:5,autocorrect:false,enableSuggestions:false),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const VccText('Отмена')),FilledButton(onPressed:()=>Navigator.pop(ctx,value),child:const VccText('Импорт'))]));
    if(s!=null)await importText(s);
  }
  Future<void> file()async{
    if(!editable)return;
    try{final f=await openFile(acceptedTypeGroups:[const XTypeGroup(label:'JSON / TXT',extensions:['json','txt'],mimeTypes:['application/json','text/plain'],uniformTypeIdentifiers:['public.json','public.plain-text'])]);if(f==null)return;if(await f.length()>maxImportBytes)throw const FormatException();await importText(await f.readAsString());}
    catch(_){showNotice(localized('Файл недоступен.','File unavailable.'));}
  }
  Future<void> scan()async{
    if(!editable)return;
    try{
      final f=await openFile(acceptedTypeGroups:[const XTypeGroup(label:'QR image',extensions:['png','jpg','jpeg'],mimeTypes:['image/png','image/jpeg'])]);
      if(f==null)return;
      if(await f.length()>8*1024*1024)throw const FormatException();
      final value=await compute(readQrImage,await f.readAsBytes());
      if(value==null)throw const FormatException();
      if(mounted)await importText(value);
    }catch(_){showNotice(localized('Не удалось прочитать QR-код из изображения.','Could not read QR code from image.'));}
  }
  Future<bool> deleteProfile(SavedProfile e)async{
    if(!editable)return false;
    final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const VccText('Удалить профиль?'),content:Text(name(e)),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const VccText('Отмена')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const VccText('Удалить'))]));
    if(yes!=true||!editable)return false;
    setState(()=>busy=true);
    try{
      if(cloud(e)&&!store.items.any((p)=>p.id!=e.id&&p.source==e.source))await secure.remove(portalSessionKey(e.source!));
      setState((){store.remove(e.id);names.remove(e.id);portals.remove(e.id);clearExit(e.id);});
      await saveLibrary();return true;
    }catch(_){showNotice(localized('Не удалось удалить профиль','Could not delete profile'));return false;}
    finally{if(mounted)setState(()=>busy=false);updateTray();}
  }
  Future<void> editProfile(SavedProfile e)async{
    if(!editable)return;
    final c=TextEditingController(text:name(e));
    final next=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const VccText('Название профиля'),content:TextField(controller:c,maxLength:48),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const VccText('Отмена')),FilledButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const VccText('Сохранить'))]));
    c.dispose();
    if(next==null||next.isEmpty||!editable)return;
    setState(()=>names[e.id]=next);await saveLibrary();
  }
  String? entryAddress(SavedProfile e){
    try{
      final addresses=<String>{};
      final decoded=jsonDecode(e.profile.config) as Map;
      for(final outbound in decoded['outbounds'] as List){
        if(outbound is! Map)continue;
        final settings=outbound['settings'];
        if(settings is! Map)continue;
        for(final key in ['vnext','servers']){
          final nodes=settings[key];if(nodes is! List)continue;
          for(final node in nodes){
            if(node is Map&&node['address'] is String)addresses.add(node['address'] as String);
          }
        }
      }
      return addresses.length==1?addresses.single:null;
    }catch(_){return null;}
  }
  Future<void> profileDetails(SavedProfile e)async{
    final controller=TextEditingController(text:const JsonEncoder.withIndent('  ').convert(jsonDecode(e.profile.config)));
    try{
      final result=await showDialog<String>(context:context,builder:(c)=>ValueListenableBuilder<Map<int,ExitIdentity>>(valueListenable:exits,builder:(_,identities,__)=>AlertDialog(
        title:profileName(e),
        content:SizedBox(width:440,child:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text(protocolLabel(e.profile.config)),
          if(entryAddress(e)!=null)Text('${localized("Вход","Entry")}: ${entryAddress(e)}',style:const TextStyle(color:muted)),
          if(exits.value[e.id]!=null)Text('${localized("Выход","Exit")}: ${exits.value[e.id]!.ip}',style:const TextStyle(color:muted)),
          const SizedBox(height:12),
          TextField(controller:controller,readOnly:!editable,minLines:5,maxLines:10,autocorrect:false,enableSuggestions:false,style:const TextStyle(fontFamily:'monospace',fontSize:12),decoration:const InputDecoration(labelText:'Xray JSON')),
        ]))),
        actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const VccText('Закрыть')),if(editable)FilledButton(onPressed:()=>Navigator.pop(c,controller.text),child:const VccText('Сохранить'))])));
      if(result==null||!editable)return;
      try{
        final config=jsonEncode(checkedConfig(result));
        if(store.replaceConfig(e.id,config)){setState(()=>clearExit(e.id));await saveLibrary();}
      }catch(_){showNotice(localized('Некорректный JSON','Invalid JSON'));}
    }finally{controller.dispose();}
  }
  Future<CloudRefreshResult> refresh(SavedProfile e)async{
    if(e.source==null||!editable)return CloudRefreshResult.failed;
    final old=store.snapshot();
    if(!await importText(e.source.toString(),refresh:true))return CloudRefreshResult.failed;
    return jsonEncode(old)==jsonEncode(store.snapshot())?CloudRefreshResult.unchanged:CloudRefreshResult.changed;
  }
  Future<void> openCloud(SavedProfile e)async{
    if(hideCabinet==true||cloudOpen||!cloud(e)||!libraryWritable)return;
    cloudOpen=true;
    try{
      await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>ValueListenableBuilder<Map<int,ExitIdentity>>(
        valueListenable:exits,builder:(_,identities,__){
        final exit=identities[e.id];
        return CloudControlPage(
        name:name(e),protocol:protocolLabel(e.profile.config),topology:'Тип не указан',
        localConfig:e.profile.config,localShare:e.profile.share,entry:entryAddress(e),exit:exit?.ip,country:exit?.country,
        isVcc:true,portal:portals[e.id],subscription:e.source,secureStore:secure,
        onRefresh:editable?()=>refresh(e):null,onEdit:editable?()=>profileDetails(e):null,onDelete:editable?()=>deleteProfile(e):null,
        onPortalChanged:(u){if(!mounted||!store.items.any((p)=>p.id==e.id))return;setState((){
          if(u==null){for(final p in store.items.where((p)=>p.source==e.source)){portals.remove(p.id);}suppressed.add(e.source!);}
          else if(portalUrl(u)){portals[e.id]=u;suppressed.remove(e.source);}
        });unawaited(saveLibrary());},
      );})));
    }finally{cloudOpen=false;}
  }
  Future<String> failureDiagnostic(Object error,String stage)async{
    String snapshot='';
    try{snapshot=await core.snapshot().timeout(const Duration(seconds:4));}catch(_){}
    final info=<String>['STAGE: $stage',runtimeFailureCategory(error.toString(),snapshot)];
    if(error is PlatformException)info.add('NATIVE CODE: ${safeNativeCode(error.code)}');
    final report=filteredSupportSnapshot(snapshot);if(report.isNotEmpty)info.add(report);
    return info.join('\n');
  }
  Future<bool> waitState(VlessConnectionState target,Duration limit)async{
    final clock=Stopwatch()..start();
    while(mounted&&clock.elapsed<limit){
      if(observed&&status.connectionState==target)return true;
      await Future<void>.delayed(const Duration(milliseconds:100));
    }
    return mounted&&observed&&status.connectionState==target;
  }
  Future<bool> stopAndConfirm()async{
    invalidateExitProbe();
    observed=false;
    nativeStopInFlight++;
    final operation=Future<void>.sync(core.stop);
    // A native stop can also settle late. Keep the start gate closed until
    // this invocation actually finishes, even when the UI timeout elapses.
    operation.then<void>((_){if(mounted)setState(()=>nativeStopInFlight--);else nativeStopInFlight--;},onError:(Object _,StackTrace __){if(mounted)setState(()=>nativeStopInFlight--);else nativeStopInFlight--;});
    await operation.timeout(const Duration(seconds:15));
    if(await waitState(VlessConnectionState.disconnected,const Duration(seconds:5)))return true;
    final revision=statusRevision;
    if(await confirmedOwnedIdle()&&mounted&&revision==statusRevision){
      onNativeStatus(VlessStatus(state:'DISCONNECTED'));
      return true;
    }
    return mounted&&observed&&status.connectionState==VlessConnectionState.disconnected;
  }
  Future<void> stopVpn()async{
    if(!ready||busy||startPending||nativeStopPending)return;
    operationRevision++;
    setState((){busy=true;recovery=true;notice='';});updateTray();
    try{
      final stopped=await stopAndConfirm();
      if(mounted)setState(()=>recovery=!stopped);
    }catch(e){final info=await failureDiagnostic(e,'STOP');if(mounted)setState((){diagnostic=info;recovery=!(observed&&status.connectionState==VlessConnectionState.disconnected);});}
    finally{if(mounted)setState(()=>busy=false);updateTray();}
  }
  Future<void> toggle()async{
    if(!canPower)return;
    if(!idle){await stopVpn();return;}
    final profile=store.selected;if(profile==null)return;
    operationRevision++;
    setState((){busy=true;diagnostic='';notice='';});updateTray();
    var stage='PERMISSION';var dispatched=false;
    try{
      // Native start performs preparation/validation once. No external IP,
      // DNS, IPv6 or HTTP readiness probe gates this user action.
      if(!await core.requestPermission()){showNotice(localized('Разрешение VPN не предоставлено','VPN permission was not granted'));return;}
      if(!mounted)return;
      if(!observed||status.connectionState!=VlessConnectionState.disconnected)throw StateError('state changed');
      stage='START';dispatched=true;observed=false;startPending=true;
      invalidateExitProbe();
      setState((){activeProfile=profile.id;clearExit(profile.id);});
      final start=core.start(name(profile),profile.profile.config);
      // A timeout does not cancel the native operation. Block a second start
      // until the first settles; clean up a late completion as well.
      try{
        final report=await start.timeout(const Duration(seconds:45));
        startPending=false;
        if(mounted)setState(()=>diagnostic=report);
      }on TimeoutException{
        // Stop now as well as after any late completion. Never permit a
        // new session until the original invocation and cleanup settle.
        final firstStop=stopAndConfirm().then<void>((_) {},onError:(Object _,StackTrace __){});
        unawaited(start.then<void>((_)async{await firstStop;await finishLateStart();},onError:(Object _,StackTrace __)async{await firstStop;await finishLateStart();}));
        rethrow;
      }catch(_){startPending=false;rethrow;}
      if(!await waitState(VlessConnectionState.connected,const Duration(seconds:25)))throw TimeoutException('native connection not confirmed');
      if(mounted&&connected){
        setState(()=>activeProfile=profile.id);
        maybeProbeExit();
      }
    }catch(e){
      if(dispatched&&!startPending){
        try{final stopped=await stopAndConfirm();if(mounted)setState(()=>recovery=!stopped);}catch(_){if(mounted)setState(()=>recovery=!(observed&&status.connectionState==VlessConnectionState.disconnected));}
      }
      final info=await failureDiagnostic(e,stage);
      if(mounted)setState((){diagnostic=info;notice=localized('Не удалось подключить VPN','Could not connect VPN');});
    }finally{if(mounted)setState(()=>busy=false);updateTray();}
  }
  Future<void> finishLateStart()async{
    // Do not allow another start while the late operation is being stopped.
    try{final stopped=await stopAndConfirm();if(mounted)setState(()=>recovery=!stopped);}
    catch(_){if(mounted)setState(()=>recovery=!(observed&&status.connectionState==VlessConnectionState.disconnected));}
    finally{if(mounted)setState(()=>startPending=false);updateTray();}
  }
  Future<String> vpnDomainHealth()async{
    if(!connected)return 'NOT_CONNECTED';
    final generation=exitGeneration;
    try{
      final result=await probeTrace(domain:true).timeout(const Duration(seconds:8));
      if(!mounted||!connected||exitGeneration!=generation)return 'SESSION_CHANGED';
      return parseExitTrace(result)!=null?'PASS':'HTTPS_UNAVAILABLE';
    }catch(_){return 'UNAVAILABLE';}
  }
  Future<void> diagnostics()async{
    // One foreground, bounded diagnostic. It never reconnects or changes state.
    final domainResult=vpnDomainHealth();
    String extra='';
    try{extra=filteredSupportSnapshot(await core.snapshot().timeout(const Duration(seconds:4)));}catch(_){}
    final domainHealth=await domainResult;
    if(!mounted)return;
    final report=['VPS Control Client $appVersion (73)','Xray $coreVersion','NATIVE: ${observed?status.connectionState.name:"unknown"}','EXIT COUNTRY: $exitDiagnostic','ROUTING: Xray profile / ${Platform.isWindows?"Wintun":"Linux TUN"}','DOMAIN PROBE: $domainHealth',Platform.isWindows?'WFP: native session protection':'FAIL OPEN: stop / lease expiry / network change',if(diagnostic.isNotEmpty)diagnostic,if(extra.isNotEmpty)extra].join('\n');
    await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const VccText('Диагностика'),content:SingleChildScrollView(child:SelectableText(report)),actions:[TextButton.icon(onPressed:()=>Clipboard.setData(ClipboardData(text:report)),icon:const Icon(Icons.copy),label:const VccText('Копировать')),TextButton(onPressed:()=>Navigator.pop(c),child:const VccText('Закрыть'))]));
  }
  void refreshSettings(){if(mounted)settingsChanges.value++;}
  Future<void> loadCabinetPreference()async{
    if(cabinetLoading)return;
    cabinetLoading=true;
    try{final hidden=await cabinetPreference.read();if(mounted)setState(()=>hideCabinet=hidden);}
    catch(_){if(mounted)setState(()=>hideCabinet=null);}
    finally{cabinetLoading=false;refreshSettings();}
  }
  Future<void> setCabinetHidden(bool hidden)async{
    if(cabinetBusy||hideCabinet==null)return;
    cabinetBusy=true;refreshSettings();
    try{
      await cabinetPreference.write(hidden);
      if(mounted)setState(()=>hideCabinet=hidden);
    }catch(_){if(mounted)showNotice(localized('Не удалось сохранить настройку кабинета.','Could not save the cabinet preference.'));}
    finally{cabinetBusy=false;refreshSettings();}
  }
  Future<void> readAutostart()async{
    if(autostartBusy)return;
    autostartBusy=true;refreshSettings();
    autostartState=await windowsAutostart.read();
    autostartBusy=false;refreshSettings();
  }
  Future<void> setAutostart(bool enabled)async{
    if(autostartBusy)return;
    autostartBusy=true;refreshSettings();
    autostartState=await windowsAutostart.write(enabled);
    autostartBusy=false;refreshSettings();
    if(mounted&&autostartState!=(enabled?AutostartState.enabled:AutostartState.disabled))
      showNotice(localized('Не удалось изменить автозапуск. Проверьте состояние в настройках.','Could not change startup. Check its state in Settings.'));
  }
  String autostartDescription(){
    if(autostartBusy)return localized('Проверяем состояние…','Checking status…');
    if(autostartState==AutostartState.differentAccount)
      return localized('Войдите под той же учётной записью администратора.','Sign in using the same administrator account.');
    if(autostartState==AutostartState.unavailable)
      return localized('Не удалось проверить автозапуск.','Could not check startup.');
    return localized('При входе в Windows · без подключения VPN','At Windows sign-in · without connecting VPN');
  }
  Future<void> settings()async{
    if(settingsOpen)return;settingsOpen=true;
    if(Platform.isWindows&&!autostartBusy)unawaited(readAutostart());
    if(hideCabinet==null)unawaited(loadCabinetPreference());
    try{
      await showModalBottomSheet<void>(context:context,isScrollControlled:true,backgroundColor:const Color(0xff151e36),builder:(c)=>ValueListenableBuilder<int>(valueListenable:settingsChanges,builder:(c,revision,child){
        return SafeArea(child:SingleChildScrollView(padding:const EdgeInsets.fromLTRB(20,18,20,20),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[const Expanded(child:VccText('Настройки',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold))),IconButton(onPressed:()=>Navigator.pop(c),icon:const Icon(Icons.close))]),
        const SizedBox(height:8),
        Row(children:[const Expanded(child:VccText('Язык')),ChoiceChip(label:const Text('Русский'),selected:!vccEnglish.value,onSelected:libraryWritable?(_)async{vccEnglish.value=false;updateTray();await saveLibrary();refreshSettings();}:null),const SizedBox(width:8),ChoiceChip(label:const Text('English'),selected:vccEnglish.value,onSelected:libraryWritable?(_)async{vccEnglish.value=true;updateTray();await saveLibrary();refreshSettings();}:null)]),
        const Divider(height:28),
        SwitchListTile(contentPadding:EdgeInsets.zero,
          secondary:const Icon(Icons.person_off_outlined),
          title:Text(localized('Скрыть кабинет клиента','Hide client cabinet')),
          value:hideCabinet==true,
          subtitle:hideCabinet==null?Text(cabinetLoading?localized('Загрузка…','Loading…'):localized('Настройка недоступна','Preference unavailable')):null,
          onChanged:hideCabinet!=null&&!cabinetBusy?setCabinetHidden:null),
        if(hideCabinet==null&&!cabinetLoading)
          Align(alignment:Alignment.centerRight,child:TextButton(onPressed:loadCabinetPreference,child:Text(localized('Повторить проверку','Retry')))),
        if(Platform.isWindows)...[
          SwitchListTile(contentPadding:EdgeInsets.zero,
            secondary:const Icon(Icons.power_settings_new),
            title:Text(localized('Автозапуск с системой','Launch at startup')),
            subtitle:Text(autostartDescription()),
            value:autostartState==AutostartState.enabled,
            onChanged:!autostartBusy&&(autostartState==AutostartState.enabled||autostartState==AutostartState.disabled)?
              setAutostart:null),
          if(!autostartBusy&&autostartState==AutostartState.unavailable)
            Align(alignment:Alignment.centerRight,child:TextButton(onPressed:readAutostart,child:Text(localized('Повторить проверку','Retry')))),
        ],
        const Divider(height:20),
        ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.shield_outlined),title:Text(localized('Защита сети','Network protection')),subtitle:Text(Platform.isWindows?localized('Системная защита Windows','Windows session protection'):localized('Без постоянной блокировки сети','No persistent network block')),trailing:const Icon(Icons.chevron_right),onTap:openVpnSettings),
        ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.info_outline),title:const VccText('Диагностика'),onTap:(){Navigator.pop(c);unawaited(diagnostics());}),
        const Text('VPS Control Client $appVersion · 73',style:TextStyle(color:muted,fontSize:12)),
      ])));}));
    }finally{settingsOpen=false;}
  }
  String speed(int bytes)=>'${(bytes*8/1000000).toStringAsFixed(1)} ${localized("Мбит/с","Mbps")}';
  String size(int bytes)=>'${(bytes/1048576).toStringAsFixed(2)} ${localized("МиБ","MiB")}';
  bool get nativeTransition=>observed&&(status.connectionState==VlessConnectionState.connecting||status.connectionState==VlessConnectionState.disconnecting);
  bool get working=>(!connected&&(busy||startPending||nativeTransition))||(!observed&&ready);
  @override Widget build(BuildContext context){
    final selected=store.selected;
    final active=connected;
    final lock=active&&Platform.isWindows;
    final shown=active?(selected?.id==activeProfile?selected:null):selected;
    final shieldColor=lock?const Color(0xfffbbf24):muted;
    return Scaffold(body:VccBackground(child:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:620),child:ListView(padding:const EdgeInsets.fromLTRB(16,12,16,24),children:[
      Row(children:[const VccMark(),const SizedBox(width:9),const Expanded(child:VccWordmark()),IconButton(onPressed:settings,icon:const Icon(Icons.settings_outlined,color:muted,size:26))]),
      const SizedBox(height:14),
      VccPanel(child:Column(children:[
        Row(children:[VccStatus(active:active,working:working,degraded:recovery||!ready||!observed||status.connectionState==VlessConnectionState.unknown,workingLabel:status.connectionState==VlessConnectionState.disconnecting||nativeStopPending?'ОТКЛЮЧЕНИЕ':'ПОДКЛЮЧЕНИЕ'),const Spacer(),ValueListenableBuilder<VlessStatus>(valueListenable:traffic,builder:(_,v,__)=>Text(active?'${v.duration~/3600}'.padLeft(2,'0')+':${(v.duration~/60%60).toString().padLeft(2,'0')}:${(v.duration%60).toString().padLeft(2,'0')}':appVersion,style:const TextStyle(color:muted,fontSize:12)))]),
        const SizedBox(height:23),VccPower(active:active,working:!active&&(busy||startPending||nativeStopPending||nativeTransition),recovery:recovery,onPressed:canPower?toggle:null),
        const SizedBox(height:22),
        if(shown==null)Text(active?localized('Активный профиль','Active profile'):localized('Выберите профиль','Choose a profile'),style:const TextStyle(fontWeight:FontWeight.w700,fontSize:19))
        else profileName(shown,maxLines:2,textAlign:TextAlign.center,style:const TextStyle(fontWeight:FontWeight.w700,fontSize:19)),
        const SizedBox(height:12),
        InkWell(onTap:openVpnSettings,borderRadius:BorderRadius.circular(10),child:Padding(padding:const EdgeInsets.all(8),child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.shield_outlined,color:shieldColor,size:18),const SizedBox(width:6),Flexible(child:Text(Platform.isLinux?localized("Kill Switch: выключен","Kill Switch: off"):lock?localized("Защита туннеля активна","Tunnel protection active"):idle?localized("Защита туннеля отключена","Tunnel protection off"):localized("Защита туннеля: состояние не подтверждено","Tunnel protection: unconfirmed"),style:TextStyle(color:shieldColor,fontSize:13),textAlign:TextAlign.center))]))),
        if(!busy&&!startPending&&!nativeStopPending&&(recovery||!ready||!observed||status.connectionState==VlessConnectionState.unknown))...[const SizedBox(height:8),Text(localized('Состояние VPN не подтверждено','VPN state not confirmed'),textAlign:TextAlign.center,style:const TextStyle(color:Colors.amber)),TextButton(onPressed:openVpnSettings,child:Text(localized(!ready?'Проверить VPN-службу':'Восстановить сеть',!ready?'Check VPN service':'Restore network')))],
        if(notice.isNotEmpty) Padding(padding:const EdgeInsets.only(top:6),child:Text(notice,textAlign:TextAlign.center,style:const TextStyle(color:muted,fontSize:12))),
        const SizedBox(height:16),
        ValueListenableBuilder<VlessStatus>(valueListenable:traffic,builder:(_,v,__)=>Row(children:[Expanded(child:VccMetric(icon:Icons.arrow_downward,label:'Загрузка',value:active?speed(v.downloadSpeed):'—',detail:active?size(v.download):'—',color:cyan,samples:samplesDown)),const SizedBox(width:10),Expanded(child:VccMetric(icon:Icons.arrow_upward,label:'Отдача',value:active?speed(v.uploadSpeed):'—',detail:active?size(v.upload):'—',color:violet,samples:samplesUp))])),
      ])),
      const SizedBox(height:12),
      VccPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const VccText('Профили',style:TextStyle(fontSize:17,fontWeight:FontWeight.w700)),const SizedBox(height:10),
        VccImportGrid(onPaste:editable?paste:null,onInput:editable?input:null,onFile:editable?file:null,onScan:editable?scan:null),
        if(libraryLoading)const Padding(padding:EdgeInsets.all(16),child:Center(child:CircularProgressIndicator())),
        if(!libraryLoading&&store.items.isEmpty)Padding(padding:const EdgeInsets.all(10),child:Text(localized('Нет профилей','No profiles'),style:const TextStyle(color:muted))),
        for(final e in store.items)ListTile(contentPadding:EdgeInsets.zero,leading:Icon(e.id==store.selectedId?Icons.radio_button_checked:Icons.radio_button_unchecked,color:e.id==store.selectedId?cyan:muted),title:profileName(e),subtitle:Text(protocolLabel(e.profile.config),maxLines:1,overflow:TextOverflow.ellipsis),onTap:editable?()=>choose(e.id):null,trailing:PopupMenuButton<String>(enabled:!busy,onSelected:(v)async{if(v=='details')await profileDetails(e);if(v=='rename')await editProfile(e);if(v=='delete')await deleteProfile(e);if(v=='refresh')await refresh(e);},itemBuilder:(_)=>[const PopupMenuItem(value:'details',child:VccText('Профиль')),PopupMenuItem(value:'rename',enabled:editable,child:const VccText('Переименовать')),if(e.source!=null)PopupMenuItem(value:'refresh',enabled:editable,child:const VccText('Обновить')),PopupMenuItem(value:'delete',enabled:editable,child:const VccText('Удалить'))])),
      ])),
      if(hideCabinet!=true)...[
        const SizedBox(height:12),
        CloudControlCard(eligible:selected!=null&&cloud(selected)&&libraryWritable,onOpen:selected!=null&&cloud(selected)?()=>openCloud(selected):null),
      ],
    ]))))));
  }
}

