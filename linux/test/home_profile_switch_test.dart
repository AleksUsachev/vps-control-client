import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vless/flutter_vless.dart';
import 'package:vcc_client/desktop_backend.dart';
import 'package:vcc_client/main.dart';
import 'package:vcc_client/profile_store.dart';
import 'package:vcc_client/profiles.dart';
import 'package:vcc_client/secure_store.dart';
import 'package:vcc_client/vcc_ui.dart';

class MemoryStore implements SecureStore{
  String? value;
  MemoryStore(this.value);
  @override Future<String?> read(String key)async=>value;
  @override Future<void> write(String key,String next)async{value=next;}
  @override Future<void> remove(String key)async{value=null;}
}
class FakeBackend implements DesktopBackend{
  final void Function(VlessStatus) status;
  final events=<String>[];
  final configs=<String>[];
  Completer<bool>? replacement;
  bool clean=true;
  FakeBackend(this.status);
  void emit(String value){clean=value=='DISCONNECTED';status(VlessStatus(state:value));}
  @override Future<void> initialize()async{emit('DISCONNECTED');}
  @override Future<bool> requestPermission()async=>true;
  @override Future<String> start(String name,String config)async{events.add('start');configs.add(config);emit('CONNECTED');return 'START_OK';}
  @override Future<String> switchProfile(String name,String config)async{
    events.add('switch');configs.add(config);emit('CONNECTING');
    replacement=Completer<bool>();
    if(!await replacement!.future){emit('DISCONNECTED');throw PlatformException(code:'XRAY_CONFIG_REJECTED');}
    emit('CONNECTED');return 'SWITCH_OK';
  }
  @override Future<void> stop()async{events.add('stop');emit('DISCONNECTED');}
  @override Future<bool> idleConfirmed()async=>clean;
  @override Future<String> version()async=>'test';
  @override Future<String> snapshot()async=>'TEST_STATE';
  @override Future<void> dispose()async{}
}
void main(){
  testWidgets('actual profile tap on connected Home dispatches native replacement and confirms new session',(tester)async{
    tester.view.physicalSize=const Size(620,1300);tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    final store=ProfileStore();
    String config(String tag)=>jsonEncode({'outbounds':[{'protocol':'freedom','tag':tag}]});
    store.merge([ClientProfile('A',config('a')),ClientProfile('B',config('b'))]);
    store.select(store.items.first.id);
    final secure=MemoryStore(jsonEncode({'version':1,'profiles':store.snapshot(),'names':{'1':'A','2':'B'}}));
    late FakeBackend fake;
    await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:Home(
      backendFactory:(cb)=>fake=FakeBackend(cb),secureStore:secure,desktopIntegrations:false)));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(VccPower));await tester.pumpAndSettle();
    expect(fake.events,['start']);expect(find.text('ONLINE'),findsOneWidget);
    final second=find.widgetWithText(ListTile,'B');
    await tester.ensureVisible(second);await tester.tap(second);await tester.pump();
    expect(fake.events,['start','switch']);
    expect(jsonDecode(fake.configs.last)['outbounds'][0]['tag'],'b');
    expect(find.text('СМЕНА ПРОФИЛЯ'),findsOneWidget);
    expect(tester.widget<ListTile>(find.widgetWithText(ListTile,'A')).onTap,isNull);
    fake.replacement!.complete(true);await tester.pumpAndSettle();
    expect(find.text('ONLINE'),findsOneWidget);
    expect(fake.events,['start','switch']);
    final first=find.widgetWithText(ListTile,'A');
    await tester.ensureVisible(first);await tester.tap(first);await tester.pump();
    fake.replacement!.complete(false);await tester.pumpAndSettle();
    expect(fake.events,['start','switch','switch','stop']);
    expect(find.text('Не удалось переключить профиль'),findsOneWidget);
    expect(find.text('OFFLINE'),findsOneWidget);
    // The failed replacement has not left the UI unable to reconnect.
    expect(tester.widget<VccPower>(find.byType(VccPower)).onPressed,isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());await tester.pump();
  });
}
