import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:vcc_client/portal_api.dart';

final a=List.filled(43,'a').join(),b=List.filled(43,'b').join(),c=List.filled(43,'c').join();
final source=Uri.parse('https://vps-control.cc/sub/$a');
final portal=Uri.parse('https://vps-control.cc/client/#$b');
Cookie sessionCookie()=>Cookie('vcc_portal_${List.filled(32,'a').join()}',c)..secure=true..httpOnly=true..path='/api/client-portal';
void main(){
 test('Native login validates subscription, keeps cookie, requests only explicit reads and logs out',()async{
  final calls=<String>[];
  final s=PortalSession(portal,source,transport:(op,body,cookie)async{
   calls.add(op);expect(body['token'],b);
   if(op=='login'){expect(body,{'token':b,'password':'QA only','remember':false});expect(cookie,isNull);return PortalReply(200,{'ok':true},[sessionCookie()]);}
   expect(cookie?.value,c);expect(body.containsKey('password'),isFalse);
   if(op=='read')return PortalReply(200,{'subscription':source.toString(),'label':'QA','config':{'secret':'never render'},'statistics_available':true,'guest_access':{'enabled':true}});
   if(op=='statistics'){expect(body['period'],'7d');return const PortalReply(200,{'available':true,'stats':{'down':123}});}
   if(op=='guest-live'){expect(body['action'],'list');return const PortalReply(200,{'guest_access':{'friends_available':true,'friends':[]}});}
   return const PortalReply(200,{'ok':true});
  });
  await expectLater(s.statistics('24h'),throwsA(isA<PortalFailure>()));expect(calls,isEmpty);
  final data=await s.login('QA only');expect(s.authenticated,isTrue);expect(data.containsKey('config'),isFalse);expect(data.containsKey('subscription'),isFalse);
  expect(calls,['login','read']);await s.statistics('7d');await s.guests();await s.logout();expect(s.authenticated,isFalse);expect(calls,['login','read','statistics','guest-live','logout']);
 });
 test('Wrong subscription rejects even with valid password and logs out',()async{
  final calls=<String>[];final s=PortalSession(portal,source,transport:(op,body,cookie)async{calls.add(op);if(op=='login')return PortalReply(200,{'ok':true},[sessionCookie()]);if(op=='read')return PortalReply(200,{'subscription':'https://vps-control.cc/sub/$c'});return const PortalReply(200,{});});
  await expectLater(s.login('QA'),throwsA(isA<PortalFailure>()));expect(calls,['login','read','logout']);expect(s.authenticated,isFalse);
  await expectLater(s.guests(),throwsA(isA<PortalFailure>()));expect(calls.length,3);
 });
 test('Invalid password does not access read or guests',()async{
  final calls=<String>[];final s=PortalSession(portal,source,transport:(op,body,cookie)async{calls.add(op);return const PortalReply(401,{});});
  await expectLater(s.login('bad'),throwsA(isA<PortalFailure>()));expect(calls,['login']);expect(s.authenticated,isFalse);
 });
 test('Insecure or ambiguous session cookie rejected',()async{
  for(final cookies in [[sessionCookie()..secure=false],[sessionCookie(),sessionCookie()]]){
   final calls=<String>[];final s=PortalSession(portal,source,transport:(op,body,cookie)async{calls.add(op);return PortalReply(200,{'ok':true},cookies);});
   await expectLater(s.login('QA'),throwsA(isA<PortalFailure>()));expect(calls,['login']);expect(s.authenticated,isFalse);
  }
 });
 test('Foreign origins and guest subscriptions cannot authorize parent cabinet',(){
  expect(()=>PortalSession(Uri.parse('https://example.com/client/#$b'),source),throwsA(isA<PortalFailure>()));
  expect(()=>PortalSession(portal,Uri.parse('https://example.com/sub/$a')),throwsA(isA<PortalFailure>()));
  expect(()=>PortalSession(portal,Uri.parse('https://vps-control.cc/sub/guest/$a')),throwsA(isA<PortalFailure>()));
 });
 test('401 invalidates session, feature 404 does not invent data',()async{
  var status=404;final s=PortalSession(portal,source,transport:(op,body,cookie)async{if(op=='login')return PortalReply(200,{'ok':true},[sessionCookie()]);if(op=='read')return PortalReply(200,{'subscription':source.toString()});return PortalReply(status,{});});
  await s.login('QA');await expectLater(s.guests(),throwsA(isA<PortalFailure>()));expect(s.authenticated,isTrue);status=401;
  await expectLater(s.statistics('24h'),throwsA(isA<PortalFailure>()));expect(s.authenticated,isFalse);
 });
 test('302 not followed by session, no read after redirect',()async{
  final calls=<String>[];final s=PortalSession(portal,source,transport:(op,body,cookie)async{calls.add(op);return const PortalReply(302,{});});
  await expectLater(s.login('QA'),throwsA(isA<PortalFailure>()));expect(calls,['login']);
 });
 test('Guest mutations require verified session, use exact API and never retry',()async{
  final requests=<Map<String,dynamic>>[];var status=200;
  final s=PortalSession(portal,source,transport:(op,body,cookie)async{
   if(op=='login')return PortalReply(200,{'ok':true},[sessionCookie()]);
   if(op=='read')return PortalReply(200,{'subscription':source.toString(),'topology':{'kind':'cascade'},'exit_countries':['SE']});
   if(op=='guest-live'){expect(cookie?.value,c);requests.add(body);return PortalReply(status,{});}return const PortalReply(200,{});
  });
  final id=List.filled(24,'a').join();final proposal={'services':['all'],'duration_mode':'days','duration':1,'traffic_mb':0,'speed_mbps':10};
  await expectLater(s.guestAction('revoke',id:id),throwsA(isA<PortalFailure>()));expect(requests,isEmpty);
  final account=await s.login('QA');expect(account['topology'],{'kind':'cascade'});expect(account['exit_countries'],['SE']);
  await s.guestAction('issue',proposal:proposal,name:'QA');expect(requests.single,{'token':b,'action':'issue','proposal':proposal,'guest_name':'QA'});
  for(final action in ['profile','revoke','history_clear']){await s.guestAction(action,id:id);expect(requests.last,{'token':b,'action':action,'guest_id':id});}
  await s.guestAction('history_clear_all');expect(requests.last,{'token':b,'action':'history_clear_all'});
  await expectLater(s.guestAction('restore',id:id),throwsA(isA<PortalFailure>()));expect(requests.length,5);
  status=409;await expectLater(s.guestAction('issue',proposal:proposal),throwsA(isA<PortalFailure>()));expect(requests.length,6);
 });
 test('Remembered session resumes via read only and remains bound to its subscription',()async{
  final calls=<String>[];
  Future<PortalReply> transport(String op,Map<String,dynamic> body,Cookie? cookie)async{
   calls.add(op);
   if(op=='login'){expect(body['remember'],isTrue);return PortalReply(200,{'ok':true},[sessionCookie()]);}
   expect(body.containsKey('password'),isFalse);expect(cookie?.value,c);
   if(op=='read')return PortalReply(200,{'subscription':source.toString(),'label':'QA'});
   return const PortalReply(200,{});
  }
  final first=PortalSession(portal,source,transport:transport);await first.login('QA secret',remember:true);
  final record=first.rememberedRecord()!;expect(record.values, isNot(contains('QA secret')));first.detach();expect(calls,['login','read']);
  final second=PortalSession(portal,source,transport:transport);expect((await second.resume(record))['label'],'QA');expect(second.authenticated,isTrue);expect(second.remembered,isTrue);expect(calls,['login','read','read']);await second.logout();expect(calls.last,'logout');
 });
 test('Restore rejects record from another subscription without network and rejects revoked cookie',()async{
  final calls=<String>[];final record={'portal':portal.toString(),'subscription':source.toString(),'name':sessionCookie().name,'value':c};
  Future<PortalReply> transport(String op,Map<String,dynamic> body,Cookie? cookie)async{calls.add(op);return const PortalReply(401,{});}
  final wrong=PortalSession(portal,Uri.parse('https://vps-control.cc/sub/$c'),transport:transport);await expectLater(wrong.resume(record),throwsA(isA<PortalFailure>()));expect(calls,isEmpty);
  final revoked=PortalSession(portal,source,transport:transport);await expectLater(revoked.resume(record),throwsA(isA<PortalFailure>()));expect(calls,['read']);expect(revoked.authenticated,isFalse);
 });
}
