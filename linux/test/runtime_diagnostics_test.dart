import 'package:flutter_test/flutter_test.dart';
import 'package:vcc_client/runtime_diagnostics.dart';
void main(){
 test('Linux failure survives cleanup as a closed code',(){
   expect(linuxNativeFailureCode('XRAY_CONFIG_REJECTED'),'XRAY_CONFIG_REJECTED');
   expect(linuxNativeFailureCode('FOREIGN_POLICY_ROUTING'),'FOREIGN_POLICY_ROUTING');
   expect(linuxNativeFailureCode('vless://secret'),'LINUX_START_FAILED');
   expect(linuxNativeFailureCode('ARBITRARY_SECRET'),'LINUX_START_FAILED');
   expect(linuxNativeFailureCode(null),'LINUX_START_FAILED');
 });
 test('validation is closed and safe',(){expect(validationSummary('invalid','coreCheck','outbounds',2),'VALIDATION: invalid · stage=coreCheck · section=outbounds · index=2');});
 test('unknown strings cannot escape',(){expect(validationSummary('secret','token','host',-1),'VALIDATION: unknown · stage=— · section=— · index=—');});
 test('occupied port',(){expect(runtimeFailureCategory('bind: address already in use','secret'),'LOCAL_PORT_IN_USE');});
 test('missing geo asset',(){expect(runtimeFailureCategory('failed to load geosite: secret',''),'GEO_ASSET_ERROR');});
 test('normal geo reference is not an error',(){expect(runtimeFailureCategory('unknown','geoip:ru'),'UNCLASSIFIED_RUNTIME_ERROR');});
 test('secret error redacted',(){expect(runtimeFailureCategory('vless://secret@example.com:443','/sub/secret'),'UNCLASSIFIED_RUNTIME_ERROR');});
 test('permission error',(){expect(runtimeFailureCategory('Operation not permitted',''),'LOCAL_PERMISSION_DENIED');});
 test('native identifiers only',(){expect(safeNativeCode('VPN_START_CANCELLED'),'VPN_START_CANCELLED');expect(safeNativeCode('vless://secret'),'unrecognized');expect(safeNativeCode(List.filled(43,'a').join()),'unrecognized');});
 test('support snapshot strips sensitive lines',(){expect(filteredSupportSnapshot('runtime state: stopped\n/sub/secret\npassword=abc\n127.0.0.1\nworker failed'),'runtime state: stopped\nworker failed');});
 test('arbitrary error type not emitted',(){expect(safeErrorType('secret'),'other');});
}
