import 'localization.dart';
import 'dart:async';
import 'portal_api.dart';
import 'secure_store.dart';
import 'guest_control.dart';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'profiles.dart';
import 'profile_presentation.dart';
import 'vcc_ui.dart';

const cloudExclusive='Только для клиентов vps-control.cc';
enum CloudRefreshResult { unchanged, changed, failed }

// The eligibility decision is separate from authentication/authorization.
// A VCC subscription is necessary, but it does not grant management access.
class CloudControlCard extends StatelessWidget {
 final bool eligible;
 final VoidCallback? onOpen;
 const CloudControlCard({super.key,required this.eligible,this.onOpen});
 @override Widget build(BuildContext context)=>VccPanel(child:Row(children:[
   Icon(Icons.person_outline_rounded,color:eligible?cyan:muted.withAlpha(110),size:30),
   const SizedBox(width:10),
   Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     VccText('VCC кабинет клиента',style:TextStyle(fontWeight:FontWeight.w700,fontSize:15,color:eligible?null:muted.withAlpha(155))),
     VccText(eligible?'Управление клиентским профилем':cloudExclusive,style:TextStyle(color:eligible?muted:muted.withAlpha(175),fontSize:11)),
   ])),
   TextButton(onPressed:eligible?onOpen:null,child:const VccText('Открыть')),
 ]));
}

// A single obscured input accepts the URL or the panel's copy-access text.
class _PortalBindingDialog extends StatefulWidget {
 const _PortalBindingDialog();
 @override State<_PortalBindingDialog> createState()=>_PortalBindingDialogState();
}
class _PortalBindingDialogState extends State<_PortalBindingDialog> {
 final controller=TextEditingController();
 PortalInput? pasted;
 String? error;
 @override void dispose(){controller.dispose();super.dispose();}
 void submit(){
   final value=pasted??parsePortalInput(controller.text);
   if(value==null){setState(()=>error='Нужна защищённая ссылка кабинета vps-control.cc.');return;}
   Navigator.pop(context,value);
 }
 Future<void> paste()async{
   try{
     final data=await Clipboard.getData(Clipboard.kTextPlain);
     if(!mounted)return;
     final value=parsePortalInput(data?.text??'');
     if(value==null){setState(()=>error='Нужна защищённая ссылка кабинета vps-control.cc.');return;}
     controller.text=value.url.toString();
     setState((){pasted=value;error=null;});
   }catch(_){if(mounted)setState(()=>error='Не удалось прочитать буфер обмена.');}
 }
 @override Widget build(BuildContext context)=>AlertDialog(
   title:const VccText('Привязать кабинет'),
   content:TextField(key:const ValueKey('portal-binding-input'),controller:controller,
     autocorrect:false,enableSuggestions:false,obscureText:true,onChanged:(_){setState((){pasted=null;error=null;});},
     decoration:InputDecoration(labelText:tr('Защищённая ссылка кабинета'),hintText:'https://vps-control.cc/client/#…',
       errorText:error==null?null:tr(error!),errorMaxLines:3,
       suffixIcon:IconButton(key:const ValueKey('portal-binding-paste'),tooltip:tr('Вставить'),onPressed:paste,icon:const Icon(Icons.content_paste)))),
   actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const VccText('Отмена')),
     FilledButton(key:const ValueKey('portal-binding-submit'),onPressed:submit,child:const VccText('Привязать'))]);
}

