import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

String? readQrImage(Uint8List bytes){
  // Runs outside the UI isolate; restrict file size and decoded image size.
  if(bytes.length>8*1024*1024)return null;
  try{
    final decoded=img.decodeImage(bytes);
    if(decoded==null||decoded.width>4096||decoded.height>4096||decoded.width*decoded.height>12000000)return null;
    final pixels=decoded.convert(numChannels:4).getBytes(order:img.ChannelOrder.rgba);
    final source=RGBLuminanceSource(decoded.width,decoded.height,pixels.buffer.asInt32List(pixels.offsetInBytes,pixels.lengthInBytes~/4));
    final value=QRCodeReader().decode(BinaryBitmap(HybridBinarizer(source))).text;
    return value.length<=2*1024*1024?value:null;
  }catch(_){return null;}
}
