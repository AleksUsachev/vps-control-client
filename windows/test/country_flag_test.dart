import 'package:country_flags/country_flags.dart' as flags;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vcc_client/vcc_ui.dart';

void main(){
  testWidgets('confirmed exit flags use bundled images rather than Windows emoji glyphs',(tester)async{
    const countries=['FR','SE','DE','NL','US','GB','JP','RU'];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Column(
      children:[for(final code in countries)VccCountryFlag(country:code)]))));
    await tester.pumpAndSettle();
    final widgets=tester.widgetList<flags.CountryFlag>(find.byType(flags.CountryFlag)).toList();
    expect(widgets.length,countries.length);
    for(var i=0;i<widgets.length;i++){
      expect(widgets[i].flagCode?.toUpperCase(),countries[i]);
      expect(widgets[i].theme,isA<flags.ImageTheme>());
    }
    expect(tester.takeException(),isNull);
  });
  testWidgets('missing and non-country results display the neutral graphic',(tester)async{
    await tester.pumpWidget(const MaterialApp(home:Scaffold(body:Column(children:[
      VccCountryFlag(country:null),VccCountryFlag(country:'XX'),VccCountryFlag(country:'ZZ'),
      VccCountryFlag(country:'EU'),VccCountryFlag(country:'?'),VccCountryFlag(country:'QQ'),
    ]))));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.public),findsNWidgets(6));
    expect(find.byType(flags.CountryFlag),findsNothing);
    expect(tester.takeException(),isNull);
  });
}
