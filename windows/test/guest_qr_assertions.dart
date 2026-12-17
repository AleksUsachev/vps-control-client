import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:vcc_client/cloud_control.dart';

// Check the exact input to the local QR widget and the actual painter.
// This does not depend on private qr_flutter fields or disclose real keys.
void expectGuestQr(WidgetTester tester,String expected){
 final wrapper=find.byType(GuestQrView);
 expect(wrapper,findsOneWidget);
 expect(tester.widget<GuestQrView>(wrapper).payload,expected);
 final qr=find.descendant(of:wrapper,matching:find.byType(QrImageView));
 expect(qr,findsOneWidget);
 final painter=find.descendant(of:qr,matching:find.byWidgetPredicate(
   (widget)=>widget is CustomPaint && widget.painter is QrPainter));
 expect(painter,findsOneWidget,reason:'QR must render, not just show an error or placeholder');
 expect(tester.takeException(),isNull);
}
