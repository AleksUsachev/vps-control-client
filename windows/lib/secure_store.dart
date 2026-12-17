import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Windows secure storage / Linux Secret Service, not plaintext preferences or an unencrypted file.
abstract class SecureStore {
 Future<String?> read(String key);
 Future<void> write(String key,String value);
 Future<void> remove(String key);
}
class DesktopSecureStore implements SecureStore {
 const DesktopSecureStore();
 static const _storage=FlutterSecureStorage();
 @override Future<String?> read(String key)=>_storage.read(key:key);
 @override Future<void> write(String key,String value)=>_storage.write(key:key,value:value);
 @override Future<void> remove(String key)=>_storage.delete(key:key);
}
String portalSessionKey(Uri subscription)=>'portal-'+sha256.convert(utf8.encode(subscription.toString())).toString();
const profileLibraryKey='profiles-v1';
