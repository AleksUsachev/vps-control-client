import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// Product display heuristic: compare the single configured entry with the
// observed egress. This is not proof of server-side topology or authorization.
enum ProfileTopology { unknown, single, cascade }
String topologyLabel(ProfileTopology t)=>switch(t){ProfileTopology.single=>'Одиночное',ProfileTopology.cascade=>'Каскад',ProfileTopology.unknown=>'Тип не указан'};
ProfileTopology inferTopology(String? entry,String? exit){
  if(entry==null||exit==null)return ProfileTopology.unknown;
  final a=InternetAddress.tryParse(entry),b=InternetAddress.tryParse(exit);
  if(a==null||b==null||a.type!=b.type)return ProfileTopology.unknown;
  final x=a.rawAddress,y=b.rawAddress;
  if(x.length!=y.length)return ProfileTopology.unknown;
  for(var i=0;i<x.length;i++){if(x[i]!=y[i])return ProfileTopology.cascade;}
  return ProfileTopology.single;
}
String protocolLabel(String config){
  try{
    final o=(jsonDecode(config) as Map)['outbounds'] as List;
    final tags=<String>{};
    for(final item in o){
      if(item is! Map)continue;
      final p=item['protocol'];
      if(p=='vless'){
        final stream=item['streamSettings'];
        tags.add(stream is Map&&stream['security']=='reality'?'VLESS Reality':'VLESS');
      }else if(p=='shadowsocks'){tags.add('Shadowsocks');}
      else if(p=='hysteria'||p=='hysteria2'){tags.add('Hysteria 2');}
      else if(['vmess','trojan','socks','http'].contains(p)){tags.add(p.toString().toUpperCase());}
    }
    return tags.isEmpty?'Xray':tags.join(' / ');
  }catch(_){return 'Xray';}
}
String flagEmoji(String? code){
  if(code==null||!RegExp(r'^[A-Z]{2}$').hasMatch(code))return '🌐';
  return String.fromCharCodes(code.codeUnits.map((n)=>0x1f1e6+n-65));
}

// Minimal bounded reader for the bundled Xray GeoIPList protobuf.
// Read only country entries and CIDRs. No external API or profile credentials.
class _Reader {
 final Uint8List data;int p=0;
 _Reader(this.data);
 bool get done=>p==data.length;
 int number(){int n=0;for(var i=0;i<5;i++){if(p>=data.length)throw const FormatException('truncated');final b=data[p++];n|=(b&127)<<(7*i);if(b<128)return n;}throw const FormatException('varint');}
 Uint8List bytes(){final n=number();if(n<0||n>data.length-p)throw const FormatException('length');final result=Uint8List.sublistView(data,p,p+n);p+=n;return result;}
 void skip(int wire){switch(wire){case 0:number();break;case 1:p+=8;break;case 2:bytes();break;case 5:p+=4;break;default:throw const FormatException('wire');}if(p>data.length)throw const FormatException('truncated');}
}
bool _matches(Uint8List ip,Uint8List net,int prefix){
 if(ip.length!=net.length||prefix<0||prefix>ip.length*8)return false;
 final full=prefix~/8;
 for(var i=0;i<full;i++){if(ip[i]!=net[i])return false;}
 final rem=prefix%8;
 if(rem==0)return true;
 final mask=(0xff<<(8-rem))&0xff;
 return (ip[full]&mask)==(net[full]&mask);
}
String? lookupCountry(Uint8List data,String address){
 final ip=InternetAddress.tryParse(address)?.rawAddress;
 if(ip==null)return null;
 final list=_Reader(data);String? best;int length=-1;
 while(!list.done){
   final f=list.number();if(f!=10){list.skip(f&7);continue;}
   final entry=_Reader(list.bytes());String code='';bool reverse=false;int match=-1;
   while(!entry.done){
     final field=entry.number();
     if(field==10){code=ascii.decode(entry.bytes(),allowInvalid:true).toUpperCase();}
     else if(field==24){reverse=entry.number()!=0;}
     else if(field==18){
       final c=_Reader(entry.bytes());Uint8List? network;int prefix=0;
       while(!c.done){final k=c.number();if(k==10){network=c.bytes();}else if(k==16){prefix=c.number();}else{c.skip(k&7);}}
       if(network!=null&&prefix>0&&prefix>match&&_matches(ip,network,prefix))match=prefix;
     }else{entry.skip(field&7);}
   }
   if(reverse||!RegExp(r'^[A-Z]{2}$').hasMatch(code)||['EU','AP','ZZ','XX','A1','A2'].contains(code)||match<0)continue;
   if(match>length){best=code;length=match;}else if(match==length&&best!=code){best=null;}
 }
 return best;
}
Future<String?> lookupBundledCountry(List<String> args) async {
 try{final f=File(args[0]);if(await f.length()>64*1024*1024)return null;return lookupCountry(await f.readAsBytes(),args[1]);}catch(_){return null;}
}
