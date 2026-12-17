import 'localization.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'portal_api.dart';
import 'vcc_ui.dart';

const serviceLabels={'all':'Весь интернет','telegram':'Telegram','youtube':'YouTube','instagram':'Instagram','chatgpt':'ChatGPT','spotify':'Spotify'};
const dayChoices=[1,2,3,7,30];
int? guestInt(Object? v)=>v is int&&v>=0?v:null;
List<Map<String,dynamic>> guestRows(Object? v)=>v is List?v.whereType<Map<String,dynamic>>().toList():[];
class GuestPolicy {
 final Map<String,dynamic> data;
 GuestPolicy(this.data);
 Map<String,dynamic> get limits=>portalMap(data['limits']);
 int get maxGuests=>guestInt(limits['max_guests'])??0;
 int get group=>guestInt(limits['group_speed_mbps'])??0;
 int get maxTraffic=>guestInt(limits['max_traffic_mb'])??0;
 List<Map<String,dynamic>> get active=>guestRows(data['friends']);
 int? get remainingSpeed {if(group==0)return null;var used=0;for(final g in active){final rate=guestInt(g['speed_mbps']);if(rate==null)return null;used+=rate;}return math.max(0,group-used);}
 int get speedMax {final cap=math.min(100,guestInt(limits['max_speed_mbps'])??0);return group==0?cap:math.min(cap,remainingSpeed??0);}
 List<String> get services {final allowed=limits['services'];final live=data['live_services'];return serviceLabels.keys.where((s)=>allowed is List&&allowed.contains(s)&&(live is! List||live.contains(s))).toList();}
 List<int> get days=>dayChoices.where((x)=>x<=(guestInt(limits['max_days'])??0)).toList();
 List<int> get hours=>List.generate(math.min(24,guestInt(limits['max_hourly_hours'])??0),(i)=>i+1);
 bool get forever=>limits['allow_forever']==true&&days.contains(30);
 bool get ready=>data['enabled']==true&&data['friends_available']==true&&data['issuance_available']==true&&data['friends'] is List&&active.length<maxGuests&&speedMax>0&&services.isNotEmpty&&(days.isNotEmpty||hours.isNotEmpty||forever);
 String? validate(Set<String> selected,String mode,int duration,int traffic,int speed){
  if(!ready)return 'Выдача не подтверждена сервером. Обновите список гостей.';
  if(selected.isEmpty||!services.toSet().containsAll(selected)||(selected.contains('all')&&selected.length!=1))return 'Выберите разрешённые сервисы.';
  if(!(mode=='days'&&days.contains(duration)||mode=='hours'&&hours.contains(duration)||mode=='forever'&&forever&&duration==0))return 'Недопустимый срок доступа.';
  if(traffic<0||traffic>100000||(traffic>0&&traffic<100)||(maxTraffic>0&&traffic>maxTraffic))return 'Трафик вне разрешённого предела.';
  if(speed<1||speed>speedMax)return 'Скорость вне доступного бюджета.';
  return null;
 }
}
String defaultGuestName(GuestPolicy policy,{required bool english}) {
 final used=<int>{};
 for(final row in [...policy.active,...guestRows(policy.data['guest_history'])]){
  final label=row['label'];if(label is! String)continue;
  final match=RegExp(r'^(?:Друг|Friend|Guest|Гость)\s+(\d+)$',caseSensitive:false).firstMatch(label.trim());
  final n=int.tryParse(match?.group(1)??'');if(n!=null&&n>0)used.add(n);
 }
 var n=1;while(used.contains(n)){n++;}
 return '${english?'Friend':'Друг'} $n';
}
class GuestDraft {
 final String name;final Map<String,dynamic> proposal;
 const GuestDraft(this.name,this.proposal);
}
class GuestCreateDialog extends StatefulWidget {
 final GuestPolicy policy;
 const GuestCreateDialog({super.key,required this.policy});
 @override State<GuestCreateDialog> createState()=>_GuestCreateDialogState();
}
class _GuestCreateDialogState extends State<GuestCreateDialog> {
 late Set<String> selected;late String mode;late int duration,speed;final name=TextEditingController(),traffic=TextEditingController();String? error;
 GuestPolicy get p=>widget.policy;
 @override void initState(){super.initState();selected=p.services.contains('all')?{'all'}:<String>{};mode=p.days.isNotEmpty?'days':p.hours.isNotEmpty?'hours':'forever';duration=choices.first;speed=p.speedMax;}
 List<int> get choices=>mode=='days'?p.days:mode=='hours'?p.hours:[0];
 @override void dispose(){name.dispose();traffic.dispose();super.dispose();}
 void submit(){final raw=traffic.text.trim().replaceAll(',','.');final n=raw.isEmpty?0.0:double.tryParse(raw);final mb=n!=null&&n.isFinite&&n>=0&&n<=100?(n*1000).round():-1;final e=p.validate(selected,mode,duration,mb,speed);if(e!=null){setState(()=>error=e);return;}Navigator.pop(context,GuestDraft(name.text.trim().isEmpty&&vccEnglish.value?defaultGuestName(p,english:true):name.text.trim(),{if(selected.length==1)'service':selected.single,'services':selected.toList(),'duration_mode':mode,'duration':duration,'traffic_mb':mb,'speed_mbps':speed}));}
 Widget block(String title,IconData icon,List<Widget> children)=>Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:const Color(0xff151e36),borderRadius:BorderRadius.circular(14),border:Border.all(color:const Color(0x405e78b4))),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[Row(children:[Icon(icon,color:cyan,size:19),const SizedBox(width:8),Expanded(child:VccText(title,style:const TextStyle(fontSize:15,fontWeight:FontWeight.w700)))]),const SizedBox(height:12),...children]));
 IconData serviceIcon(String key)=>switch(key){'all'=>Icons.public,'telegram'=>Icons.send_rounded,'youtube'=>Icons.play_circle_outline,'instagram'=>Icons.camera_alt_outlined,'chatgpt'=>Icons.auto_awesome,'spotify'=>Icons.headphones,_=>Icons.apps};
 Color serviceColor(String key)=>switch(key){'telegram'=>const Color(0xff38bdf8),'youtube'=>const Color(0xfffb7185),'instagram'=>const Color(0xffe879f9),'spotify'=>green,_=>cyan};
 void choose(String service,bool value){setState((){if(value){if(service=='all'){selected={'all'};}else{selected.remove('all');selected.add(service);}}else{selected.remove(service);}error=null;});}
 Widget serviceTile(String service){final checked=selected.contains(service);return InkWell(borderRadius:BorderRadius.circular(10),onTap:()=>choose(service,!checked),child:Container(padding:const EdgeInsets.symmetric(horizontal:10,vertical:10),decoration:BoxDecoration(color:checked?const Color(0xff193b4a):const Color(0xff10182d),border:Border.all(color:checked?cyan:const Color(0xff30456e)),borderRadius:BorderRadius.circular(10)),child:Row(children:[Icon(serviceIcon(service),color:serviceColor(service),size:18),const SizedBox(width:7),Expanded(child:VccText(serviceLabels[service]!,style:const TextStyle(fontSize:12))),Icon(checked?Icons.check_box:Icons.check_box_outline_blank,color:checked?cyan:muted,size:17)])));}
 Widget speedBox(String label,int value,Color color)=>Expanded(child:Container(padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:const Color(0xff10182d),borderRadius:BorderRadius.circular(10)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[VccText(label,style:const TextStyle(fontSize:11,color:muted)),const SizedBox(height:4),VccText('$value Мбит/с',style:TextStyle(color:color,fontWeight:FontWeight.w700,fontSize:17))])));
 // Use bounded layout instead of AlertDialog's intrinsic measurement: the
 // responsive service grid uses LayoutBuilder and cannot supply intrinsic sizes.
 @override Widget build(BuildContext context)=>Dialog(
  backgroundColor:const Color(0xff10182d),
  shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(20),side:const BorderSide(color:Color(0xff30456e))),
  insetPadding:const EdgeInsets.symmetric(horizontal:16,vertical:20),
  child:SizedBox(width:518,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
   const Padding(padding:EdgeInsets.fromLTRB(20,18,20,12),child:Row(children:[Icon(Icons.person_add_alt_1,color:cyan),SizedBox(width:10),Expanded(child:VccText('Поделиться VPN',style:TextStyle(fontSize:20,fontWeight:FontWeight.w700)))])),
   Flexible(child:SingleChildScrollView(padding:const EdgeInsets.symmetric(horizontal:20),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
 const VccText('Отдельный профиль для друга. Ваш личный ключ не передаётся.',style:TextStyle(color:muted,fontSize:12)),const SizedBox(height:14),
 TextField(controller:name,maxLength:40,decoration:InputDecoration(labelText:tr('Имя гостя (необязательно)'),hintText:vccEnglish.value?defaultGuestName(p,english:true):null,prefixIcon:const Icon(Icons.person_outline),border:const OutlineInputBorder())),const SizedBox(height:10),
 block('Сервисы',Icons.apps,[LayoutBuilder(builder:(context,constraints){final width=constraints.maxWidth;return Wrap(spacing:8,runSpacing:8,children:[for(final s in p.services)SizedBox(width:width<260?width:(width-8)/2,child:serviceTile(s))]);}),const SizedBox(height:8),VccText(selected.contains('all')?'Весь интернет — без фильтра.':'Разрешены только выбранные сервисы.',style:const TextStyle(color:muted,fontSize:11))]),const SizedBox(height:10),
 block('Срок и трафик',Icons.schedule,[Wrap(spacing:6,runSpacing:4,children:[if(p.days.isNotEmpty)ChoiceChip(label:const VccText('По дням'),selected:mode=='days',onSelected:(v){if(v)setState((){mode='days';duration=choices.first;error=null;});}),if(p.hours.isNotEmpty)ChoiceChip(label:const VccText('По часам'),selected:mode=='hours',onSelected:(v){if(v)setState((){mode='hours';duration=choices.first;error=null;});}),if(p.forever)ChoiceChip(label:const VccText('Бессрочно'),selected:mode=='forever',onSelected:(v){if(v)setState((){mode='forever';duration=0;error=null;});})]),
 if(mode!='forever')... [const SizedBox(height:8),DropdownButtonFormField<int>(initialValue:duration,key:ValueKey(mode),isExpanded:true,decoration:InputDecoration(labelText:tr('Длительность'),border:const OutlineInputBorder()),items:[for(final n in choices)DropdownMenuItem(value:n,child:VccText('$n ${mode=='days'?'дн.':'ч.'}'))],onChanged:(v){if(v!=null)setState(()=>duration=v);})],const SizedBox(height:12),TextField(controller:traffic,keyboardType:const TextInputType.numberWithOptions(decimal:true),inputFormatters:[FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],onChanged:(_){if(error!=null)setState(()=>error=null);},decoration:InputDecoration(labelText:tr('Трафик (ГБ)'),hintText:tr('Без дополнительного лимита'),border:const OutlineInputBorder(),helperText:tr(p.maxTraffic>0?'До ${p.maxTraffic/1000} ГБ. Пусто — лимит владельца.':'Пусто — без дополнительного лимита.'),helperMaxLines:2))]),const SizedBox(height:10),
 block('Распределение скорости',Icons.speed,[VccText(p.group>0?'Общий лимит ${p.group} Мбит/с':'Без общего лимита скорости',style:const TextStyle(color:muted,fontSize:12)),const SizedBox(height:8),Row(children:[if(p.remainingSpeed!=null)...[speedBox('Остаток бюджета',p.remainingSpeed!-speed,cyan),const SizedBox(width:8)],speedBox('Новому гостю',speed,violet)]),if(p.remainingSpeed!=null&&p.group>0)...[const SizedBox(height:10),ClipRRect(borderRadius:BorderRadius.circular(5),child:Row(children:[if(p.group-p.remainingSpeed!>0)Expanded(flex:p.group-p.remainingSpeed!,child:Container(height:7,color:muted.withAlpha(100))),if(p.remainingSpeed!-speed>0)Expanded(flex:p.remainingSpeed!-speed,child:Container(height:7,color:cyan)),Expanded(flex:speed,child:Container(height:7,color:violet))]))],if(p.speedMax>1)Row(children:[IconButton(tooltip:tr('Уменьшить скорость'),onPressed:speed>1?()=>setState(()=>speed--):null,icon:const Icon(Icons.remove_circle_outline)),Expanded(child:Slider(min:1,max:p.speedMax.toDouble(),divisions:p.speedMax-1,value:speed.toDouble(),label:tr('$speed Мбит/с'),onChanged:(v)=>setState(()=>speed=v.round()))),IconButton(tooltip:tr('Увеличить скорость'),onPressed:speed<p.speedMax?()=>setState(()=>speed++):null,icon:const Icon(Icons.add_circle_outline))]),const VccText('Шаг 1 Мбит/с. Лимит отдельно для загрузки и отдачи.',style:TextStyle(color:muted,fontSize:11))]),
 if(error!=null)Padding(padding:const EdgeInsets.only(top:10),child:VccText(error!,style:const TextStyle(color:Colors.redAccent))),
   ]))),
   const Divider(height:16),
   Padding(padding:const EdgeInsets.fromLTRB(20,0,20,20),child:Wrap(alignment:WrapAlignment.center,spacing:12,runSpacing:8,children:[
    TextButton(onPressed:()=>Navigator.pop(context),child:const VccText('Отмена')),
    FilledButton.icon(key:const ValueKey('guest-create-submit'),onPressed:selected.isEmpty?null:submit,icon:const Icon(Icons.person_add_alt_1,size:18),label:const VccText('Создать гостевой доступ')),
   ])),
  ])),
 );
}
