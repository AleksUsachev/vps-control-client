// Closed, secret-free diagnostic categories. No raw exceptions leave memory.
String validationSummary(String status,String? stage,String? section,int? index){
  final safeStatus=['valid','invalid','unsupported','unavailable'].contains(status)?status:'unknown';
  final safeStage=['prepare','persist','coreCheck'].contains(stage)?stage:'—';
  final safeSection=['inbounds','outbounds'].contains(section)?section:'—';
  final safeIndex=index!=null&&index>=0&&index<100000?index.toString():'—';
  return 'VALIDATION: $safeStatus · stage=$safeStage · section=$safeSection · index=$safeIndex';
}
String runtimeFailureCategory(String error,String snapshot){
  // Match explicit error phrases, not the mere presence of a configuration key.
  final x='$error\n$snapshot'.toLowerCase();
  if(x.contains('system proxy authorization or preferences lock failed'))return 'MACOS_SYSTEM_PROXY_AUTHORIZATION_OR_LOCK';
  if(x.contains('address already in use')||x.contains('eaddrinuse')||x.contains('port is already in use'))return 'LOCAL_PORT_IN_USE';
  if(x.contains('permission denied')||x.contains('operation not permitted')||x.contains('sandbox denial'))return 'LOCAL_PERMISSION_DENIED';
  if(x.contains('failed to load geosite')||x.contains('failed to load geoip')||x.contains('geosite.dat: no such file')||x.contains('geoip.dat: no such file')||x.contains('list not found in geosite')||x.contains('list not found in geoip'))return 'GEO_ASSET_ERROR';
  if(x.contains('failed to parse')||x.contains('invalid config')||x.contains('invalid configuration')||x.contains('failed to build config')||x.contains('config validation failed'))return 'CONFIG_REJECTED';
  if(x.contains('timed out')||x.contains('timeoutexception')||x.contains('deadline exceeded'))return 'TIMEOUT';
  if(x.contains('connection refused'))return 'CONNECTION_REFUSED';
  if(x.contains('missingpluginexception')||x.contains('not implemented'))return 'NATIVE_API_UNAVAILABLE';
  if(x.contains('failed to start')||x.contains('start_failed'))return 'NATIVE_START_FAILED';
  return 'UNCLASSIFIED_RUNTIME_ERROR';
}

// Native error identifiers are identifiers only, never raw exception messages.
String safeNativeCode(String code) {
  if(code.length>40 || !RegExp(r'^[A-Za-z][A-Za-z0-9_-]*$').hasMatch(code)) return 'unrecognized';
  if(!code.contains('_') && !code.contains('-') && !['error','failed','unsupported','unavailable','invalid','cancelled'].contains(code.toLowerCase())) return 'unrecognized';
  return code;
}
String safeErrorType(String type) => ['UnsupportedError','ArgumentError','StateError','TimeoutException','MissingPluginException','FormatException','Exception'].contains(type) ? type : 'other';

// The native API already supplies a privacy-filtered diagnostic snapshot.
// As an extra precaution discard likely URLs, tokens, paths, IPs, UUIDs,
// credential fields and JSON-shaped lines; do not report arbitrary raw errors.
String filteredSupportSnapshot(String snapshot) {
  final sensitive=RegExp(r'://|/sub/|/client/|[A-Za-z0-9_-]{32,}|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|(?:\d{1,3}\.){3}\d{1,3}|[/\\]|[{}]|(?:password|private.?key|public.?key|short.?id|credential|token|secret|uuid|authorization|cookie|configJson|server.?name)\s*[:=]',caseSensitive:false);
  final lines=<String>[];
  for(final line in snapshot.split(RegExp(r'\r?\n')).take(80)) {
    final s=line.trim();
    if(s.isEmpty || s.length>250 || sensitive.hasMatch(s)) continue;
    lines.add(s);
  }
  return lines.join('\n');
}
