import 'dart:convert';
import 'dart:io';
import 'package:flutter_vless/flutter_vless.dart';

const int maxImportBytes = 2 * 1024 * 1024;
final _link = RegExp(r'^(vless|ss|hysteria2|hy2|vmess|trojan|socks)://', caseSensitive: false);
final _token = RegExp(r'^[A-Za-z0-9_-]{43}$');

// Only messages created by this application may be shown in the UI.
// Decoder/plugin exceptions can include the original secret input.
class ImportFailure extends FormatException {
  const ImportFailure(String message) : super(message);
}

bool _vccSubPath(Uri u) {
  final p = u.pathSegments;
  return u.query.isEmpty && !u.hasFragment &&
      ((p.length == 2 && p.first == 'sub') ||
       (p.length == 3 && p.first == 'sub' && p[1] == 'guest')) &&
      _token.hasMatch(p.last);
}

// Production: HTTPS only, exact VCC portal origin. Third-party HTTPS
// subscriptions remain supported, but never receive VCC portal privileges.
bool secureUrl(Uri u) => u.scheme == 'https' && u.host.isNotEmpty && u.userInfo.isEmpty;
bool allowedSubscription(Uri u) => secureUrl(u) && !u.hasFragment;
bool portalPath(Uri u) => u.path == '/client/' || u.path == '/client';
bool _vccOrigin(Uri u) => secureUrl(u) && u.host == 'vps-control.cc' && u.port == 443;
bool portalUrl(Uri u) => _vccOrigin(u) && u.path == '/client/' && u.query.isEmpty && _token.hasMatch(u.fragment);
bool vccSubscription(Uri u) => _vccOrigin(u) && _vccSubPath(u);

// Accept the portal's exact copy-access format as well as a raw URL.
// Password is transient, never part of a URL, a persisted record or a log.
class PortalInput {
  final Uri url;
  final String? password;
  const PortalInput(this.url,{this.password});
}
final _portalPresentation = RegExp(r'[\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]');
final _portalExport = RegExp(r'^(?:Кабинет VPN|VPN cabinet)\s*:\s*(https://[^\s]+?)(?:\s*(?:Пароль|Password)\s*:\s*(\S{1,128}))?$',caseSensitive:false);
PortalInput? parsePortalInput(String input){
  if(input.length>8192)return null;
  final text=input.trim();
  final bundle=_portalExport.firstMatch(text);
  final urlText=(bundle?.group(1)??text).replaceAll(_portalPresentation,'').trim();
  if(RegExp(r'\s').hasMatch(urlText))return null;
  final u=Uri.tryParse(urlText);
  if(u==null||!_vccOrigin(u)||!portalPath(u)||u.hasQuery||!_token.hasMatch(u.fragment))return null;
  final canonical=Uri.parse('https://vps-control.cc/client/#${u.fragment}');
  return PortalInput(canonical,password:bundle?.group(2));
}


class ClientProfile {
  final String name, config;
  final String? share;
  const ClientProfile(this.name, this.config, {this.share});
}

// A portal URL is a server-provided hint, not an authenticated binding.
// Never derive a portal token from a subscription token or accept a foreign origin.
Uri? portalHint(Uri source,List<String>? values){
  if(!vccSubscription(source)||values==null||values.length!=1)return null;
  final parsed=parsePortalInput(values.single);
  return parsed?.password==null?parsed?.url:null;
}
class SubscriptionResponse {
  final String body;
  final Uri? portal;
  const SubscriptionResponse(this.body,this.portal);
}
// HTTPS only. Bounded response; never forward a bearer subscription to a redirect.
Future<SubscriptionResponse> fetchSubscription(Uri url) async {
  if (!allowedSubscription(url)) {
    throw const ImportFailure('Требуется HTTPS-подписка. Используйте прямую ссылку из vps-control.cc или другого HTTPS-сервиса.');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(url).timeout(const Duration(seconds: 15));
    req.followRedirects = false;
    req.headers.set(HttpHeaders.acceptHeader, 'application/json, text/plain, */*');
    final res = await req.close().timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      final code = res.statusCode;
      if (code >= 300 && code < 400) throw ImportFailure('HTTP $code: переадресация подписки запрещена. Используйте прямую ссылку.');
      if (code == 401 || code == 403 || code == 404 || code == 410) throw ImportFailure('HTTP $code: подписка недоступна. Проверьте ссылку и её статус в VCC.');
      if (code == 429 || code == 503) throw ImportFailure('HTTP $code: панель временно не может выдать подписку.');
      throw ImportFailure('HTTP $code: сервер не вернул подписку.');
    }
    final bytes = <int>[];
    await for (final chunk in res.timeout(const Duration(seconds: 10))) {
      if (bytes.length + chunk.length > maxImportBytes) throw const ImportFailure('Подписка слишком большая.');
      bytes.addAll(chunk);
    }
    return SubscriptionResponse(utf8.decode(bytes),portalHint(url,res.headers['profile-web-page-url']));
  } finally { client.close(force: true); }
}

