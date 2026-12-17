import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vcc_client/vcc_ui.dart';
import 'package:vcc_client/localization.dart';

void main(){
 testWidgets('wordmark is one uninterrupted brand name',(tester)async{
   await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:const Scaffold(body:SizedBox(width:250,child:VccWordmark()))));
   expect(find.text('VPS Control Client',findRichText:true),findsOneWidget);
   expect(find.text('Cloud Client'),findsNothing);
   expect(tester.takeException(),isNull);
 });
 testWidgets('import actions evenly fill two rows on narrow screens',(tester)async{
   vccEnglish.value=false;addTearDown(()=>vccEnglish.value=false);
   await tester.binding.setSurfaceSize(const Size(320,620));
   addTearDown(()=>tester.binding.setSurfaceSize(null));
   final calls=<String>[];
   await tester.pumpWidget(MaterialApp(theme:vccTheme(),home:Scaffold(body:Padding(padding:const EdgeInsets.all(32),child:VccImportGrid(
     onPaste:()=>calls.add('paste'),onInput:()=>calls.add('input'),onFile:()=>calls.add('file'),onScan:()=>calls.add('scan'),
   )))));
   final buttons=[for(final id in ['paste','input','file','scan'])find.byKey(ValueKey('import-'+id))];
   final rects=buttons.map(tester.getRect).toList();
   expect(rects.map((r)=>r.size).toSet().length,1);
   expect(rects[0].left,32);expect(rects[1].right,288);
   expect(rects[0].top,rects[1].top);expect(rects[2].top,rects[3].top);
   expect(rects[2].top-rects[0].bottom,8);
   for(final button in buttons){await tester.tap(button);await tester.pump();}
   expect(calls,['paste','input','file','scan']);
   expect(tester.takeException(),isNull);
 });
}
