import 'guest_qr_assertions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:vcc_client/cloud_control.dart';
import 'package:vcc_client/vcc_ui.dart';

void main(){
 testWidgets('Compact guest export has local QR and a reachable fixed footer',(tester)async{
  await tester.binding.setSurfaceSize(const Size(460,700));
  addTearDown(()=>tester.binding.setSurfaceSize(null));
  const sub='https://vps-control.cc/sub/guest/qa-only';
  const uri='vless://qa-test@example.invalid:443#Guest';
  await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:Builder(builder:(context)=>Scaffold(body:Center(child:TextButton(onPressed:()=>showDialog<void>(context:context,builder:(_)=>const GuestExportDialog(label:'QA Guest',subscription:sub,uri:uri,config:'{}')),child:const Text('Export QA')))))));
  await tester.tap(find.text('Export QA'));await tester.pumpAndSettle();
  expect(tester.takeException(),isNull);
  expectGuestQr(tester,sub);
  final vless=find.byKey(const ValueKey('guest-qr-vless'));
  await tester.ensureVisible(vless);await tester.tap(vless);await tester.pumpAndSettle();
  expectGuestQr(tester,uri);
  final done=find.text('Готово');
  expect(done.hitTestable(),findsOneWidget);
  await tester.tap(done);await tester.pumpAndSettle();
  expect(find.byType(QrImageView),findsNothing);
  expect(tester.takeException(),isNull);
 });
}
