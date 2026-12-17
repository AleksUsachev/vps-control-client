import 'package:flutter_test/flutter_test.dart';
import 'package:vcc_client/exit_country.dart';

void main(){
 test('IPv4 exit observation and country',(){
   final result=parseExitTrace('fl=abc\nip=198.51.100.1\nloc=FR\n');
   expect(result?.ip,'198.51.100.1');expect(result?.country,'FR');
 });
 test('IPv6 accepted',(){expect(parseExitTrace('ip=2001:db8::1\nloc=SE\n')?.country,'SE');});
 test('unknown, oversized, malformed and ambiguous traces rejected',(){
   for(final t in <String?>[null,'','ip=invalid\nloc=FR','ip=127.0.0.1\nloc=FR','ip=198.51.100.1\nloc=XX','ip=198.51.100.1\nloc=FR\nloc=SE','ip=198.51.100.1\nip=198.51.100.2\nloc=FR','x'*4097]){
     expect(parseExitTrace(t),isNull);
   }
 });
}
