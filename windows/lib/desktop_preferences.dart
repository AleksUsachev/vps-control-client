import 'dart:io';
import 'secure_store.dart';

/// Presentation preference only. Never changes the portal session or profiles.
class CabinetPreference {
  const CabinetPreference(this.store);
  final SecureStore store;
  static const key='hide-client-cabinet-v1';
  Future<bool> read() async => (await store.read(key))=='true';
  Future<void> write(bool hidden) => store.write(key,hidden?'true':'false');
}

enum AutostartState { enabled, disabled, unavailable, differentAccount }
typedef StartupCommand=Future<int> Function(String argument);

class WindowsAutostart {
  WindowsAutostart({StartupCommand? command}):_command=command??_installedLauncher;
  final StartupCommand _command;
  static Future<int> _installedLauncher(String argument) async {
    if(!Platform.isWindows)return 2;
    final path=File(Platform.resolvedExecutable).parent.path;
    final process=await Process.start('$path\\VPS-Control-Client.exe',[argument],
      workingDirectory:path,runInShell:false);
    // The launcher is a GUI executable and does not emit any output.
    final out=process.stdout.drain<void>();
    final err=process.stderr.drain<void>();
    try {
      return await process.exitCode.timeout(const Duration(seconds:15));
    } catch (_) {
      process.kill();
      return 2;
    } finally { await Future.wait([out,err]); }
  }
  static AutostartState _decode(int code) => switch(code) {
    0=>AutostartState.enabled,
    1=>AutostartState.disabled,
    3=>AutostartState.differentAccount,
    _=>AutostartState.unavailable,
  };
  Future<AutostartState> read() async {
    try{return _decode(await _command('--autostart-status'));}
    catch(_){return AutostartState.unavailable;}
  }
  Future<AutostartState> write(bool enabled) async {
    try{await _command(enabled?'--autostart-enable':'--autostart-disable');}
    catch(_){/* Read back the system's actual state, including failure. */}
    return read();
  }
}