// Native page using verified PROD portal endpoints. No browser or WebView.
class CloudControlPage extends StatefulWidget {
 final String name,protocol,topology;
 final String? localConfig,localShare;
 final String? entry,exit,country;
 final bool isVcc,autoDetected;
 final Uri? portal,subscription;
 final PortalTransport transport;
 final SecureStore? secureStore;
 final ValueChanged<Uri?> onPortalChanged;
 final Future<CloudRefreshResult> Function()? onRefresh;
 final Future<void> Function()? onEdit;
 final Future<bool> Function()? onDelete;
 const CloudControlPage({super.key,required this.name,required this.protocol,required this.topology,this.localConfig,this.localShare,required this.entry,required this.exit,required this.country,required this.isVcc,this.autoDetected=false,required this.portal,this.subscription,this.transport=prodPortalTransport,this.secureStore,required this.onPortalChanged,this.onRefresh,this.onEdit,this.onDelete});
 @override State<CloudControlPage> createState()=>_CloudControlPageState();
}
class _CloudControlPageState extends State<CloudControlPage> {
 Uri? linked;bool refreshing=false,removing=false,detected=false;String? status;
 final password=TextEditingController();PortalSession? session;Map<String,dynamic>? account,stats,guests;bool loading=false;String period='24h';
 int section=0;bool inventoryConfirmed=false;bool guestsAttempted=false,mutationRunning=false;
 String? pendingLabel,statsNotice,guestNotice;
 bool storedSession=false,rememberLogin=true,restoringSession=false;
 String? get sessionKey=>canLogin?portalSessionKey(widget.subscription!):null;
 bool get guestReady=>inventoryConfirmed&&guestPolicy.ready;
 void resetDashboard(){section=0;inventoryConfirmed=false;guestsAttempted=false;statsNotice=null;guestNotice=null;}
 void notify(String message){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:VccText(message),duration:const Duration(seconds:3)));}

 bool get canLogin=>widget.isVcc&&widget.subscription!=null&&vccSubscription(widget.subscription!)&&widget.subscription!.pathSegments.length==2;
 bool get signedIn=>session?.authenticated==true&&account!=null;
 // Keep actions locked while the export dialog is open, independently of network activity.
 bool get locked=>loading||removing||refreshing||mutationRunning;
 void clearAccount(){final old=session;session=null;account=null;stats=null;guests=null;storedSession=false;resetDashboard();password.clear();if(old!=null)unawaited(old.logout());}
 Future<bool> forgetSavedSession()async{
  final key=sessionKey,storage=widget.secureStore;if(key==null||storage==null)return true;
  try{await storage.remove(key);storedSession=false;return true;}catch(_){if(mounted)setState(()=>status='Не удалось удалить сохранённую сессию из защищённого хранилища.');return false;}
 }
 Future<void> restoreSavedSession()async{
  final storage=widget.secureStore,key=sessionKey,source=widget.subscription;
  if(storage==null||key==null||source==null||locked)return;
  setState((){restoringSession=true;loading=true;pendingLabel='Восстанавливаем вход…';status=null;});
  PortalSession? next;var success=false;
  try{
   final raw=await storage.read(key);if(!mounted||raw==null)return;
   final data=portalMap(jsonDecode(raw));final value=data['portal'];final u=value is String?Uri.tryParse(value):null;
   if(u==null||!portalUrl(u)||data['subscription']!=source.toString()){await storage.remove(key);return;}
   if(linked!=null&&linked!=u){await storage.remove(key);return;}
   if(linked==null){setState(()=>linked=u);widget.onPortalChanged(u);}
   final candidate=PortalSession(u,source,transport:widget.transport);next=candidate;session=candidate;
   final restored=await candidate.resume(data);
   if(!mounted||session!=candidate){candidate.detach();return;}
   setState((){account=restored;storedSession=true;status=null;});success=true;
  }on PortalFailure catch(e){if(!mounted)return;if([401,403,404].contains(e.code)){await forgetSavedSession();if(mounted)setState(()=>status='Сохранённая сессия недействительна. Войдите снова.');}else{setState(()=>status='Не удалось восстановить вход. Повторите при доступной сети.');}}
  catch(_){if(mounted)setState(()=>status='Защищённое хранилище недоступна или сохранённая сессия повреждена.');}
  finally{if(mounted)setState((){restoringSession=false;loading=false;pendingLabel=null;});}
  if(success&&mounted&&session==next&&account?['statistics_available']==true)await fetchData(false);
 }
 @override void dispose(){vccEnglish.removeListener(languageChanged);final old=session;session=null;if(old!=null){if(storedSession||restoringSession){old.detach();}else{unawaited(old.logout());}}password.dispose();super.dispose();}
 Future<void> signIn() async {
  final u=linked,source=widget.subscription; if(locked||!canLogin||u==null||source==null)return;
  final secret=password.text;if(secret.isEmpty){setState(()=>status='Введите пароль кабинета.');return;}
  final shouldRemember=rememberLogin&&widget.secureStore!=null;
  if(!shouldRemember&&widget.secureStore!=null){setState(()=>loading=true);final forgotten=await forgetSavedSession();if(!mounted)return;setState(()=>loading=false);if(!forgotten)return;}
  clearAccount();final next=PortalSession(u,source,transport:widget.transport);session=next;setState((){loading=true;pendingLabel='Проверяем пароль и профиль…';status=null;});
  var success=false;
  try{final data=await next.login(secret,remember:shouldRemember);if(!mounted||session!=next){await next.logout();return;}
   if(shouldRemember){try{final record=next.rememberedRecord();if(record==null)throw StateError('missing session');await widget.secureStore!.write(sessionKey!,jsonEncode(record));if(!mounted||session!=next){next.detach();return;}storedSession=true;}catch(_){if(mounted)notify('Вход выполнен, но Защищённое хранилище недоступна. Сессия не сохранена.');}}
   if(!mounted||session!=next)return;setState((){account=data;status=null;});success=true;}
  on PortalFailure catch(e){if(mounted&&session==next)setState((){account=null;status=e.message;});}
  catch(_){if(mounted&&session==next)setState(()=>status='Не удалось войти в кабинет.');}
  finally{if(mounted&&session==next)setState((){loading=false;pendingLabel=null;});}
  // One foreground read after successful login, never a polling timer.
  if(success&&mounted&&session==next&&account?['statistics_available']==true)await fetchData(false);
 }
 Future<void> fetchData(bool guest) async {
  final current=session;if(locked||!signedIn||current==null)return;
  setState((){loading=true;pendingLabel=guest?'Получаем гостей с VPS…':'Получаем статистику с VPS…';status=null;if(guest){inventoryConfirmed=false;guestsAttempted=true;guestNotice=null;}else{statsNotice=null;}});
  try{final data=guest?await current.guests():await current.statistics(period);if(mounted&&session==current)setState((){if(guest){inventoryConfirmed=data['friends_available']==true&&data['friends'] is List&&data['guest_history'] is List;if(inventoryConfirmed||guests==null){guests=data;}guestNotice=inventoryConfirmed?null:'Список не подтверждён VPS.';}else{stats=data;statsNotice=data['available']==true?null:'Нет подтверждённых данных VPS.';}});}
  on PortalFailure catch(e){if(mounted&&session==current)setState((){if(!current.authenticated){clearAccount();unawaited(forgetSavedSession());status=e.message;}else if(guest){guestNotice=e.message;}else{statsNotice=e.message;}});}
  catch(_){if(mounted&&session==current)setState((){if(guest){guestNotice='Не удалось получить список.';}else{statsNotice='Не удалось получить статистику.';}});}
  finally{if(mounted&&(session==current||session==null))setState((){loading=false;pendingLabel=null;});}
  if(!guest&&mounted&&session==current&&signedIn&&section!=0&&!guestsAttempted&&!locked)await fetchData(true);
 }
 Future<void> selectSection(int index)async{
  if(mutationRunning||refreshing||removing)return;setState(()=>section=index);
  if(index!=0&&!guestsAttempted&&!locked)await fetchData(true);
 }
 Future<void> signOut() async {if(locked)return;setState(()=>loading=true);final forgotten=await forgetSavedSession();if(!mounted)return;if(!forgotten){setState(()=>loading=false);notify('Не удалось удалить сохранённый вход.');return;}final old=session;setState((){session=null;account=null;stats=null;guests=null;resetDashboard();password.clear();loading=true;pendingLabel='Завершаем сессию…';status=null;});try{await old?.logout();}finally{if(mounted)setState((){loading=false;pendingLabel=null;});}}

 void languageChanged(){if(mounted)setState((){});}
 @override void initState(){super.initState();vccEnglish.addListener(languageChanged);final u=widget.portal;linked=widget.isVcc&&u!=null&&portalUrl(u)?u:null;detected=linked!=null&&widget.autoDetected;if(widget.secureStore!=null)WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)unawaited(restoreSavedSession());});}
 Future<void> link() async {
   if(!widget.isVcc||locked)return;
   final value=await showDialog<PortalInput>(context:context,builder:(_)=>const _PortalBindingDialog());
   if(!mounted||value==null||!widget.isVcc||!portalUrl(value.url))return;
   if(value.url==linked){
     if(!signedIn&&value.password!=null)setState(()=>password.text=value.password!);
     return;
   }
   setState(()=>loading=true);
   final forgotten=await forgetSavedSession();if(!mounted)return;
   if(!forgotten){setState(()=>loading=false);return;}
   widget.onPortalChanged(value.url);
   setState((){loading=false;clearAccount();linked=value.url;detected=false;password.text=value.password??'';status='Ссылка сохранена локально. Принадлежность профилю не проверена.';});
 }
 Future<void> unlinkCabinet()async{
  if(locked)return;setState(()=>loading=true);
  final ok=await forgetSavedSession();if(!mounted)return;
  if(!ok){setState(()=>loading=false);return;}
  widget.onPortalChanged(null);setState((){clearAccount();linked=null;detected=false;status=null;loading=false;});
 }
 Future<void> refresh() async {
   if(locked||widget.onRefresh==null)return;setState(()=>refreshing=true);
   try{final result=await widget.onRefresh!();if(!mounted)return;if(result==CloudRefreshResult.changed){notify('Конфигурация изменилась. Откройте кабинет обновлённого профиля.');Navigator.pop(context);return;}setState(()=>status=result==CloudRefreshResult.unchanged?(signedIn?'Подписка актуальна. Сессия кабинета сохранена.':'Подписка актуальна.'):'Не удалось обновить подписку.');notify(status!);}catch(_){if(mounted)setState(()=>status='Не удалось обновить подписку.');}finally{if(mounted)setState(()=>refreshing=false);}
 }
 Future<void> remove() async {
   if(locked||widget.onDelete==null)return;setState(()=>removing=true);
   try{final removed=await widget.onDelete!();if(!mounted)return;if(removed){Navigator.pop(context);}else{setState(()=>status='Профиль сохранён.');}}
   finally{if(mounted)setState(()=>removing=false);}
 }
 Widget field(String label,String value)=>Padding(
  padding:const EdgeInsets.symmetric(vertical:5),
  child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Expanded(flex:5,child:VccText(label,style:const TextStyle(color:muted,fontSize:13,height:1.35))),
   const SizedBox(width:12),
   Expanded(flex:6,child:VccText(value,textAlign:TextAlign.right,style:const TextStyle(fontSize:13,height:1.35,fontWeight:FontWeight.w500))),
  ]));
 ButtonStyle actionStyle({Color? color})=>OutlinedButton.styleFrom(foregroundColor:color??cyan,minimumSize:const Size(0,44),padding:const EdgeInsets.symmetric(horizontal:10,vertical:10),textStyle:const TextStyle(fontSize:13,fontWeight:FontWeight.w600),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12)),side:BorderSide(color:(color??cyan).withAlpha(90)));
 Widget twoLineAction(IconData icon,String label)=>FittedBox(fit:BoxFit.scaleDown,child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(icon,size:17),const SizedBox(width:8),Text(tr(label).replaceFirst(' ','\n'),textAlign:TextAlign.center)]));
 Widget actionPair(Widget first,Widget second)=>Row(crossAxisAlignment:CrossAxisAlignment.start,children:[Expanded(child:SizedBox(height:52,child:first)),const SizedBox(width:12),Expanded(child:SizedBox(height:52,child:second))]);
 Widget profileActions({bool closeAfterEdit=false,bool includeCabinet=false})=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
  actionPair(
   OutlinedButton(style:actionStyle(),onPressed:widget.onEdit==null||locked?null:()async{await widget.onEdit!();if(closeAfterEdit&&mounted)Navigator.pop(context);},child:twoLineAction(Icons.edit_outlined,'Редактировать JSON')),
   OutlinedButton(style:actionStyle(),onPressed:locked||widget.onRefresh==null?null:refresh,child:twoLineAction(Icons.refresh,refreshing?'Обновляем…':'Обновить подписку'))),
  if(includeCabinet)...[
   const SizedBox(height:16),const Divider(height:1),const SizedBox(height:12),
   const VccText('Привязка кабинета',style:TextStyle(color:muted,fontSize:12,fontWeight:FontWeight.w600)),const SizedBox(height:8),
   actionPair(OutlinedButton(style:actionStyle(),onPressed:locked?null:link,child:const VccText('Изменить ссылку кабинета',textAlign:TextAlign.center)),OutlinedButton(style:actionStyle(),onPressed:locked?null:()async{if(!await confirm('Отвязать кабинет от этого профиля?'))return;if(!mounted||locked)return;await unlinkCabinet();},child:const VccText('Отвязать кабинет',textAlign:TextAlign.center))),
  ],
  const SizedBox(height:16),const Divider(height:1),const SizedBox(height:12),
  OutlinedButton.icon(style:actionStyle(color:const Color(0xfffca5a5)),onPressed:locked||widget.onDelete==null?null:remove,icon:const Icon(Icons.delete_outline,size:17),label:VccText(removing?'Удаляем…':'Удалить из приложения',textAlign:TextAlign.center)),
 ]);
 Widget unavailableItem(IconData icon,String name)=>ListTile(contentPadding:EdgeInsets.zero,enabled:false,leading:Icon(icon,color:muted.withAlpha(105)),title:VccText(name,style:TextStyle(fontSize:13,color:muted.withAlpha(140))),trailing:Icon(Icons.lock_outline,size:15,color:muted.withAlpha(110)));
 GuestPolicy get guestPolicy=>GuestPolicy(guests??portalMap(account?['guest_access']));
 String? guestId(Map<String,dynamic> row){final id=row['id'];return id is String&&RegExp(r'^[a-f0-9]{24}$').hasMatch(id)?id:null;}
 Future<bool> confirm(String message)async=>await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const VccText('Подтвердите действие'),content:VccText(message),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const VccText('Отмена')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const VccText('Подтвердить'))]))??false;
 Future<void> createGuest()async{if(locked||!signedIn||!guestReady)return;final draft=await showDialog<GuestDraft>(context:context,builder:(_)=>GuestCreateDialog(policy:guestPolicy));if(!mounted||draft==null||locked||!signedIn)return;await guestOperation('issue',draft:draft);}
 Future<void> guestOperation(String action,{String? id,GuestDraft? draft})async{
  final current=session;if(locked||!signedIn||current==null||!inventoryConfirmed||guests?['friends_available']!=true)return;
  if(action=='issue'&&!guestReady)return;
  if(action.startsWith('history_clear')&&guests?['history_clear_available']!=true)return;
  if(action=='revoke'||action.startsWith('history_clear')){if(!await confirm(action=='revoke'?'Отозвать доступ этого гостя?':'Окончательно удалить завершённые записи из истории?'))return;}
  if(!mounted||locked||session!=current||!current.authenticated)return;
  final mutation=action!='profile';
  setState((){loading=true;mutationRunning=true;status=null;guestNotice=null;pendingLabel=switch(action){'issue'=>'Создаём гостевой доступ на VPS…','revoke'=>'Отзываем гостевой доступ…','profile'=>'Получаем гостевую конфигурацию…',_=>'Очищаем историю…'};if(mutation)inventoryConfirmed=false;});
  var refreshInventory=false;
  try{final result=await current.guestAction(action,id:id,proposal:draft?.proposal,name:draft?.name);if(!mounted||session!=current)return;
   // The mutation is never repeated. Refresh inventory once, separately from its result.
   refreshInventory=mutation;
   final profile=portalMap(result['profile']);
   final returnedFriends=guestRows(result['friends']),returnedHistory=guestRows(result['guest_history']);
   // A response containing the affected member is a useful snapshot, not an admission check.
   final hasAffected=action=='issue'&&guestId(profile)!=null&&returnedFriends.any((r)=>guestId(r)==guestId(profile))||action=='revoke'&&id!=null&&returnedHistory.any((r)=>guestId(r)==id)&&!returnedFriends.any((r)=>guestId(r)==id);
   setState((){guestNotice=switch(action){'issue'=>'Гостевой доступ создан.','revoke'=>'Доступ отозван.','profile'=>'Гостевая конфигурация получена.',_=>'История обновлена.'};
     if(mutation){section=action.startsWith('history_clear')?2:action=='revoke'?2:1;}
     if(hasAffected&&guests!=null&&result['friends'] is List&&result['guest_history'] is List){guests={...guests!,'friends':returnedFriends,'guest_history':returnedHistory,'issuance_available':false,'history_clear_available':false};}
     pendingLabel=(action=='issue'||action=='profile')?'Конфигурация готова.':'Операция подтверждена.';
   });
   if((action=='issue'||action=='profile')&&profile.isNotEmpty){
    // The VPS has replied. Stop indeterminate network animations before
    // presenting the result, but retain mutationRunning until the dialog closes.
    setState((){loading=false;pendingLabel=null;});
    await showGuestProfile(profile);
   }
  } on PortalFailure catch(e){if(mounted&&session==current)setState((){if(!current.authenticated){clearAccount();unawaited(forgetSavedSession());status=e.message;}else{inventoryConfirmed=false;guestNotice='${e.message} Обновите список перед повтором.';}});}
  catch(_){if(mounted&&session==current)setState((){inventoryConfirmed=false;guestNotice='Результат не подтверждён. Обновите список гостей, не повторяйте операцию вслепую.';});}
  finally{if(mounted&&(session==current||session==null))setState((){loading=false;mutationRunning=false;pendingLabel=null;});}
  if(refreshInventory&&mounted&&session==current&&current.authenticated){final confirmation=guestNotice;await fetchData(true);if(mounted&&session==current){if(inventoryConfirmed){notify(confirmation??'Список обновлён.');}else{setState(()=>guestNotice='${confirmation??'Операция подтверждена.'} ${guestNotice??'Не удалось обновить список.'}');}}}
 }
 Future<void> showGuestProfile(Map<String,dynamic> profile)async{
  if(!mounted)return;
  final sub=profile['subscription'];final u=sub is String?Uri.tryParse(sub):null;
  final valid=u!=null&&vccSubscription(u)&&u.pathSegments.length==3&&u.pathSegments[1]=='guest';
  final uri=profile['uri'];final config=profile['config'];
  await showDialog<void>(context:context,builder:(c)=>GuestExportDialog(label:portalText(profile['label'],fallback:'Гостевой профиль'),subscription:valid?sub as String:null,uri:uri is String&&uri.startsWith('vless://')?uri:null,config:config is Map<String,dynamic>?jsonEncode(config):null));
 }
 String guestExpiry(Object? value){if(value is! int||value<=0||value>253402300799)return '—';try{final d=DateTime.fromMillisecondsSinceEpoch(value*1000,isUtc:true).toLocal();return '${d.day.toString().padLeft(2,'0')}.${d.month.toString().padLeft(2,'0')}.${d.year} ${d.hour.toString().padLeft(2,'0')}:${d.minute.toString().padLeft(2,'0')}';}catch(_){return '—';}}
 String guestState(Object? state)=>switch(state){'active'=>'Активен','revoked'=>'Отозван','expired'=>'Истёк','exhausted'=>'Лимит исчерпан',_=>'Статус не подтверждён'};
 Widget guestList(String title,Object? value,{bool history=false}){
  final rows=guestRows(value);return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[VccText('$title · ${rows.length}',style:const TextStyle(fontWeight:FontWeight.w700,fontSize:15)),const SizedBox(height:8),
   if(value is! List)const VccText('Нет подтверждённых данных.',style:TextStyle(color:muted))else if(rows.isEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:18),child:Column(children:[Icon(history?Icons.history:Icons.group_add_outlined,color:muted,size:28),const SizedBox(height:8),VccText(history?'История пока пуста':'Пока нет гостей',style:const TextStyle(color:muted)),if(!history)const VccText('Создайте отдельный доступ для друга.',style:TextStyle(color:muted,fontSize:12))])),
   for(final r in rows.take(200))Padding(padding:const EdgeInsets.only(bottom:8),child:guestCard(r,history:history))]);
 }
 Widget guestCard(Map<String,dynamic> r,{required bool history}){
  final id=guestId(r),state=guestState(r['state']);final allowed=id!=null&&!locked&&inventoryConfirmed;
  final services=r['services'];final color=r['state']=='active'?green:muted;
  final traffic=guestInt(r['traffic_mb']),speed=guestInt(r['speed_mbps']);
  final labels=services is List?services.whereType<String>().where(serviceLabels.containsKey).map((s)=>serviceLabels[s]!).toList():<String>[];
  const danger=Color(0xfffca5a5);
  return Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(gradient:const LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xff17233a),Color(0xff10182d)]),borderRadius:BorderRadius.circular(16),border:Border.all(color:const Color(0x505e78b4))),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
   Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
    Container(width:36,height:36,decoration:BoxDecoration(color:cyan.withAlpha(25),borderRadius:BorderRadius.circular(10)),child:const Icon(Icons.person_outline,color:cyan,size:21)),const SizedBox(width:12),
    Expanded(child:Text(portalText(r['label'],fallback:tr('Гость')),style:const TextStyle(fontWeight:FontWeight.w700,fontSize:15),maxLines:2,overflow:TextOverflow.ellipsis)),const SizedBox(width:8),
    Expanded(child:Align(alignment:Alignment.centerRight,child:Container(padding:const EdgeInsets.symmetric(horizontal:10,vertical:6),decoration:BoxDecoration(color:color.withAlpha(24),borderRadius:BorderRadius.circular(20),border:Border.all(color:color.withAlpha(60))),child:VccText(state,textAlign:TextAlign.center,style:TextStyle(color:color,fontSize:11,fontWeight:FontWeight.w600)))))]),
   if(labels.isNotEmpty)...[const SizedBox(height:12),Wrap(spacing:6,runSpacing:6,children:[for(final label in labels)Container(padding:const EdgeInsets.symmetric(horizontal:9,vertical:5),decoration:BoxDecoration(color:const Color(0xff20334a),borderRadius:BorderRadius.circular(8)),child:VccText(label,style:const TextStyle(color:cyan,fontSize:11)))])],
   const SizedBox(height:12),const Divider(height:1),const SizedBox(height:8),
   field('Трафик',webBytes(r['used_bytes'])),field('Скорость',speed==null?'—':'$speed Мбит/с'),field('Действует до',guestExpiry(r['expires'])),field('Лимит трафика',traffic==0?'Без дополнительного лимита':traffic==null?'—':'$traffic МБ'),
   if(!history||guests?['history_clear_available']==true)...[const SizedBox(height:8),const Divider(height:1),const SizedBox(height:12)],
   if(!history)actionPair(
    OutlinedButton.icon(style:actionStyle(),onPressed:allowed&&guestPolicy.data['enabled']==true?()=>guestOperation('profile',id:id):null,icon:const Icon(Icons.qr_code_rounded,size:17),label:const VccText('Конфигурация',textAlign:TextAlign.center)),
    OutlinedButton.icon(style:actionStyle(color:danger),onPressed:allowed?()=>guestOperation('revoke',id:id):null,icon:const Icon(Icons.block,size:17),label:const VccText('Отозвать',textAlign:TextAlign.center))),
   if(history&&guests?['history_clear_available']==true)OutlinedButton.icon(style:actionStyle(color:danger),onPressed:allowed?()=>guestOperation('history_clear',id:id):null,icon:const Icon(Icons.delete_outline,size:17),label:const VccText('Удалить из истории',textAlign:TextAlign.center)),
  ]));
 }
 String webBytes(Object? value){if(value is! int||value<0)return '—';return value>=1000000000?'${(value/1000000000).toStringAsFixed(2)} ГБ':'${(value/1000000).toStringAsFixed(2)} МБ';}
 String countryName(String? code)=>const {'RU':'Россия','SE':'Швеция','AL':'Албания','DE':'Германия','FI':'Финляндия','NL':'Нидерланды','FR':'Франция','GB':'Великобритания','US':'США','CZ':'Чехия','PL':'Польша','AT':'Австрия','CH':'Швейцария','EE':'Эстония','LV':'Латвия','LT':'Литва','TR':'Турция','NO':'Норвегия' }[code]??code??'Не определена';
 String? get displayExitCountry=>widget.country??serverExitCountry;
 String? get serverExitCountry {final values=account?['exit_countries'];return values is List&&values.length==1&&values.first is String?values.first as String:null;}
 String get displayTopology {final k=portalMap(account?['topology'])['kind'];return k=='single'?'Одиночное':k=='cascade'?'Каскад':widget.topology;}
 Future<void> personalMethods()async{
  if(!signedIn||locked)return;
  await showDialog<void>(context:context,builder:(_)=>GuestExportDialog(
   label:'Мои способы подключения',personal:true,subscription:widget.subscription?.toString(),
   uri:widget.localShare,config:widget.localConfig));
 }

 Widget serverTopology(){
  final nodes=guestRows(portalMap(account?['topology'])['nodes']);
  if(nodes.isEmpty)return const Padding(padding:EdgeInsets.symmetric(vertical:8),child:VccText('Топология не предоставлена сервером.',style:TextStyle(color:muted)));
  Widget node(Widget symbol,String title,String role)=>Column(mainAxisSize:MainAxisSize.min,children:[
   Container(width:44,height:44,alignment:Alignment.center,decoration:BoxDecoration(color:const Color(0xff20334d),borderRadius:BorderRadius.circular(12),border:Border.all(color:const Color(0x5056e5ff))),child:symbol),
   const SizedBox(height:8),VccText(title,textAlign:TextAlign.center,style:const TextStyle(fontSize:12,fontWeight:FontWeight.w600),maxLines:2,overflow:TextOverflow.ellipsis),
   const SizedBox(height:3),VccText(role,textAlign:TextAlign.center,style:const TextStyle(color:muted,fontSize:10)),
  ]);
  final stages=<Widget>[
   node(const Icon(Icons.laptop_mac,color:cyan,size:24),'Клиент','Устройство'),
   for(final n in nodes)node(VccText(flagEmoji(n['country'] is String?n['country']:null),style:const TextStyle(fontSize:24)),countryName(n['country'] is String?n['country']:null),switch(n['role']){'entry'=>'Вход','exit'=>'Выход','single'=>'VPS',_=>'VPS'}),
   node(const Icon(Icons.public,color:violet,size:24),'Интернет','Сеть'),
  ];
  Widget line(double width)=>SizedBox(width:width,child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[for(var i=0;i<stages.length;i++)...[if(i>0)const Padding(padding:EdgeInsets.only(top:15),child:Icon(Icons.arrow_forward_rounded,size:16,color:muted)),Expanded(child:stages[i])]]));
  return LayoutBuilder(builder:(context,constraints){final minWidth=stages.length*76.0+(stages.length-1)*16.0;final width=constraints.maxWidth;return Padding(padding:const EdgeInsets.symmetric(vertical:8),child:width>=minWidth?line(width):SingleChildScrollView(scrollDirection:Axis.horizontal,child:line(minWidth)));});
 }
 Widget heading(IconData icon,String title,{Widget? trailing})=>Row(children:[Icon(icon,color:cyan,size:19),const SizedBox(width:8),Expanded(child:VccText(title,style:const TextStyle(fontWeight:FontWeight.w700,fontSize:16))),if(trailing!=null)trailing]);
 Widget notice(String message,{bool warning=false})=>Container(width:double.infinity,margin:const EdgeInsets.only(top:10),padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:warning?const Color(0x20fbbf24):const Color(0x2056e5ff),borderRadius:BorderRadius.circular(10)),child:VccText(message,style:TextStyle(color:warning?const Color(0xfffcd34d):cyan,fontSize:12)));
 Widget metric(String title,String value,IconData icon,Color color)=>Expanded(child:Container(padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:const Color(0xff10182d),borderRadius:BorderRadius.circular(12),border:Border.all(color:color.withAlpha(55))),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Icon(icon,color:color,size:17),const SizedBox(width:6),Flexible(child:VccText(title,style:const TextStyle(color:muted,fontSize:12)))]),const SizedBox(height:8),FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerLeft,child:VccText(value,style:TextStyle(color:color,fontSize:19,fontWeight:FontWeight.w700)))])));
 Widget overview(){final data=portalMap(stats?['stats']);final down=data['down'],up=data['up'];final total=down is int&&up is int&&down>=0&&up>=0?webBytes(down+up):'—';final valid=stats?['available']==true;final enabled=account?['statistics_available']==true;
  return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
   VccPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[heading(Icons.account_tree_outlined,'Подключение'),const SizedBox(height:12),serverTopology(),const SizedBox(height:12),OutlinedButton.icon(style:actionStyle(),onPressed:locked?null:personalMethods,icon:const Icon(Icons.devices,size:17),label:const VccText('Мои способы подключения',textAlign:TextAlign.center))])),const SizedBox(height:12),
   VccPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[heading(Icons.bar_chart_rounded,'Личная статистика',trailing:IconButton(tooltip:tr('Получить статистику'),onPressed:locked||!enabled?null:()=>fetchData(false),icon:const Icon(Icons.refresh))),const SizedBox(height:8),
   Wrap(spacing:6,runSpacing:4,children:[for(final option in const [('24h','24 часа'),('7d','7 дней'),('30d','30 дней')])ChoiceChip(label:VccText(option.$2),selected:period==option.$1,onSelected:locked||!enabled?null:(v){if(v&&period!=option.$1){setState((){period=option.$1;stats=null;});unawaited(fetchData(false));}})]),const SizedBox(height:12),
   if(!enabled)const VccText('Статистика не разрешена для этого профиля.',style:TextStyle(color:muted))else ...[Row(children:[metric('Загрузка',valid?webBytes(down):'—',Icons.arrow_downward,cyan),const SizedBox(width:8),metric('Отдача',valid?webBytes(up):'—',Icons.arrow_upward,violet)]),const SizedBox(height:10),field('Всего за период',valid?total:'—'),if(valid)...[field('Квота',data['quota_bytes']==0?'Без лимита':webBytes(data['quota_bytes'])),if(data['quota_bytes'] is int&&(data['quota_bytes'] as int)>0)...[field('Использовано',webBytes(data['used_bytes'])),field('Период квоты',switch(data['quota_period']){'daily'=>'День','monthly'=>'Месяц',_=>'—'})],field('Обновлено',guestExpiry(data['checked_at'])),VccText(data['fresh']==true&&statsNotice==null?'Данные с VPS подтверждены':'Последние полученные данные · проверьте актуальность',style:const TextStyle(color:muted,fontSize:12))],if(statsNotice!=null)notice(statsNotice!,warning:true),if(!valid&&statsNotice==null&&!loading)const VccText('Нет данных за выбранный период.',style:TextStyle(color:muted,fontSize:12))],
   ])),const SizedBox(height:12),VccPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[heading(Icons.tune,'Настройки профиля'),if(widget.entry!=null)...[const SizedBox(height:8),field('Входной IP',widget.entry!)],const SizedBox(height:12),profileActions(includeCabinet:true),if(status!=null)notice(status!)]))]);}
 Widget guestDashboard(bool history){final p=guestPolicy;final verified=guests?['friends_available']==true;final listKey = history ? 'guest_history' : 'friends';
  final entries = guests?[listKey];
  final rows = guestRows(entries);
  return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
  VccPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[heading(history?Icons.history:Icons.group_outlined,history?'История доступов':'Гостевой доступ',trailing:IconButton(tooltip:tr('Обновить гостей и историю'),onPressed:locked?null:()=>fetchData(true),icon:const Icon(Icons.refresh))),const SizedBox(height:10),
   if(verified&&!inventoryConfirmed&&!loading)notice('Показан последний полученный список, не актуальное состояние VPS.',warning:true),if(!history)...[Row(children:[metric('Активные гости',verified?'${p.active.length} / ${p.maxGuests}':p.maxGuests>0?'— / ${p.maxGuests}':'—',Icons.people_outline,cyan),const SizedBox(width:8),metric('Скорость гостя','${p.limits['max_speed_mbps']??'—'} Мбит/с',Icons.speed,violet)]),const SizedBox(height:8),field('Общая скорость',p.limits['group_speed_mbps']==null?'—':p.group==0?'Без общего лимита':'${p.group} Мбит/с'),if(p.remainingSpeed!=null&&verified)field('Свободный бюджет скорости','${p.remainingSpeed} Мбит/с'),field('Срок доступа',p.forever?'Допускается бессрочно':'До ${p.days.isEmpty?0:p.days.last} дн. / ${p.hours.length} ч.'),field('Трафик гостю',p.limits['max_traffic_mb']==null?'—':p.maxTraffic==0?'Без дополнительного лимита':'${p.maxTraffic} МБ'),if(p.data['enabled']==false)notice('Гостевой доступ отключён владельцем.',warning:true),if(guestNotice!=null)notice(guestNotice!,warning:!inventoryConfirmed),if(!inventoryConfirmed&&!loading)notice('Список нужно подтвердить на VPS перед изменениями.',warning:true),if(p.data['live_reason'] is String)notice(portalText(p.data['live_reason']),warning:true),const SizedBox(height:10),SizedBox(width:double.infinity,child:FilledButton.icon(onPressed:locked||!guestReady?null:createGuest,icon:const Icon(Icons.person_add_alt_1),label:const VccText('Создать гостя')))]else ...[if(guestNotice!=null)notice(guestNotice!,warning:!inventoryConfirmed),if(!inventoryConfirmed&&!loading)notice('Обновите список для подтверждения истории.',warning:true),if(inventoryConfirmed&&rows.isNotEmpty&&guests?['history_clear_available']==true)TextButton.icon(onPressed:locked?null:()=>guestOperation('history_clear_all'),icon:const Icon(Icons.delete_sweep),label:const VccText('Очистить историю'))],
  ])),const SizedBox(height:12),VccPanel(child:!verified?VccText(loading?'Загружаем данные…':'Нет подтверждённых данных VPS.',style:const TextStyle(color:muted)):guestList(history ? 'Завершённые доступы' : 'Активные гости', entries, history: history))]);}
 Widget dashboard(BuildContext context)=>PopScope(canPop:!mutationRunning&&!refreshing&&!removing,child:Scaffold(appBar:AppBar(title:const VccText('VCC кабинет клиента',style:TextStyle(fontSize:18,fontWeight:FontWeight.w600)),actions:[IconButton(tooltip:tr('Выйти из кабинета'),onPressed:locked?null:signOut,icon:const Icon(Icons.logout))]),body:VccBackground(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:620),child:Column(children:[
  Padding(padding:const EdgeInsets.fromLTRB(14,10,14,4),child:VccPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[const Icon(Icons.person_outline_rounded,color:cyan,size:32),const SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(portalText(account!['label'],fallback:widget.name),style:const TextStyle(fontSize:18,fontWeight:FontWeight.w700),maxLines:2,overflow:TextOverflow.ellipsis),const VccText('Кабинет подтверждён сервером',style:TextStyle(color:green,fontSize:11))])),VccText(flagEmoji(displayExitCountry),style:const TextStyle(fontSize:24))]),const SizedBox(height:8),VccText('$displayTopology${displayExitCountry==null?'':' · ${countryName(displayExitCountry)}'}',style:const TextStyle(color:muted,fontSize:12)),
  const SizedBox(height:8),Row(children:[for(final item in const [(0,'Обзор',Icons.dashboard_outlined),(1,'Гости',Icons.group_outlined),(2,'История',Icons.history)])Expanded(child:Padding(padding:const EdgeInsets.symmetric(horizontal:2),child:TextButton(onPressed:mutationRunning||refreshing||removing?null:()=>selectSection(item.$1),style:TextButton.styleFrom(backgroundColor:section==item.$1?const Color(0xff233857):Colors.transparent,foregroundColor:section==item.$1?cyan:muted,padding:const EdgeInsets.symmetric(vertical:10,horizontal:2),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10))),child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(item.$3,size:18),const SizedBox(height:3),VccText(item.$2,style:const TextStyle(fontSize:12))]))))]),
  if(loading||refreshing||removing)...[const SizedBox(height:8),Row(children:[const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)),const SizedBox(width:8),Expanded(child:VccText(pendingLabel??(refreshing?'Обновляем подписку…':'Удаляем профиль…'),style:const TextStyle(color:cyan,fontSize:12)))]),const SizedBox(height:5),const VccText('Операция выполняется. Дождитесь ответа VPS.',style:TextStyle(color:muted,fontSize:11))],
  ]))),Expanded(child:ListView(key:ValueKey('cloud-section-$section'),padding:const EdgeInsets.fromLTRB(14,8,14,20),children:[section==0?overview():guestDashboard(section==2)]))
 ]))))));
 @override Widget build(BuildContext context)=>signedIn?dashboard(context):Scaffold(appBar:AppBar(title:const VccText('VCC кабинет клиента',style:TextStyle(fontSize:18,fontWeight:FontWeight.w600))),body:VccBackground(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:580),child:ListView(padding:const EdgeInsets.all(18),children:[
   VccPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[const Icon(Icons.person_outline_rounded,color:cyan,size:32),const SizedBox(width:10),Expanded(child:Text(signedIn?portalText(account!['label'],fallback:widget.name):widget.name,style:const TextStyle(fontSize:19,fontWeight:FontWeight.w700))),VccText(flagEmoji(displayExitCountry),style:const TextStyle(fontSize:23))]),const SizedBox(height:8),if(displayTopology!='Тип не указан')field('Тип',displayTopology),if(widget.entry!=null)field('Входной IP',widget.entry!),if(widget.exit!=null)field('Последний выходной IP',widget.exit!),const SizedBox(height:12),profileActions(closeAfterEdit:true)])),
   const SizedBox(height:12),VccPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Row(children:[Icon(widget.isVcc?Icons.person_outline_rounded:Icons.lock_outline,color:widget.isVcc?cyan:muted),const SizedBox(width:8),const Expanded(child:VccText('Клиентский кабинет',style:TextStyle(fontSize:17,fontWeight:FontWeight.w700)))]),const SizedBox(height:8),
     if(!widget.isVcc)const VccText(cloudExclusive,style:TextStyle(color:muted))else ...[
       VccText(restoringSession?'Восстанавливаем сохранённый вход…':signedIn?'Кабинет подтверждён сервером':linked==null?'Кабинет не обнаружен автоматически. Добавьте ссылку.':detected?'Ссылка обнаружена в подписке · требуется авторизация.':'Ссылка привязана · требуется пароль.',style:TextStyle(color:signedIn?cyan:muted)),
       if(!canLogin)const Padding(padding:EdgeInsets.only(top:8),child:VccText('Для кабинета владельца нужна персональная подписка VCC.',style:TextStyle(color:muted,fontSize:12))),
       if(signedIn)...[field('Клиент',portalText(account!['label'])),serverTopology(),field('Статус профиля','Подтверждён сервером'),OutlinedButton.icon(onPressed:locked?null:personalMethods,icon:const Icon(Icons.copy),label:const VccText('Мои способы подключения')),TextButton(onPressed:locked?null:signOut,child:const VccText('Выйти из кабинета'))]else if(linked!=null&&!restoringSession)...[
         const SizedBox(height:8),TextField(controller:password,enabled:canLogin&&!locked,obscureText:true,autocorrect:false,enableSuggestions:false,decoration:InputDecoration(labelText:tr('Пароль кабинета'),prefixIcon:const Icon(Icons.lock_outline)),onSubmitted:(_)=>signIn()),
         if(widget.secureStore!=null)CheckboxListTile(contentPadding:EdgeInsets.zero,controlAffinity:ListTileControlAffinity.leading,dense:true,value:rememberLogin,onChanged:locked?null:(v)=>setState(()=>rememberLogin=v??true),title:const VccText('Запомнить вход',style:TextStyle(fontSize:13))),
         const SizedBox(height:8),SizedBox(width:double.infinity,child:FilledButton(onPressed:canLogin&&!locked?signIn:null,child:VccText(loading?'Вход…':'Войти'))),
         if(widget.secureStore!=null&&status!=null)TextButton(onPressed:locked?null:restoreSavedSession,child:const VccText('Восстановить сохранённый вход')),
       ],
     ],
     const SizedBox(height:12),if(linked==null)SizedBox(width:double.infinity,child:OutlinedButton(style:actionStyle(),onPressed:widget.isVcc&&!locked?link:null,child:const VccText('Привязать кабинет')))else actionPair(OutlinedButton(style:actionStyle(),onPressed:widget.isVcc&&!locked?link:null,child:const VccText('Изменить ссылку',textAlign:TextAlign.center)),OutlinedButton(style:actionStyle(),onPressed:widget.isVcc&&!locked?unlinkCabinet:null,child:const VccText('Отвязать',textAlign:TextAlign.center))),
     if(widget.isVcc)const Padding(padding:EdgeInsets.only(top:8),child:VccText('Пароль не сохраняется. Запомненный вход защищён системным хранилищем.',style:TextStyle(color:muted,fontSize:11))),
     if(loading&&!signedIn)const LinearProgressIndicator(),
     if(status!=null)Padding(padding:const EdgeInsets.only(top:10),child:VccText(status!))
   ])),
   if(!widget.isVcc)...[const SizedBox(height:12),VccPanel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     const VccText('Серверное управление',style:TextStyle(fontSize:16,fontWeight:FontWeight.w700)),const SizedBox(height:8),
     VccText(widget.isVcc?'Войдите в кабинет. Права и лимиты определяет сервер.':cloudExclusive,style:const TextStyle(color:muted,fontSize:12)),unavailableItem(Icons.bar_chart,'Личная статистика'),unavailableItem(Icons.speed,'Трафик и лимиты'),unavailableItem(Icons.group_outlined,'Гостевой доступ'),unavailableItem(Icons.history,'История гостевых доступов'),]))]
 ])))));
}

