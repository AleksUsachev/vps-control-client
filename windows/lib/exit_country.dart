import 'dart:io';

// A single observation, associated with the connected profile/session.
// It is not a guarantee of how every destination is routed.
class ExitIdentity {
  final String ip, country;
  const ExitIdentity(this.ip,this.country);
}
ExitIdentity? parseExitTrace(String? trace){
  if(trace==null||trace.length>4096)return null;
  String? ip,loc;
  for(final line in trace.split('\n')){
    if(line.startsWith('ip=')){if(ip!=null)return null;ip=line.substring(3).trim();}
    if(line.startsWith('loc=')){if(loc!=null)return null;loc=line.substring(4).trim();}
  }
  if(ip==null||loc==null||!RegExp(r'^[A-Z]{2}$').hasMatch(loc)||const ['XX','ZZ','EU','AP'].contains(loc))return null;
  final address=InternetAddress.tryParse(ip);
  if(address==null||address.isLoopback||address.isLinkLocal||address.isMulticast||address.address=='0.0.0.0'||address.address=='::')return null;
  return ExitIdentity(address.address,loc);
}
