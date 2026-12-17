import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:vcc_client/profiles.dart';
void main(){
 test('Desktop portal accepts raw and panel copy-access payload',(){
   final t=List.filled(43,'a').join(),url='https://vps-control.cc/client/#';
   final expected=Uri.parse(url+t);
   expect(parsePortalInput(url+t)?.url,expected);
   expect(parsePortalInput('https://vps-control.cc/client#'+t)?.url,expected);
   expect(parsePortalInput('\uFEFF'+url+t+'\u200B')?.url,expected);
   for(final separator in ['\n','\r\n',' ','']){
     final raw='Кабинет VPN: '+url+t+separator+'Пароль: qa-test';
     expect(parsePortalInput(raw)?.url,expected);
     expect(parsePortalInput(raw)?.password,'qa-test');
   }
 });
 test('Portal paste normalizes but never extends allowed origins and token format',(){
   final t=List.filled(43,'a').join();
   for(final u in ['http://vps-control.cc/client/#$t','https://vps-control.cc:8443/client/#$t','https://example.com/client/#$t','https://user@vps-control.cc/client/#$t','https://vps-control.cc/client/?x=1#$t','https://vps-control.cc/client/#bad','https://vps-control.cc/sub/$t','Кабинет VPN: https://example.com/client/#$t\nПароль: qa-test']){
     expect(parsePortalInput(u),isNull);
   }
 });
 test('portal hint accepted only on verified VCC subscription origin',(){final t=List.filled(43,'a').join(),p=List.filled(43,'b').join();final source=Uri.parse('https://vps-control.cc/sub/$t');final url='https://vps-control.cc/client/#$p';expect(portalHint(source,[url]),Uri.parse(url));expect(portalHint(source,null),isNull);expect(portalHint(source,[url,url]),isNull);expect(portalHint(source,['https://other.example/client/#$p']),isNull);expect(portalHint(Uri.parse('https://other.example/sub/$t'),[url]),isNull);expect(portalHint(source,['https://vps-control.cc/client/#bad']),isNull);});

 final cfg={'inbounds':[{'protocol':'socks','listen':'127.0.0.1','port':10808}], 'outbounds':[{'tag':'proxy','protocol':'vless','settings':{}}], 'routing':{'rules':[{'type':'field','outboundTag':'proxy','network':'tcp,udp'}]}};
 test('VCC array preserves full routing',(){final p=parseProfiles(jsonEncode([cfg]));expect(p.length,1);expect(jsonDecode(p.first.config),cfg);});
 test('Multiple JSON configs remain separate',(){expect(parseProfiles(jsonEncode([cfg,cfg])).length,2);});
 test('No automatic flattening of authored configs',(){expect(()=>roundRobin(parseProfiles(jsonEncode([cfg,cfg]))),throwsFormatException);});
 test('Reject non-loopback listener',(){expect(()=>checkedConfig(jsonEncode({...cfg,'inbounds':[{'listen':'0.0.0.0','protocol':'socks'}]})),throwsFormatException);});
 test('Reject service API',(){expect(()=>checkedConfig(jsonEncode({...cfg,'api':{}})),throwsFormatException);});
 test('Reject unsupported formats',(){expect(()=>parseProfiles(''),throwsFormatException);expect(()=>parseProfiles('[]'),throwsFormatException);});
 test('Portal and subscription tokens separate',(){final t=List.filled(43,'a').join();expect(vccSubscription(Uri.parse('https://vps-control.cc/sub/$t')),isTrue);expect(portalUrl(Uri.parse('https://vps-control.cc/client/#$t')),isTrue);expect(portalUrl(Uri.parse('https://elsewhere.example/client/#$t')),isFalse);expect(portalUrl(Uri.parse('https://vps-control.cc/sub/$t')),isFalse);});
 test('No cleartext subscription',(){expect(secureUrl(Uri.parse('http://vps-control.cc/sub/a')),isFalse);});
 test('Production rejects every cleartext subscription',(){
   final t=List.filled(43,'a').join();
   for(final host in ['127.0.0.1:8765','localhost:8765','vps-control.cc','192.168.1.1:8765']) {
     final u=Uri.parse('http://$host/sub/$t');
     expect(allowedSubscription(u),isFalse);
     expect(vccSubscription(u),isFalse);
   }
 });
 test('Public HTTPS stays allowed, fragment not allowed',(){
   expect(allowedSubscription(Uri.parse('https://example.com/sub/abc')),isTrue);
   expect(allowedSubscription(Uri.parse('https://example.com/sub/abc#secret')),isFalse);
 });
 test('UTF8 BOM on JSON',(){expect(jsonDecode(parseProfiles('\uFEFF'+jsonEncode(cfg)).first.config),cfg);});

 test('Imported log file paths removed from actual runtime config, routing preserved',(){
   final withLog={...cfg,'log':{'access':'/tmp/untrusted-access.log','error':'/tmp/untrusted-error.log','loglevel':'warning'}};
   final safe=jsonDecode(parseProfiles(jsonEncode(withLog)).first.config) as Map;
   expect(safe['log'],{'access':'none','error':'none','loglevel':'warning'});
   expect(safe['routing'],cfg['routing']);
   expect(safe['inbounds'],cfg['inbounds']);
   expect(safe['outbounds'],cfg['outbounds']);
 });
 test('Empty plugin log destinations accepted and disabled',(){
   final safe=checkedConfig(jsonEncode({...cfg,'log':{'access':'','error':'','loglevel':'warning'}}));
   expect(safe['log'],{'access':'none','error':'none','loglevel':'warning'});
 });
 test('Malformed log still rejected',(){
   expect(()=>checkedConfig(jsonEncode({...cfg,'log':{'access':123}})),throwsFormatException);
 });
 test('Real plugin VLESS share parser imports without file logging',(){
   final p=parseProfiles('vless://11111111-1111-4111-8111-111111111111@example.com:443?encryption=none&security=tls&type=tcp#Smoke').single;
   final c=jsonDecode(p.config) as Map;
   expect((c['outbounds'] as List).any((o)=>o['protocol']=='vless'),isTrue);
   final log=c['log'];
   if(log is Map) for(final key in ['access','error']) {if(log.containsKey(key)) expect(log[key],'none');}
 });
 test('Portal rejects unknown origins, ports, token and query',(){
   final t=List.filled(43,'a').join();
   for(final u in ['http://vps-control.cc/client/#$t','https://vps-control.cc:8443/client/#$t','https://other.example/client/#$t','http://127.0.0.1:8765/client/#$t','https://user@vps-control.cc/client/#$t','https://vps-control.cc/client/?x=1#$t','https://vps-control.cc/client/#bad']) {
     expect(portalUrl(Uri.parse(u)),isFalse);
   }
 });
 test('VCC subscription identification is exact origin and path',(){
   final t=List.filled(43,'a').join();
   expect(vccSubscription(Uri.parse('https://vps-control.cc/sub/guest/$t')),isTrue);
   expect(vccSubscription(Uri.parse('https://vps-control.cc:8443/sub/$t')),isFalse);
   expect(vccSubscription(Uri.parse('https://vps-control.cc.evil.example/sub/$t')),isFalse);
   expect(vccSubscription(Uri.parse('https://vps-control.cc/sub/$t?x=1')),isFalse);
 });
}
