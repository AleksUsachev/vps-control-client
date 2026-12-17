import 'dart:convert';
import 'profiles.dart';

// Config equality is independent of JSON object key order, not array order.
// Keys and subscription URLs are stored only in memory or the secure desktop storage, never logged.
Object? _canonical(Object? v) {
  if (v is Map) {
    final keys=v.keys.cast<String>().toList()..sort();
    return {for(final k in keys) k:_canonical(v[k])};
  }
  if (v is List) return v.map(_canonical).toList();
  return v;
}
String configIdentity(ClientProfile p)=>jsonEncode(_canonical(jsonDecode(p.config)));
class SavedProfile {
  final int id;
  final ClientProfile profile;
  final Uri? source;
  final String identity;
  final ClientProfile? original;
  SavedProfile(this.id,this.profile,this.source,{this.original}):identity=configIdentity(profile);
  String get sourceIdentity=>original==null?identity:configIdentity(original!);

  String get label=>'Профиль $id · ${profile.name.split(' · ').first}';
}
class ProfileStore {
  List<SavedProfile> _items=[];
  int _next=1;
  int? selectedId;
  List<SavedProfile> get items=>List.unmodifiable(_items);
  SavedProfile? get selected {
    for(final e in _items) {if(e.id==selectedId)return e;}
    return null;
  }
  // An existing subscription is one independent refresh scope. Different
  // subscription URLs remain independent, even when today's configs coincide.
  // Manual imports reuse an identical existing config rather than duplicating it.
  int merge(List<ClientProfile> incoming,{Uri? source,bool selectImported=true}) {
    if(incoming.isEmpty)throw const ImportFailure('Пустой список профилей.');
    final distinct=<String,ClientProfile>{};
    for(final p in incoming){distinct.putIfAbsent(configIdentity(p),()=>p);}
    final oldSelected=selectedId;
    final batch=<SavedProfile>[];
    var created=0;
    for(final item in distinct.entries){
      SavedProfile? existing;
      for(final e in _items){
        if((source==null?e.identity==item.key:e.source==source&&e.sourceIdentity==item.key)){existing=e;break;}
      }
      if(existing!=null){batch.add(existing);}else{batch.add(SavedProfile(_next++,item.value,source));created++;}
    }
    if(source==null){
      final ids=_items.map((e)=>e.id).toSet();
      _items=[..._items,...batch.where((e)=>!ids.contains(e.id))];
    }else{
      final pos=_items.indexWhere((e)=>e.source==source);
      if(pos<0){_items=[..._items,...batch];}else{
        final before=_items.take(pos).toList();
        final after=_items.skip(pos).where((e)=>e.source!=source);
        _items=[...before,...batch,...after];
      }
    }
    if(selectImported){selectedId=batch.any((e)=>e.id==oldSelected)?oldSelected:batch.first.id;}
    else if(selected==null){selectedId=batch.first.id;}
    return created;
  }
  // Keep the ID and subscription binding. A refresh matches the original
  // server config, not the locally edited one. A changed server config wins.
  bool replaceConfig(int id,String input){
    final index=_items.indexWhere((e)=>e.id==id);
    if(index<0)return false;
    if(utf8.encode(input).length>maxImportBytes)throw const ImportFailure('Пустой или слишком большой профиль.');
    final old=_items[index];
    final safe=ClientProfile(old.profile.name,jsonEncode(checkedConfig(input)));
    final key=configIdentity(safe);
    if(key==old.identity)return false;
    final original=old.original??old.profile;
    final replacement=key==configIdentity(original)?SavedProfile(id,original,old.source):SavedProfile(id,safe,old.source,original:original);
    _items=[..._items.take(index),replacement,..._items.skip(index+1)];
    return true;
  }
  // Local removal only. IDs are never reused; removing a selected item
  // selects its nearest remaining neighbour (or clears the selection).
  bool remove(int id) {
    final index=_items.indexWhere((e)=>e.id==id);
    if(index<0)return false;
    _items=[..._items.take(index),..._items.skip(index+1)];
    if(selectedId==id){selectedId=_items.isEmpty?null:_items[index<_items.length?index:_items.length-1].id;}
    return true;
  }
  // Only for the encrypted local profile library. Validate all records before
  // replacing the current library; never partially restore malformed data.
  Map<String,dynamic> snapshot()=>{'next':_next,'selected':selectedId,'items':[for(final e in _items){'id':e.id,'name':e.profile.name,'config':e.profile.config,'share':e.profile.share,'source':e.source?.toString(),if(e.original!=null)'original':{'config':e.original!.config,'share':e.original!.share}}]};
  void restore(Map<String,dynamic> data){
    final rows=data['items'],next=data['next'],selected=data['selected'];
    if(rows is! List||rows.length>512||next is! int||next<1)throw const FormatException('Invalid profile library');
    final restored=<SavedProfile>[],ids=<int>{};
    for(final row in rows){
      if(row is! Map)throw const FormatException('Invalid profile');
      final id=row['id'],name=row['name'],config=row['config'],share=row['share'],source=row['source'];
      if(id is! int||id<1||id>=next||!ids.add(id)||name is! String||config is! String||utf8.encode(config).length>maxImportBytes||(share!=null&&share is! String)||(source!=null&&source is! String))throw const FormatException('Invalid profile');
      final u=source is String?Uri.tryParse(source):null;
      if(source!=null&&(u==null||!allowedSubscription(u)))throw const FormatException('Invalid profile source');
      final validated=jsonEncode(checkedConfig(config));
      // A share link is only retained if parsing it produces the exact config.
      String? verifiedShare;
      if(share is String){try{final parsed=parseProfiles(share);if(parsed.length==1&&configIdentity(parsed.single)==configIdentity(ClientProfile(name,validated)))verifiedShare=share;}catch(_){/* retain the validated JSON even if a share parser changed */}}
      ClientProfile? original;
      final base=row['original'];
      if(base!=null){
        if(base is! Map||base['config'] is! String||utf8.encode(base['config'] as String).length>maxImportBytes||(base['share']!=null&&base['share'] is! String))throw const FormatException('Invalid original profile');
        final originalConfig=jsonEncode(checkedConfig(base['config'] as String));
        String? originalShare;
        if(base['share'] is String){try{final parsed=parseProfiles(base['share'] as String);if(parsed.length==1&&configIdentity(parsed.single)==configIdentity(ClientProfile(name,originalConfig)))originalShare=base['share'] as String;}catch(_){}}
        original=ClientProfile(name,originalConfig,share:originalShare);
      }
      restored.add(SavedProfile(id,ClientProfile(name,validated,share:verifiedShare),u,original:original));
    }
    if(selected!=null&&(selected is! int||!ids.contains(selected)))throw const FormatException('Invalid selection');
    if(selected==null&&restored.isNotEmpty)throw const FormatException('Missing selection');
    _items=restored;_next=next;selectedId=selected as int?;
  }
  void select(int id){if(_items.any((e)=>e.id==id))selectedId=id;}
  List<ClientProfile> get profiles=>_items.map((e)=>e.profile).toList(growable:false);
  String selectionKey(bool balance)=>balance?'rr:${_items.map((e)=>e.id).join(',')}':'single:${selectedId??0}';
}
