import 'localization.dart';
import 'package:flutter/material.dart';
import 'package:country_flags/country_flags.dart' as flags;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';

const cyan=Color(0xff56e5ff),violet=Color(0xffa78bfa),muted=Color(0xffa5b1ca),green=Color(0xff54e2b1);
ThemeData vccTheme()=>ThemeData(useMaterial3:true,brightness:Brightness.dark,colorScheme:ColorScheme.fromSeed(seedColor:cyan,brightness:Brightness.dark).copyWith(primary:cyan,secondary:violet,surface:const Color(0xff121a33)),scaffoldBackgroundColor:const Color(0xff090e22),fontFamily:null,visualDensity:VisualDensity.compact);
/// Image-based, bundled country flags. Windows does not render regional
/// indicator emoji consistently. This widget requests no external resources.
class VccCountryFlag extends StatelessWidget {
 final String? country;
 final double height;
 const VccCountryFlag({super.key,required this.country,this.height=19});
 @override Widget build(BuildContext context){
   final code=country?.trim().toUpperCase();
   final fallback=Icon(Icons.public,color:cyan,size:height);
   if(code==null||!RegExp(r'^[A-Z]{2}$').hasMatch(code)||const ['XX','ZZ','EU','AP'].contains(code))return fallback;
   final image=flags.CountryFlag.fromCountryCode(code,
       theme:flags.ImageTheme(width:height*1.5,height:height,shape:const flags.RoundedRectangle(2)));
   if(image.flagCode==null)return fallback;
   return Semantics(label:code,child:image);
 }
}
class VccBackground extends StatelessWidget {
 final Widget child;const VccBackground({super.key,required this.child});
 @override Widget build(BuildContext context)=>Stack(fit:StackFit.expand,children:[
   Positioned.fill(child:RepaintBoundary(child:DecoratedBox(decoration:const BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xff101733),Color(0xff090e22),Color(0xff160f2e)])),child:CustomPaint(painter:_Halo(),isComplex:true,willChange:false)))),
   child,
 ]);
}
class _Halo extends CustomPainter {
 @override void paint(Canvas canvas,Size size){
   final rect=Rect.fromCenter(center:Offset(size.width*.72,-size.height*.08),width:size.width*1.35,height:size.height*.72);
   final brush=Paint()..style=PaintingStyle.stroke..strokeWidth=4..shader=const LinearGradient(colors:[Color(0x001d4ed8),Color(0x884b87ff),Color(0x667c3aed),Color(0x007c3aed)]).createShader(rect)..maskFilter=const MaskFilter.blur(BlurStyle.normal,7);
   canvas.drawOval(rect,brush);
 }
 @override bool shouldRepaint(covariant CustomPainter oldDelegate)=>false;
}
class VccPanel extends StatelessWidget {
 final Widget child;const VccPanel({super.key,required this.child});
 @override Widget build(BuildContext context)=>Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(gradient:const LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xef18243e),Color(0xf012192f)]),borderRadius:BorderRadius.circular(20),border:Border.all(color:const Color(0x405e78b4)),boxShadow:const [BoxShadow(color:Color(0x40000000),blurRadius:20,offset:Offset(0,7))]),child:child);
}
class VccMark extends StatelessWidget {
 const VccMark({super.key});
 @override Widget build(BuildContext context)=>const SizedBox(width:37,height:37,child:CustomPaint(painter:_CloudMarkPainter()));
}
class _CloudMarkPainter extends CustomPainter {
 const _CloudMarkPainter();
 @override void paint(Canvas canvas,Size size){
  canvas.save();canvas.scale(size.width/24,size.height/24);
  final cloud=Path()..moveTo(6.2,18.3)
    ..cubicTo(3.3,18.3,1.85,16.7,1.85,14.4)
    ..cubicTo(1.85,12.0,3.8,10.15,6.35,10.0)
    ..cubicTo(7.05,6.6,9.2,4.35,12.0,4.35)
    ..cubicTo(14.8,4.35,17.0,6.6,17.65,10.0)
    ..cubicTo(20.2,10.15,22.15,12.0,22.15,14.4)
    ..cubicTo(22.15,16.7,20.7,18.3,17.8,18.3)..close();
  final stroke=Paint()..color=brandCloud..style=PaintingStyle.stroke..strokeWidth=1.45..strokeCap=StrokeCap.round..strokeJoin=StrokeJoin.round;
  canvas.drawPath(cloud,stroke);
  final inner=Paint()..color=brandCloud..strokeWidth=.92..strokeCap=StrokeCap.round;
  canvas.drawLine(const Offset(9.95,13.55),const Offset(14.05,13.55),inner);
  final node=Paint()..color=brandCloud..style=PaintingStyle.stroke..strokeWidth=.68;
  canvas.drawCircle(const Offset(8.75,13.55),1.27,node);canvas.drawCircle(const Offset(15.25,13.55),1.27,node);
  canvas.restore();
 }
 @override bool shouldRepaint(covariant _CloudMarkPainter oldDelegate)=>false;
}
class VccStatus extends StatelessWidget {
 final bool active,working,degraded;final String workingLabel;const VccStatus({super.key,required this.active,required this.working,this.degraded=false,this.workingLabel='ПОДКЛЮЧЕНИЕ'});
 @override Widget build(BuildContext context){final c=working?violet:degraded?const Color(0xfffbbf24):active?green:muted;return Row(mainAxisSize:MainAxisSize.min,children:[Container(width:8,height:8,decoration:BoxDecoration(color:c,shape:BoxShape.circle,boxShadow:[if(active)BoxShadow(color:c.withAlpha(110),blurRadius:10)])),const SizedBox(width:7),VccText(working?workingLabel:degraded?'НЕТ ПОДТВЕРЖДЕНИЯ':active?'ONLINE':'OFFLINE',style:TextStyle(color:c,fontSize:10,fontWeight:FontWeight.w700,letterSpacing:1.2))]);}
}
class VccPower extends StatelessWidget {
 final bool active,working,recovery;final VoidCallback? onPressed;const VccPower({super.key,required this.active,required this.working,required this.onPressed,this.recovery=false});
 @override Widget build(BuildContext context)=>RepaintBoundary(child:Semantics(button:true,label:tr(recovery?'Восстановить сеть':working?'Отменить':active?'Отключить VPN':'Подключить VPN'),child:Material(color:Colors.transparent,shape:const CircleBorder(),child:InkWell(customBorder:const CircleBorder(),onTap:onPressed,child:AnimatedContainer(duration:const Duration(milliseconds:200),width:144,height:144,decoration:BoxDecoration(shape:BoxShape.circle,gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:active?[const Color(0xff127c90),const Color(0xff194b79)]:[const Color(0xff253652),const Color(0xff211d46)]),border:Border.all(color:active?const Color(0xff7df9ff):const Color(0xff4a5d89),width:active?2.8:2),boxShadow:[BoxShadow(color:active?const Color(0x9956e5ff):const Color(0x334f46e5),blurRadius:active?34:25,spreadRadius:active?3:0)]),child:Center(child:working?const SizedBox(width:30,height:30,child:CircularProgressIndicator(strokeWidth:2.5)):Icon(recovery?Icons.shield_outlined:Icons.power_settings_new_rounded,color:recovery?const Color(0xfffbbf24):active?const Color(0xffa4fbff):muted,size:58)))))));
}
class VccMetric extends StatelessWidget {
 final IconData icon;final String label,value,detail;final Color color;final List<double> samples;
 const VccMetric({super.key,required this.icon,required this.label,required this.value,required this.detail,required this.color,required this.samples});
 @override Widget build(BuildContext context)=>RepaintBoundary(child:Container(padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:const Color(0x8010182d),borderRadius:BorderRadius.circular(13),border:Border.all(color:const Color(0x334c6291))),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Icon(icon,size:17,color:color),const SizedBox(width:5),Flexible(child:VccText(label,style:const TextStyle(color:muted,fontSize:11),overflow:TextOverflow.ellipsis))]),const SizedBox(height:6),FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerLeft,child:VccText(value,style:TextStyle(color:color,fontSize:18,fontWeight:FontWeight.w700))),const SizedBox(height:6),SizedBox(height:38,width:double.infinity,child:CustomPaint(painter:_Sparkline(List.of(samples),color))),const SizedBox(height:4),VccText(detail,style:const TextStyle(color:muted,fontSize:11))])));
}
class _Sparkline extends CustomPainter {
 final List<double> samples;final Color color;_Sparkline(this.samples,this.color);
 @override void paint(Canvas canvas,Size size){
   final grid=Paint()..color=const Color(0x284c6291)..strokeWidth=1;
   for(final f in [0.25,0.5,0.75,1.0]){canvas.drawLine(Offset(0,size.height*f),Offset(size.width,size.height*f),grid);}
   if(samples.isEmpty)return;
   final peak=samples.fold<double>(1,(a,b)=>a>b?a:b);
   final path=Path();Offset? last;
   for(var i=0;i<samples.length;i++){
     final x=size.width*(i+30-samples.length)/29;
     final y=size.height-3-(size.height-6)*samples[i]/peak;
     final pt=Offset(x,y);if(i==0){path.moveTo(x,y);}else{path.lineTo(x,y);}last=pt;
   }
   if(last==null)return;
   if(samples.length>1){final fill=Path.from(path)..lineTo(last.dx,size.height)..lineTo(size.width*(30-samples.length)/29,size.height)..close();canvas.drawPath(fill,Paint()..shader=LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[color.withAlpha(55),color.withAlpha(0)]).createShader(Offset.zero&size));}
   canvas.drawPath(path,Paint()..color=color..style=PaintingStyle.stroke..strokeWidth=1.6..strokeJoin=StrokeJoin.round);
   canvas.drawCircle(last,2.4,Paint()..color=color);
 }
 @override bool shouldRepaint(covariant _Sparkline oldDelegate)=>color!=oldDelegate.color||!listEquals(samples,oldDelegate.samples);
}
/// Keep network addresses in their own full-width rows, never ellipsize them.
const brandCloud=Color(0xff22d3ee);
class VccWordmark extends StatelessWidget {
 const VccWordmark({super.key});
 @override Widget build(BuildContext context)=>const FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerLeft,child:Text.rich(TextSpan(text:'VPS Control ',children:[TextSpan(text:'Client',style:TextStyle(color:brandCloud))]),maxLines:1,softWrap:false,style:TextStyle(fontSize:22,fontWeight:FontWeight.w800,color:Colors.white,letterSpacing:-.5)));

}
// Four equal-width targets; ordinary rows avoid nested scrolling and intrinsic layout.
class VccImportGrid extends StatelessWidget {
 final VoidCallback? onPaste,onInput,onFile,onScan;
 const VccImportGrid({super.key,this.onPaste,this.onInput,this.onFile,this.onScan});
 Widget button(String id,IconData icon,String label,VoidCallback? action)=>Expanded(child:SizedBox(height:48,child:OutlinedButton(
   key:ValueKey('import-'+id),onPressed:action,
   style:OutlinedButton.styleFrom(padding:const EdgeInsets.symmetric(horizontal:8),tapTargetSize:MaterialTapTargetSize.shrinkWrap),
   child:FittedBox(fit:BoxFit.scaleDown,child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(icon,size:17),const SizedBox(width:8),VccText(label)])))));
 @override Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
   Row(children:[button('paste',Icons.content_paste,'Буфер',onPaste),const SizedBox(width:8),button('input',Icons.edit,'Ввести',onInput)]),
   const SizedBox(height:8),
   Row(children:[button('file',Icons.description,'JSON',onFile),const SizedBox(width:8),button('scan',Icons.qr_code_scanner,'QR',onScan)]),
 ]);
}

