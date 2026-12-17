import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'profiles.dart';

// Contract: PROD 1.9.82-r1. No browser cookies, admin credentials, redirects,
// persistent password storage, or automatic remote statistics polling.
class PortalFailure implements Exception {
 final String message;
 final int? code;
 const PortalFailure(this.message,[this.code]);
}
class PortalReply {
 final int code;
 final Map<String,dynamic> data;
 final List<Cookie> cookies;
 const PortalReply(this.code,this.data,[this.cookies=const []]);
}
typedef PortalTransport = Future<PortalReply> Function(String operation,Map<String,dynamic> body,Cookie? cookie);
const _ops={'login','read','statistics','guest-live','logout'};
final _cookieName=RegExp(r'^vcc_portal_[a-f0-9]{32}$');
final _cookieValue=RegExp(r'^[A-Za-z0-9_-]{43}$');
bool _validCookie(Cookie c)=>_cookieName.hasMatch(c.name)&&_cookieValue.hasMatch(c.value)&&c.path=='/api/client-portal'&&c.secure&&c.httpOnly&&(c.domain==null||c.domain=='vps-control.cc');
Future<PortalReply> prodPortalTransport(String operation,Map<String,dynamic> body,Cookie? cookie) async {
 if(!_ops.contains(operation))throw const PortalFailure('Неизвестная операция кабинета.');
 final client=HttpClient()..connectionTimeout=const Duration(seconds:12)..findProxy=((_)=>'DIRECT');
 try {
  final req=await client.postUrl(Uri.https('vps-control.cc','/api/client-portal/$operation')).timeout(const Duration(seconds:15));
  req.followRedirects=false;req.headers.contentType=ContentType.json;req.headers.set(HttpHeaders.acceptHeader,'application/json');
  if(cookie!=null){if(!_validCookie(cookie))throw const PortalFailure('Некорректная сессия.');req.cookies.add(Cookie(cookie.name,cookie.value));}
  req.add(utf8.encode(jsonEncode(body)));
  final response=await req.close().timeout(Duration(seconds:operation=='guest-live'&&['issue','revoke'].contains(body['action'])?250:105));
  final bytes=<int>[];
  await for(final chunk in response.timeout(const Duration(seconds:15))){if(bytes.length+chunk.length>2*1024*1024)throw const PortalFailure('Ответ кабинета слишком большой.');bytes.addAll(chunk);}
  if(response.statusCode!=200){try{final error=jsonDecode(utf8.decode(bytes));return PortalReply(response.statusCode,error is Map<String,dynamic>?error:{});}catch(_){return PortalReply(response.statusCode,{});}}
  final data=jsonDecode(utf8.decode(bytes));if(data is! Map<String,dynamic>)throw const PortalFailure('Некорректный ответ кабинета.');
  return PortalReply(response.statusCode,data,response.cookies);
 } on PortalFailure {rethrow;} catch(_){throw const PortalFailure('Не удалось получить ответ VPS Control Cloud. Проверьте сеть.');} finally {client.close(force:true);}
}
Map<String,dynamic> portalMap(Object? value)=>value is Map<String,dynamic>?value:<String,dynamic>{};
String portalText(Object? value,{String fallback='—'})=>value is String&&value.trim().isNotEmpty?String.fromCharCodes(value.runes.where((c)=>c>=32&&c!=127&&!(c>=0x202a&&c<=0x202e)&&!(c>=0x2066&&c<=0x2069)).take(100)):fallback;
String portalBytes(Object? value){if(value is! int||value<0)return '—';if(value>=1073741824)return '${(value/1073741824).toStringAsFixed(2)} ГиБ';return '${(value/1048576).toStringAsFixed(2)} МиБ';}
class PortalSession {
 final Uri portal,subscription;
 final PortalTransport transport;
 Cookie? _cookie;
 bool _verified=false,_closed=false;
 bool _remembered=false;
 bool get remembered=>authenticated&&_remembered;
 bool get authenticated=>_verified&&!_closed&&_cookie!=null;
 PortalSession(this.portal,this.subscription,{this.transport=prodPortalTransport}) {
  if(!portalUrl(portal)||!vccSubscription(subscription)||subscription.pathSegments.length!=2)throw const PortalFailure('Нужны действующие ссылки подписки и кабинета VCC.');
 }
 Future<PortalReply> _send(String op,Map<String,dynamic> extra) async {
  if(_closed)throw const PortalFailure('Сессия закрыта.');
  final result=await transport(op,{'token':portal.fragment,...extra},_cookie);
  if(result.code==401||(result.code==404&&['login','read'].contains(op))){_cookie=null;_verified=false;}
  if(result.code!=200){final detail=result.data['detail'];if(op=='guest-live'&&[403,409,422,429].contains(result.code)&&detail is String&&detail.length<=320&&!RegExp(r'https?://|vless://|[A-Za-z0-9_-]{32,}').hasMatch(detail))throw PortalFailure(portalText(detail),result.code);throw PortalFailure(switch(result.code){401=>'Неверный пароль или сессия истекла.',403=>'Операция не разрешена владельцем.',404=>'Кабинет или функция недоступны для этого профиля.',409=>'Кабинет занят. Повторите позже.',429=>'Слишком много запросов. Повторите позже.',503=>'Кабинет или VPS временно недоступен.',_=>'Не удалось выполнить запрос кабинета.'},result.code);}
  return result;
 }
 Future<Map<String,dynamic>> login(String password,{bool remember=false}) async {
  if(password.isEmpty||password.length>128)throw const PortalFailure('Введите пароль кабинета (до 128 символов).');
  try {
   final reply=await _send('login',{'password':password,'remember':remember});
   final cookies=reply.cookies.where(_validCookie).toList();
   if(reply.data['ok']!=true||cookies.length!=1)throw const PortalFailure('Сервер не подтвердил сессию.');
   _cookie=cookies.single;
   if(_closed)throw const PortalFailure('Сессия закрыта.');
   _remembered=remember;
   return await _verify();
  } catch(_){await logout();rethrow;}
 }
 Future<Map<String,dynamic>> _verify() async {
   final data=(await _send('read',{})).data;
   final returned=data['subscription'];
   if(returned is! String||Uri.tryParse(returned)!=subscription)throw const PortalFailure('Этот кабинет относится к другой подписке.',403);
   if(_closed)throw const PortalFailure('Сессия закрыта.');
   _verified=true;
   // Do not retain exported configuration, URI or subscription secrets in view data.
   return {'label':portalText(data['label']), 'topology':portalMap(data['topology']), 'exit_countries':data['exit_countries'] is List?(data['exit_countries'] as List).whereType<String>().where((s)=>RegExp(r'^[A-Z]{2}$').hasMatch(s)).take(16).toList():<String>[], 'protocol':portalText(data['protocol']), 'statistics_available':data['statistics_available']==true,'guest_access':portalMap(data['guest_access'])};
 }
 // Persist only the validated session, never the password. Revalidate on reopen.
 Map<String,dynamic>? rememberedRecord(){
  final c=_cookie;if(!remembered||c==null)return null;
  return {'portal':portal.toString(),'subscription':subscription.toString(),'name':c.name,'value':c.value};
 }
 Future<Map<String,dynamic>> resume(Map<String,dynamic> record) async {
  if(_closed||_cookie!=null||record['portal']!=portal.toString()||record['subscription']!=subscription.toString())throw const PortalFailure('Сохранённая сессия не соответствует профилю.',401);
  final name=record['name'],value=record['value'];
  if(name is! String||value is! String||!_cookieName.hasMatch(name)||!_cookieValue.hasMatch(value))throw const PortalFailure('Сохранённая сессия недействительна.',401);
  _cookie=Cookie(name,value)..secure=true..httpOnly=true..path='/api/client-portal';_remembered=true;
  try{return await _verify();}catch(e){if(e is PortalFailure&&[401,403,404].contains(e.code)){await logout();}else{detach();}rethrow;}
 }
 void detach(){_cookie=null;_verified=false;_closed=true;_remembered=false;}
 Future<Map<String,dynamic>> statistics(String period) async {
  if(!authenticated||!['24h','7d','30d'].contains(period))throw const PortalFailure('Сначала войдите в кабинет.');
  return (await _send('statistics',{'period':period})).data;
 }
 Future<Map<String,dynamic>> guests() async {
  if(!authenticated)throw const PortalFailure('Сначала войдите в кабинет.');
  return portalMap((await _send('guest-live',{'action':'list'})).data['guest_access']);
 }
 // Mutations are explicit, scoped to the verified session and never retried.
 Future<Map<String,dynamic>> guestAction(String action,{String? id,Map<String,dynamic>? proposal,String? name}) async {
  if(!authenticated)throw const PortalFailure('Сначала войдите в кабинет.');
  if(!['issue','profile','revoke','history_clear','history_clear_all'].contains(action))throw const PortalFailure('Неизвестная операция.');
  final needsId=['profile','revoke','history_clear'].contains(action);
  if(needsId?(id==null||!RegExp(r'^[a-f0-9]{24}$').hasMatch(id)):id!=null)throw const PortalFailure('Некорректный идентификатор гостя.');
  if(action=='issue'?(proposal==null):(proposal!=null||name!=null))throw const PortalFailure('Некорректные параметры гостя.');
  return (await _send('guest-live',{'action':action,if(id!=null)'guest_id':id,if(proposal!=null)'proposal':proposal,if(name!=null&&name.isNotEmpty)'guest_name':name})).data;
 }
 Future<void> logout() async {
  final cookie=_cookie;_cookie=null;_verified=false;_closed=true;
  if(cookie!=null){try{await transport('logout',{'token':portal.fragment},cookie).timeout(const Duration(seconds:8));}catch(_){/* local credentials already discarded */}}
 }
}