/// Local QR rendering. The exact payload is kept in our widget, not in
/// a key or semantics label. qr_flutter 4.1.0 has no public data getter.
String exportQrLabel(bool personal,String kind)=>personal?'Личный QR: $kind':'Гостевой QR: $kind';
class GuestQrView extends StatelessWidget {
 final String payload,kind;final bool personal;
 const GuestQrView({super.key,required this.payload,required this.kind,this.personal=false});
 @override Widget build(BuildContext context)=>QrImageView(
  key:ValueKey('guest-qr-render-$kind'),data:payload,version:QrVersions.auto,
  size:228,padding:const EdgeInsets.all(24),backgroundColor:Colors.white,
  semanticsLabel:tr(exportQrLabel(personal,kind)),
  errorStateBuilder:(_,__)=>const Center(child:Padding(padding:EdgeInsets.all(16),child:VccText('Не удалось создать QR. Используйте копирование.',textAlign:TextAlign.center,style:TextStyle(color:Colors.black)))));
}

class GuestExportDialog extends StatefulWidget {
 final String label;final String? subscription,uri,config;final bool personal;
 const GuestExportDialog({super.key,required this.label,this.subscription,this.uri,this.config,this.personal=false});
 @override State<GuestExportDialog> createState()=>_GuestExportDialogState();
}
class _GuestExportDialogState extends State<GuestExportDialog>{
 String? copied;
 bool vlessQr=false;
 Future<void> copy(String kind,String value)async{try{await Clipboard.setData(ClipboardData(text:value));if(mounted)setState(()=>copied=kind);}catch(_){if(mounted)ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content:VccText('Не удалось скопировать. Повторите действие.')));}}
 ButtonStyle copyStyle()=>OutlinedButton.styleFrom(minimumSize:const Size(0,44),padding:const EdgeInsets.symmetric(horizontal:12,vertical:10),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12)),side:const BorderSide(color:Color(0xff405b79)),textStyle:const TextStyle(fontSize:13,fontWeight:FontWeight.w600));
 @override Widget build(BuildContext context){
  final qrData=vlessQr?(widget.uri??widget.subscription):(widget.subscription??widget.uri);
  final qrKind=vlessQr||widget.subscription==null?'VLESS':'Подписка';
  return Dialog(backgroundColor:const Color(0xff121b30),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(20),side:const BorderSide(color:Color(0xff30456e))),insetPadding:const EdgeInsets.symmetric(horizontal:16,vertical:20),child:SizedBox(width:420,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
   Padding(padding:const EdgeInsets.fromLTRB(20,20,20,12),child:Row(children:[Container(width:40,height:40,decoration:BoxDecoration(color:green.withAlpha(25),borderRadius:BorderRadius.circular(12)),child:Icon(widget.personal?Icons.devices:Icons.check_circle_outline,color:widget.personal?cyan:green,size:25)),const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(widget.personal?tr(widget.label):widget.label,style:const TextStyle(fontSize:20,fontWeight:FontWeight.w700),maxLines:2,overflow:TextOverflow.ellipsis),VccText(widget.personal?'Личная конфигурация':'Гостевая конфигурация',style:const TextStyle(color:muted,fontSize:12))]))])),
   Flexible(child:SingleChildScrollView(padding:const EdgeInsets.fromLTRB(20,0,20,16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    VccText(widget.personal?'Используйте личный профиль только на своих устройствах. Для друзей создавайте отдельный гостевой доступ.':'Передавайте только гостевую конфигурацию. Не передавайте ссылку своего кабинета.',textAlign:TextAlign.center,style:const TextStyle(color:muted,fontSize:12,height:1.4)),
    if(qrData!=null)...[
     const SizedBox(height:16),
     if(widget.subscription!=null&&widget.uri!=null)Row(children:[Expanded(child:ChoiceChip(key:const ValueKey('guest-qr-subscription'),label:const Center(child:VccText('Подписка')),selected:!vlessQr,onSelected:(_)=>setState(()=>vlessQr=false))),const SizedBox(width:8),Expanded(child:ChoiceChip(key:const ValueKey('guest-qr-vless'),label:const Center(child:VccText('VLESS')),selected:vlessQr,onSelected:(_)=>setState(()=>vlessQr=true)))]),
     const SizedBox(height:12),Center(child:ClipRRect(borderRadius:BorderRadius.circular(12),child:GuestQrView(payload:qrData,kind:qrKind,personal:widget.personal))),
     const SizedBox(height:8),VccText('QR · $qrKind',textAlign:TextAlign.center,style:const TextStyle(color:muted,fontSize:12)),
    ],
    const SizedBox(height:16),
    if(widget.subscription!=null)FilledButton.icon(style:FilledButton.styleFrom(minimumSize:const Size(0,44),padding:const EdgeInsets.symmetric(horizontal:12,vertical:10),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12)),textStyle:const TextStyle(fontSize:13,fontWeight:FontWeight.w600)),onPressed:()=>copy('Подписка',widget.subscription!),icon:const Icon(Icons.copy,size:18),label:VccText(widget.personal?'Скопировать личную подписку':'Скопировать гостевую подписку',textAlign:TextAlign.center)),
    if(widget.uri!=null)...[const SizedBox(height:8),OutlinedButton.icon(style:copyStyle(),onPressed:()=>copy('VLESS',widget.uri!),icon:const Icon(Icons.copy,size:18),label:const VccText('Скопировать VLESS',textAlign:TextAlign.center))],
    if(widget.config!=null)...[const SizedBox(height:8),OutlinedButton.icon(style:copyStyle(),onPressed:()=>copy('JSON',widget.config!),icon:const Icon(Icons.copy,size:18),label:const VccText('Скопировать JSON',textAlign:TextAlign.center))],
    if(qrData==null&&widget.config==null)const VccText('Сервер не предоставил конфигурацию.',textAlign:TextAlign.center,style:TextStyle(color:muted)),
    if(copied!=null)Padding(padding:const EdgeInsets.only(top:12),child:VccText('$copied: скопировано',textAlign:TextAlign.center,style:const TextStyle(color:green,fontSize:12))),
   ]))),
   const Divider(height:1),Padding(padding:const EdgeInsets.all(16),child:OutlinedButton(style:copyStyle(),onPressed:()=>Navigator.pop(context),child:const VccText('Готово',textAlign:TextAlign.center))),
  ])));
 }
}
