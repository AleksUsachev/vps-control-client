import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vcc_client/guest_control.dart';
import 'package:vcc_client/localization.dart';
Map<String,dynamic> policy({int group=60,List<Map<String,dynamic>> friends=const [],bool issue=true})=>{'enabled':true,'friends_available':true,'issuance_available':issue,'limits':{'max_guests':5,'max_days':30,'max_hourly_hours':24,'allow_forever':true,'max_traffic_mb':10000,'max_speed_mbps':10,'group_speed_mbps':group,'services':['all','youtube','telegram']},'friends':friends,'live_services':['all','youtube','telegram']};
void main(){
 test('English fallback avoids active and historical default labels',(){
  final p=GuestPolicy({...policy(friends:[{'label':'Друг 1','speed_mbps':1},{'label':'Friend 3','speed_mbps':1}]),'guest_history':[{'label':'Friend 2'}]});
  expect(defaultGuestName(p,english:true),'Friend 4');
  expect(defaultGuestName(GuestPolicy(policy()),english:true),'Friend 1');
 });
 testWidgets('Empty English guest name is submitted explicitly',(tester)async{
  vccEnglish.value=true;addTearDown(()=>vccEnglish.value=false);
  GuestDraft? result;
  await tester.pumpWidget(MaterialApp(home:Scaffold(body:Builder(builder:(context)=>TextButton(onPressed:()async{result=await showDialog<GuestDraft>(context:context,builder:(_)=>GuestCreateDialog(policy:GuestPolicy(policy())));},child:const Text('Open QA'))))));
  await tester.tap(find.text('Open QA'));await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('guest-create-submit')));await tester.pumpAndSettle();
  expect(result?.name,'Friend 1');
 });
 test('Allowed policies and exact duration presets',(){final p=GuestPolicy(policy());expect(p.ready,isTrue);expect(p.days,[1,2,3,7,30]);expect(p.hours.length,24);expect(p.forever,isTrue);expect(p.validate({'youtube','telegram'},'days',7,100,10),isNull);expect(p.validate({'all','youtube'},'days',7,100,10),isNotNull);expect(p.validate({'spotify'},'days',7,100,10),isNotNull);expect(p.validate({'all'},'days',6,100,10),isNotNull);expect(p.validate({'all'},'forever',0,0,10),isNull);});
 test('Guest speed budget, no group cap, unknown usage',(){final p=GuestPolicy(policy(group:12,friends:[{'speed_mbps':8}]));expect(p.speedMax,4);expect(p.remainingSpeed,4);expect(p.validate({'all'},'hours',1,0,5),isNotNull);expect(GuestPolicy(policy(group:0)).speedMax,10);expect(GuestPolicy(policy(friends:[{}])).ready,isFalse);});
 test('No issuance on unconfirmed inventory or exhausted slots',(){expect(GuestPolicy(policy(issue:false)).ready,isFalse);expect(GuestPolicy(policy(friends:List.generate(5,(_)=>{'speed_mbps':1}))).ready,isFalse);expect(GuestPolicy({}).ready,isFalse);});
 test('Traffic cap, minimum and inherited limit',(){final p=GuestPolicy(policy());expect(p.validate({'all'},'hours',1,0,1),isNull);expect(p.validate({'all'},'hours',1,99,1),isNotNull);expect(p.validate({'all'},'hours',1,10001,1),isNotNull);});
 testWidgets('Guest wizard has a reachable footer at compact window size',(tester)async{
  await tester.binding.setSurfaceSize(const Size(460,700));
  addTearDown(()=>tester.binding.setSurfaceSize(null));
  GuestDraft? result;
  await tester.pumpWidget(MaterialApp(home:Scaffold(body:Builder(builder:(context)=>TextButton(onPressed:()async{result=await showDialog<GuestDraft>(context:context,builder:(_)=>GuestCreateDialog(policy:GuestPolicy(policy())));},child:const Text('Open QA'))))));
  await tester.tap(find.text('Open QA'));await tester.pumpAndSettle();
  expect(tester.takeException(),isNull);
  final submit=find.byKey(const ValueKey('guest-create-submit'));
  expect(submit,findsOneWidget);expect(submit.hitTestable(),findsOneWidget);
  await tester.tap(submit);await tester.pumpAndSettle();
  expect(tester.takeException(),isNull);expect(result,isNotNull);expect(result!.proposal['services'],['all']);expect(result!.proposal['speed_mbps'],10);
 });

}
