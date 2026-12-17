import 'guest_qr_assertions.dart';
import 'package:vcc_client/localization.dart';
import 'dart:async';
import 'dart:io';
import 'package:vcc_client/portal_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vcc_client/cloud_control.dart';
import 'package:vcc_client/secure_store.dart';
import 'package:vcc_client/vcc_ui.dart';

class MemorySecureStore implements SecureStore {
 final values=<String,String>{};
 @override Future<String?> read(String key)async=>values[key];
 @override Future<void> write(String key,String value)async{values[key]=value;}
 @override Future<void> remove(String key)async{values.remove(key);}
}
void main(){
 testWidgets('native login and authorized statistics without browser', (tester) async {
  await tester.binding.setSurfaceSize(const Size(800,1200));
  addTearDown(()=>tester.binding.setSurfaceSize(null));
  final t=List.filled(43,'a').join();final sub=Uri.parse('https://vps-control.cc/sub/$t');
  final calls=<String>[];
  await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:CloudControlPage(name:'QA',protocol:'VLESS',topology:'Каскад',entry:null,exit:null,country:null,isVcc:true,portal:Uri.parse('https://vps-control.cc/client/#'+List.filled(43,'b').join()),subscription:sub,onPortalChanged:(_){},transport:(op,body,cookie)async{
    calls.add(op);
    if(op=='login')return PortalReply(200,{'ok':true},[Cookie('vcc_portal_'+List.filled(32,'a').join(),t)..secure=true..httpOnly=true..path='/api/client-portal']);
    if(op=='read')return PortalReply(200,{'subscription':sub.toString(),'label':'QA verified','statistics_available':true});
    if(op=='statistics')return const PortalReply(200,{'available':true,'stats':{'down':1048576,'fresh':true}});
    return const PortalReply(200,{});
  })));
  final login=find.widgetWithText(FilledButton,'Войти');
  await tester.ensureVisible(login);await tester.enterText(find.byType(TextField),'QA password');await tester.pumpAndSettle();await tester.tap(login);await tester.pumpAndSettle();
  expect(find.text('Кабинет подтверждён сервером'),findsOneWidget);expect(calls,['login','read','statistics']);
  final stats=find.byTooltip('Получить статистику');await tester.ensureVisible(stats);await tester.pumpAndSettle();
  expect(find.text('1.05 МБ'),findsOneWidget);await tester.tap(stats);await tester.pumpAndSettle();
  expect(calls,['login','read','statistics','statistics']);
  vccEnglish.value=true;addTearDown(()=>vccEnglish.value=false);await tester.pumpAndSettle();
  expect(find.text('VCC Client Account'),findsOneWidget);
  expect(find.text('Personal statistics'),findsOneWidget);
  expect(find.text('Guests'),findsOneWidget);expect(find.text('History'),findsOneWidget);
  expect(find.text('1.05 MB'),findsOneWidget);
  expect(calls,['login','read','statistics','statistics']);
 });

 for(final failRead in [false,true]){
 testWidgets('B3 tabs, unchanged refresh and guest issuance refresh exactly once (read failure: $failRead)', (tester) async {
  await tester.binding.setSurfaceSize(const Size(800,1200));
  addTearDown(()=>tester.binding.setSurfaceSize(null));
  final t=List.filled(43,'a').join(),id=List.filled(24,'c').join();final sub=Uri.parse('https://vps-control.cc/sub/$t');
  final calls=<String>[];var created=false;var refreshes=0;
  final issueReply=Completer<void>();
  Map<String,dynamic> inventory()=>{'enabled':true,'friends_available':true,'issuance_available':true,'limits':{'max_guests':5,'max_days':30,'max_hourly_hours':24,'max_speed_mbps':10,'group_speed_mbps':60,'max_traffic_mb':0,'services':['all','youtube']},'friends':created?[{'id':id,'label':'QA friend','state':'active','speed_mbps':10}]:[],'guest_history':[],'history_clear_available':true};
  await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:CloudControlPage(name:'QA',protocol:'VLESS',topology:'Каскад',entry:null,exit:null,country:null,isVcc:true,portal:Uri.parse('https://vps-control.cc/client/#'+List.filled(43,'b').join()),subscription:sub,onPortalChanged:(_){},onRefresh:()async{refreshes++;return CloudRefreshResult.unchanged;},transport:(op,body,cookie)async{
    calls.add(op=='guest-live'?body['action'] as String:op);
    if(op=='login')return PortalReply(200,{'ok':true},[Cookie('vcc_portal_'+List.filled(32,'a').join(),t)..secure=true..httpOnly=true..path='/api/client-portal']);
    if(op=='read')return PortalReply(200,{'subscription':sub.toString(),'label':'QA verified','statistics_available':false,'guest_access':inventory()});
    if(op=='guest-live'&&body['action']=='list'){if(created&&failRead)return const PortalReply(409,{});return PortalReply(200,{'guest_access':inventory()});}
    if(op=='guest-live'&&body['action']=='issue'){await issueReply.future;created=true;return PortalReply(200,{'profile':{'id':id,'label':'QA friend','subscription':'https://vps-control.cc/sub/guest/$t','uri':'vless://qa-test@example.invalid:443#Guest'},'friends':inventory()['friends'],'guest_history':[]});}
    return const PortalReply(200,{});
  })));
  final login=find.widgetWithText(FilledButton,'Войти');await tester.ensureVisible(login);await tester.enterText(find.byType(TextField),'QA password');await tester.pumpAndSettle();await tester.tap(login);await tester.pumpAndSettle();
  final refresh=find.text('Обновить\nподписку');await tester.ensureVisible(refresh);await tester.pumpAndSettle();await tester.tap(refresh);await tester.pumpAndSettle();expect(refreshes,1);expect(find.text('Кабинет подтверждён сервером'),findsOneWidget);expect(calls,['login','read']);
  await tester.tap(find.text('Гости'));await tester.pumpAndSettle();expect(calls,['login','read','list']);
  final create=find.text('Создать гостя');await tester.ensureVisible(create);await tester.pumpAndSettle();expect(tester.widget<FilledButton>(find.ancestor(of:create,matching:find.byWidgetPredicate((w)=>w is FilledButton)).first).onPressed,isNotNull,reason:'Guest inventory must allow issuance');await tester.tap(create);await tester.pumpAndSettle();expect(tester.takeException(),isNull,reason:'Guest dialog must lay out without an exception');
  final submit=find.byKey(const ValueKey('guest-create-submit'));expect(submit,findsOneWidget);expect(find.text('Создать гостевой доступ'),findsOneWidget);await tester.ensureVisible(submit);await tester.pumpAndSettle();await tester.tap(submit);
  // The pending server response deliberately keeps the progress animation alive.
  // Pump bounded frames instead of asking the unfinished request to settle.
  await tester.pump();await tester.pump(const Duration(milliseconds:400));
  expect(calls,['login','read','list','issue']);
  expect(find.byType(CircularProgressIndicator),findsOneWidget);
  expect(tester.widget<FilledButton>(find.ancestor(of:create,matching:find.byWidgetPredicate((w)=>w is FilledButton)).first).onPressed,isNull);
  issueReply.complete();await tester.pumpAndSettle();
  expect(tester.takeException(),isNull,reason:'Guest export must open after one issue request');
  expect(find.byType(CircularProgressIndicator),findsNothing,reason:'The completed request must not animate behind the export dialog');
  expect(tester.widget<FilledButton>(find.ancestor(of:create,matching:find.byWidgetPredicate((w)=>w is FilledButton)).first).onPressed,isNull,reason:'Actions remain locked until the export dialog closes');
  expect(calls,['login','read','list','issue']);expect(find.text('Скопировать гостевую подписку'),findsOneWidget);
  expectGuestQr(tester,'https://vps-control.cc/sub/guest/$t');
  final vlessQr=find.byKey(const ValueKey('guest-qr-vless'));
  await tester.ensureVisible(vlessQr);await tester.tap(vlessQr);await tester.pumpAndSettle();
  expectGuestQr(tester,'vless://qa-test@example.invalid:443#Guest');
  final subscriptionQr=find.byKey(const ValueKey('guest-qr-subscription'));
  await tester.tap(subscriptionQr);await tester.pumpAndSettle();
  expectGuestQr(tester,'https://vps-control.cc/sub/guest/$t');
  expect(calls,['login','read','list','issue'],reason:'QR selection is local and must not issue or refresh again');
  await tester.tap(find.text('Готово'));await tester.pumpAndSettle();expect(tester.takeException(),isNull,reason:'Post-issue inventory refresh must not fail the widget layout');expect(calls,['login','read','list','issue','list']);
  expect(find.text('QA friend'),findsOneWidget);expect(find.text('1 / 5'),findsOneWidget);
  if(failRead){expect(find.textContaining('Гостевой доступ создан.'),findsOneWidget);final btn=tester.widget<FilledButton>(find.ancestor(of:create,matching:find.byWidgetPredicate((w)=>w is FilledButton)).first);expect(btn.onPressed,isNull);}
  await tester.tap(find.text('История'));await tester.pumpAndSettle();expect(calls,['login','read','list','issue','list']);
  expect(tester.takeException(),isNull);
 });
 }

 testWidgets('auto-detected link needs a valid subscription before password entry',(tester)async{
  await tester.binding.setSurfaceSize(const Size(800,1200));
  addTearDown(()=>tester.binding.setSurfaceSize(null));
  final token=List.filled(43,'a').join();
  await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:CloudControlPage(name:'QA',protocol:'VLESS',topology:'Каскад',entry:'192.0.2.1',exit:'198.51.100.1',country:'SE',isVcc:true,portal:Uri.parse('https://vps-control.cc/client/#$token'),autoDetected:true,onPortalChanged:(_){})));
  await tester.ensureVisible(find.text('Войти'));expect(find.text('Ссылка обнаружена в подписке · требуется авторизация.'),findsOneWidget);
  expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton,'Войти')).onPressed,isNull);
  expect(tester.widget<TextField>(find.byType(TextField)).enabled,isFalse);
 });

 testWidgets('native Cloud Control exposes endpoints and never opens a browser',(tester)async{
  final token=List.filled(43,'a').join();
  await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:CloudControlPage(name:'QA',protocol:'VLESS Reality',topology:'Каскад',entry:'192.0.2.1',exit:'198.51.100.1',country:'SE',isVcc:true,portal:Uri.parse('https://vps-control.cc/client/#$token'),onPortalChanged:(_){})));
  expect(find.text('Входной IP'),findsOneWidget);expect(find.text('Последний выходной IP'),findsOneWidget);expect(find.byWidgetPredicate((w)=>w is VccCountryFlag&&w.country=='SE'),findsOneWidget);
  expect(find.text('Открыть защищённый кабинет'),findsNothing);
  expect(find.text('Ссылка привязана · требуется пароль.'),findsOneWidget);
 });
 testWidgets('Cloud Control rejects foreign origin and does not change binding',(tester)async{
  await tester.binding.setSurfaceSize(const Size(800,1200));
  addTearDown(()=>tester.binding.setSurfaceSize(null));
  var changes=0;
  final token=List.filled(43,'a').join();
  final input=find.byKey(const ValueKey('portal-binding-input'));
  final submit=find.byKey(const ValueKey('portal-binding-submit'));
  await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:CloudControlPage(name:'QA',protocol:'VLESS',topology:'Каскад',entry:null,exit:null,country:null,isVcc:true,portal:null,onPortalChanged:(_)=>changes++)));
  final bind=find.widgetWithText(OutlinedButton,'Привязать кабинет');
  await tester.ensureVisible(bind);await tester.pumpAndSettle();await tester.tap(bind);await tester.pumpAndSettle();
  expect(input,findsOneWidget);
  await tester.enterText(input,'https://example.com/client/#$token');await tester.pumpAndSettle();await tester.tap(submit);await tester.pumpAndSettle();
  expect(changes,0);expect(input,findsOneWidget);expect(find.text('Нужна защищённая ссылка кабинета vps-control.cc.'),findsOneWidget);
  await tester.tap(find.widgetWithText(TextButton,'Отмена'));await tester.pumpAndSettle();expect(changes,0);expect(input,findsNothing);
 });
 testWidgets('invalid replacement preserves existing portal and valid replacement is emitted once',(tester)async{
  await tester.binding.setSurfaceSize(const Size(800,1200));
  addTearDown(()=>tester.binding.setSurfaceSize(null));
  final old=Uri.parse('https://vps-control.cc/client/#'+List.filled(43,'a').join());
  final next=Uri.parse('https://vps-control.cc/client/#'+List.filled(43,'b').join());
  final changes=<Uri?>[];
  final input=find.byKey(const ValueKey('portal-binding-input'));
  final submit=find.byKey(const ValueKey('portal-binding-submit'));
  await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:CloudControlPage(name:'QA',protocol:'VLESS',topology:'Каскад',entry:null,exit:null,country:null,isVcc:true,portal:old,onPortalChanged:changes.add)));
  final edit=find.widgetWithText(OutlinedButton,'Изменить ссылку');
  await tester.ensureVisible(edit);await tester.pumpAndSettle();await tester.tap(edit);await tester.pumpAndSettle();
  await tester.enterText(input,'https://example.com/client/#'+old.fragment);await tester.pumpAndSettle();await tester.tap(submit);await tester.pumpAndSettle();
  expect(changes,isEmpty);expect(input,findsOneWidget);
  await tester.enterText(input,next.toString());await tester.pumpAndSettle();await tester.tap(submit);await tester.pumpAndSettle();
  expect(changes,[next]);expect(input,findsNothing);
 });
 testWidgets('copy-access text attaches only the canonical URL and prefills password',(tester)async{
   await tester.binding.setSurfaceSize(const Size(360,900));
   addTearDown(()=>tester.binding.setSurfaceSize(null));
   final link=Uri.parse('https://vps-control.cc/client/#'+List.filled(43,'b').join());
   final sub=Uri.parse('https://vps-control.cc/sub/'+List.filled(43,'a').join());
   final changes=<Uri?>[];
   final messenger=tester.binding.defaultBinaryMessenger;
   messenger.setMockMethodCallHandler(SystemChannels.platform,(call)async{
     if(call.method=='Clipboard.getData')return {'text':'Кабинет VPN: $link\nПароль: qa-secret'};
     return null;
   });
   addTearDown(()=>messenger.setMockMethodCallHandler(SystemChannels.platform,null));
   await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:CloudControlPage(name:'QA',protocol:'VLESS',topology:'Каскад',entry:null,exit:null,country:'FR',isVcc:true,portal:null,subscription:sub,onPortalChanged:changes.add,onEdit:()async{},onRefresh:()async=>CloudRefreshResult.unchanged)));
   expect(find.text('Редактировать\nJSON'),findsOneWidget);
   expect(find.text('Обновить\nподписку'),findsOneWidget);
   expect(find.byWidgetPredicate((w)=>w is VccCountryFlag&&w.country=='FR'),findsOneWidget);
   await tester.tap(find.widgetWithText(OutlinedButton,'Привязать кабинет'));await tester.pumpAndSettle();
   await tester.tap(find.byKey(const ValueKey('portal-binding-paste')));await tester.pumpAndSettle();
   await tester.tap(find.byKey(const ValueKey('portal-binding-submit')));await tester.pumpAndSettle();
   expect(changes,[link]);
   expect(tester.widget<TextField>(find.byType(TextField)).controller?.text,'qa-secret');
   expect(tester.takeException(),isNull);
 });
 testWidgets('third-party Cloud Control card cannot be opened',(tester)async{
  var calls=0;
  await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:Scaffold(body:CloudControlCard(eligible:false,onOpen:()=>calls++))));
  expect(find.text(cloudExclusive),findsOneWidget);
  final button=tester.widget<TextButton>(find.widgetWithText(TextButton,'Открыть'));
  expect(button.onPressed,isNull);await tester.tap(find.text('Открыть'));expect(calls,0);
 });
 testWidgets('VCC Cloud Control card opens native callback',(tester)async{
  var calls=0;
  await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:Scaffold(body:CloudControlCard(eligible:true,onOpen:()=>calls++))));
  await tester.tap(find.text('Открыть'));expect(calls,1);
 });
 testWidgets('third-party deep link page cannot bind even if a portal was supplied',(tester)async{
  var calls=0;final t=List.filled(43,'b').join();
  await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:CloudControlPage(name:'QA',protocol:'VLESS',topology:'Одиночное',entry:null,exit:null,country:null,isVcc:false,portal:Uri.parse('https://vps-control.cc/client/#$t'),onPortalChanged:(_)=>calls++)));
  await tester.ensureVisible(find.text('Привязать кабинет'));
  expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton,'Привязать кабинет')).onPressed,isNull);
  expect(find.text('Отвязать'),findsNothing);expect(calls,0);
 });
 testWidgets('B4 saved login reopens without password and explicit logout forgets cookie',(tester)async{
  await tester.binding.setSurfaceSize(const Size(460,900));addTearDown(()=>tester.binding.setSurfaceSize(null));
  final storage=MemorySecureStore();final t=List.filled(43,'a').join(),sub=Uri.parse('https://vps-control.cc/sub/$t'),link=Uri.parse('https://vps-control.cc/client/#'+List.filled(43,'b').join());
  final calls=<String>[];
  Widget page()=>MaterialApp(theme:vccTheme(),home:CloudControlPage(name:'QA',protocol:'VLESS',topology:'Каскад',entry:'192.0.2.1',exit:'198.51.100.1',country:'SE',isVcc:true,portal:link,subscription:sub,secureStore:storage,onPortalChanged:(_){},transport:(op,body,cookie)async{
    calls.add(op);if(op=='login'){expect(body['remember'],isTrue);return PortalReply(200,{'ok':true},[Cookie('vcc_portal_'+List.filled(32,'a').join(),t)..secure=true..httpOnly=true..path='/api/client-portal']);}
    expect(body.containsKey('password'),isFalse);if(op=='read')return PortalReply(200,{'subscription':sub.toString(),'label':'QA verified','statistics_available':false});return const PortalReply(200,{});
  }));
  await tester.pumpWidget(page());await tester.pumpAndSettle();expect(find.text('Источник'),findsNothing);expect(find.text('Протокол'),findsNothing);
  final login=find.widgetWithText(FilledButton,'Войти');await tester.ensureVisible(login);await tester.enterText(find.byType(TextField),'never-save-password');await tester.pumpAndSettle();await tester.tap(login);await tester.pumpAndSettle();expect(find.text('Кабинет подтверждён сервером'),findsOneWidget);expect(calls,['login','read']);expect(storage.values.containsKey(portalSessionKey(sub)),isTrue);expect(storage.values[portalSessionKey(sub)],isNot(contains('never-save-password')));
  await tester.pumpWidget(const SizedBox());await tester.pumpAndSettle();expect(calls,['login','read']);
  await tester.pumpWidget(page());await tester.pumpAndSettle();expect(find.text('Кабинет подтверждён сервером'),findsOneWidget);expect(calls,['login','read','read']);expect(find.byType(TextField),findsNothing);
  await tester.tap(find.byTooltip('Выйти из кабинета'));await tester.pumpAndSettle();expect(storage.values,isEmpty);expect(calls.last,'logout');expect(find.byType(TextField),findsOneWidget);
 });
}
