import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:vcc_client/profiles.dart';
import 'package:vcc_client/profile_store.dart';

ClientProfile profile(String tag)=>ClientProfile('JSON · 1',jsonEncode({'outbounds':[{'tag':tag,'protocol':'freedom'}]}));
void main(){
 test('fresh install library has no bundled profiles or selected ID',(){final s=ProfileStore();expect(s.items,isEmpty);expect(s.selected,isNull);expect(s.snapshot(),{'next':1,'selected':null,'items':[]});});
 final a=Uri.parse('https://example.com/sub/a');
 final b=Uri.parse('https://example.com/sub/b');
 test('different subscriptions append and select new profile',(){final s=ProfileStore();s.merge([profile('a')],source:a);final first=s.selected!.id;s.merge([profile('b')],source:b);expect(s.items.length,2);expect(s.items.first.id,first);expect(s.selected!.source,b);});
 test('same subscription repeated retains identity',(){final s=ProfileStore();s.merge([profile('a')],source:a);final id=s.selectedId;expect(s.merge([profile('a')],source:a),0);expect(s.items.length,1);expect(s.selectedId,id);});
 test('refresh changes only selected source and retains other profile',(){final s=ProfileStore();s.merge([profile('a')],source:a);s.merge([profile('b')],source:b);final other=s.selectedId;s.select(s.items.first.id);final prior=s.selectionKey(false);s.merge([profile('c')],source:a,selectImported:false);expect(s.items.length,2);expect(s.items.last.id,other);expect(s.selected!.source,a);expect(s.selectionKey(false),isNot(prior));});
 test('background refresh does not steal unrelated selection',(){final s=ProfileStore();s.merge([profile('a')],source:a);s.merge([profile('b')],source:b);final id=s.selectedId;s.merge([profile('c')],source:a,selectImported:false);expect(s.selectedId,id);});
 test('manual import reuses same JSON irrespective of map order',(){final s=ProfileStore();s.merge([profile('a')]);final id=s.selectedId;s.merge([const ClientProfile('JSON · 1','{"outbounds":[{"protocol":"freedom","tag":"a"}]}')]);expect(s.items.length,1);expect(s.selectedId,id);s.merge([profile('b')]);expect(s.items.length,2);});
 test('same JSON in two independent URLs can be refreshed separately',(){final s=ProfileStore();s.merge([profile('a')],source:a);s.merge([profile('a')],source:b);expect(s.items.length,2);s.merge([profile('b')],source:a);expect(s.items.last.profile.config,profile('a').config);});
 test('multi-profile subscription deduplicates and removes only stale entries of itself',(){final s=ProfileStore();s.merge([profile('a'),profile('a'),profile('b')],source:a);s.merge([profile('c')],source:b);final stable=s.items.first.id;s.merge([profile('a')],source:a);expect(s.items.length,2);expect(s.items.first.id,stable);expect(s.items.last.source,b);});
 test('captured active selection is not altered by importing another configuration',(){final s=ProfileStore();s.merge([profile('a')],source:a);final active=s.selectionKey(false);final activeConfig=s.selected!.profile.config;s.merge([profile('b')],source:b);expect(s.selectionKey(false),isNot(active));expect(activeConfig,profile('a').config);s.select(s.items.first.id);expect(s.selectionKey(false),active);});
 test('invalid empty refresh leaves existing profile intact',(){final s=ProfileStore();s.merge([profile('a')],source:a);final id=s.selectedId;expect(()=>s.merge([],source:a),throwsFormatException);expect(s.selectedId,id);expect(s.items.length,1);});
 test('remove unrelated profile leaves active selection and identity intact',(){final s=ProfileStore();s.merge([profile('a')],source:a);final first=s.selectedId!;s.merge([profile('b')],source:b);final second=s.selectedId!;s.select(first);expect(s.remove(second),isTrue);expect(s.selectedId,first);expect(s.items.length,1);expect(s.remove(second),isFalse);});
 test('removing selected profile selects neighbour; removing last clears selection',(){final s=ProfileStore();s.merge([profile('a')],source:a);final first=s.selectedId!;s.merge([profile('b')],source:b);final second=s.selectedId!;expect(s.remove(second),isTrue);expect(s.selectedId,first);expect(s.remove(first),isTrue);expect(s.selected,isNull);expect(s.selectedId,isNull);expect(s.items,isEmpty);s.merge([profile('a')],source:a);expect(s.selectedId,greaterThan(second));});
 test('deleting one entry from a multi-profile subscription leaves the others',(){final s=ProfileStore();s.merge([profile('a'),profile('b')],source:a);final first=s.items.first.id;final second=s.items.last.id;expect(s.remove(first),isTrue);expect(s.items.single.id,second);expect(s.items.single.source,a);});
 test('Encrypted library payload preserves IDs and selection across restart',(){final old=ProfileStore();old.merge([profile('a')],source:a);old.merge([profile('b')],source:b);old.select(old.items.first.id);final restored=ProfileStore()..restore(jsonDecode(jsonEncode(old.snapshot())) as Map<String,dynamic>);expect(restored.snapshot(),old.snapshot());final previous=restored.items.last.id;restored.remove(previous);restored.merge([profile('c')],source:b);expect(restored.items.last.id,greaterThan(previous));});
 test('Invalid saved library does not replace existing entries',(){final store=ProfileStore();store.merge([profile('a')],source:a);final previous=store.snapshot();expect(()=>store.restore({'next':2,'selected':1,'items':[{'id':1,'name':'Bad','config':'{}'}]}),throwsFormatException);expect(store.snapshot(),previous);});
 test('Edited config keeps ID, source, selection and other profiles across refresh and restart',(){
   final s=ProfileStore();s.merge([profile('a'),profile('b')],source:a);final id=s.selectedId!;final other=s.items.last;
   expect(s.replaceConfig(id,profile('edited').config),isTrue);expect(s.selected!.id,id);expect(s.selected!.source,a);expect(s.selected!.original!.config,profile('a').config);expect(s.items.last,other);
   final restored=ProfileStore()..restore(jsonDecode(jsonEncode(s.snapshot())) as Map<String,dynamic>);
   expect(restored.merge([profile('b'),profile('a')],source:a,selectImported:false),0);
   expect(restored.selected!.id,id);expect(restored.selected!.profile.config,profile('edited').config);expect(restored.items.length,2);
   expect(restored.replaceConfig(id,profile('a').config),isTrue);expect(restored.selected!.original,isNull);
 });
 test('Changed upstream replaces edited profile, without touching unrelated sources',(){
   final s=ProfileStore();s.merge([profile('a')],source:a);final old=s.selectedId!;s.replaceConfig(old,profile('edited').config);s.merge([profile('b')],source:b);final other=s.selected!;
   s.merge([profile('changed')],source:a,selectImported:false);
   expect(s.items.length,2);expect(s.items.first.id,isNot(old));expect(s.items.first.profile.config,profile('changed').config);expect(s.selected,other);
 });
 test('Invalid JSON and formatting-only edit never mutate the store',(){
   final s=ProfileStore();s.merge([profile('a')]);final snapshot=s.snapshot();
   expect(()=>s.replaceConfig(s.selectedId!,'{'),throwsFormatException);
   expect(s.replaceConfig(s.selectedId!,const JsonEncoder.withIndent('  ').convert(jsonDecode(profile('a').config))),isFalse);expect(s.snapshot(),snapshot);
 });
 test('Edited share is removed and original share restored when reset',(){
   final s=ProfileStore();final original=ClientProfile('VLESS',profile('a').config,share:'dummy');s.merge([original]);final id=s.selectedId!;
   s.replaceConfig(id,profile('edited').config);expect(s.selected!.profile.share,isNull);s.replaceConfig(id,original.config);expect(s.selected!.profile.share,'dummy');
 });
 test('Invalid original snapshot does not partially restore',(){
   final s=ProfileStore();s.merge([profile('a')]);final snapshot=s.snapshot();final bad=jsonDecode(jsonEncode(snapshot)) as Map<String,dynamic>;bad['items'][0]['original']={'config':'{}'};
   expect(()=>s.restore(bad),throwsFormatException);expect(s.snapshot(),snapshot);
 });
}