Map<String,dynamic> checkedConfig(String input) {
  final raw = jsonDecode(input);
  if (raw is! Map<String,dynamic> || raw['outbounds'] is! List || (raw['outbounds'] as List).isEmpty) {
    throw const ImportFailure('Нужен клиентский Xray JSON.');
  }
  final inbounds = raw['inbounds'] ?? [];
  if (inbounds is! List) throw const ImportFailure('Некорректный inbound.');
  for (final i in inbounds) {
    if (i is! Map || !['socks','http','tun'].contains(i['protocol'])) {
      throw const ImportFailure('Серверные/служебные inbound не поддерживаются в alpha.');
    }
    if (i['protocol'] != 'tun' && !['127.0.0.1','::1','localhost'].contains(i['listen'])) {
      throw const ImportFailure('Локальный прокси должен слушать только loopback.');
    }
  }
  // Avoid accepting runtime paths and control plane settings in untrusted imports.
  if (raw.containsKey('api') || raw.containsKey('reverse') || raw.containsKey('metrics')) {
    throw const ImportFailure('Служебная конфигурация не поддерживается.');
  }
  final log = raw['log'];
  if (log != null) {
    if (log is! Map<String,dynamic>) throw const ImportFailure('Некорректная секция log.');
    // Neither imported JSON nor a plugin-generated profile may choose a file
    // path for logs. Keep all other Xray settings, including routing, intact.
    final safeLog = Map<String,dynamic>.from(log);
    for (final field in ['access', 'error']) {
      if (safeLog.containsKey(field)) {
        if (safeLog[field] != null && safeLog[field] is! String) {
          throw const ImportFailure('Некорректный параметр log.');
        }
        safeLog[field] = 'none';
      }
    }
    raw['log'] = safeLog;
  }
  return raw;
}

List<ClientProfile> parseProfiles(String input) {
  final text = input.replaceFirst(RegExp(r'^\uFEFF'), '').trim();
  if (text.isEmpty || utf8.encode(text).length > maxImportBytes) throw const ImportFailure('Пустой или слишком большой профиль.');
  // VCC public subscriptions return an array of complete Xray JSON objects.
  // Keep the entire routing/balancer/DNS configuration; do not flatten it.
  if (text.startsWith('{') || text.startsWith('[')) {
    final raw = jsonDecode(text);
    final configs = raw is List ? raw : [raw];
    if (configs.isEmpty || configs.length > 64) throw const ImportFailure('Количество профилей вне диапазона.');
    return [for (var i = 0; i < configs.length; i++) _jsonProfile(configs[i], i)];
  }
  var lines = text.split(RegExp(r'\r?\n')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  if (lines.length == 1 && !_link.hasMatch(lines.first)) {
    lines = utf8.decode(base64.decode(base64.normalize(lines.first))).split(RegExp(r'\r?\n')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  }
  lines = lines.toSet().toList();
  if (lines.isEmpty || lines.length > 64 || lines.any((e) => !_link.hasMatch(e))) throw const ImportFailure('Неподдерживаемый формат подписки.');
  return [for (var i=0;i<lines.length;i++) _shareProfile(lines[i],i)];
}
ClientProfile _jsonProfile(dynamic obj, int i) {
  final safe = checkedConfig(jsonEncode(obj));
  return ClientProfile('JSON · ${i+1}', jsonEncode(safe));
}
ClientProfile _shareProfile(String link, int i) {
  final parsed = FlutterVless.parse(link);
  final config = checkedConfig(parsed.getFullConfiguration());
  return ClientProfile('${link.split(":").first.toUpperCase()} · ${i+1}', jsonEncode(config), share:link);
}

// Explicit opt-in; only bare share links can be composed. Never flatten a VCC
// authored JSON: its own topology, routing and security policy must survive.
String roundRobin(List<ClientProfile> profiles) {
  if (profiles.length < 2 || profiles.any((p) => p.share == null)) throw const ImportFailure('Балансировка alpha: нужны 2+ отдельных ссылок.');
  final unique = profiles.map((p) => p.share!).toSet();
  if (unique.length < 2) throw const ImportFailure('Нужны разные профили.');
  final profile = XrayProfile.build((draft) {
    final nodes = unique.map((s) => draft.addNode(ProxyNode.fromLink(s))).toList();
    final group = draft.addGroup(nodes:nodes, strategy:BalanceStrategy.roundRobin(), fallback:GroupFallback.block());
    draft.setDefaultRoute(RouteTarget.group(group));
  });
  return jsonEncode(checkedConfig(profile.toCoreJson()));
}
