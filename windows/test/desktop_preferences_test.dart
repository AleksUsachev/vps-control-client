import 'package:flutter_test/flutter_test.dart';
import 'package:vcc_client/desktop_preferences.dart';
import 'package:vcc_client/secure_store.dart';

class MemoryStore implements SecureStore {
  final values=<String,String>{};
  bool fail=false;
  @override Future<String?> read(String key) async=>values[key];
  @override Future<void> write(String key,String value)async{
    if(fail)throw StateError('storage unavailable');
    values[key]=value;
  }
  @override Future<void> remove(String key)async{values.remove(key);}
}
void main(){
  test('cabinet display persists independently of profiles and sessions',()async{
    final store=MemoryStore();
    store.values[profileLibraryKey]='profile-data';
    store.values['portal-test']='session-data';
    final preference=CabinetPreference(store);
    expect(await preference.read(),false);
    await preference.write(true);
    expect(await CabinetPreference(store).read(),true);
    expect(store.values[profileLibraryKey],'profile-data');
    expect(store.values['portal-test'],'session-data');
    await preference.write(false);
    expect(await CabinetPreference(store).read(),false);
    store.fail=true;
    await expectLater(preference.write(true),throwsStateError);
    expect(await preference.read(),false);
  });
  test('startup reads the actual OS state and uses only explicit commands',()async{
    int state=1;
    final calls=<String>[];
    final startup=WindowsAutostart(command:(arg)async{
      calls.add(arg);
      if(arg=='--autostart-enable')state=0;
      if(arg=='--autostart-disable')state=1;
      return state;
    });
    expect(await startup.read(),AutostartState.disabled);
    expect(await startup.write(true),AutostartState.enabled);
    expect(await startup.write(false),AutostartState.disabled);
    expect(calls,['--autostart-status','--autostart-enable','--autostart-status','--autostart-disable','--autostart-status']);
  });
  test('startup failure does not show a falsely enabled switch',()async{
    final failed=WindowsAutostart(command:(arg)async=>arg=='--autostart-status'?1:2);
    expect(await failed.write(true),AutostartState.disabled);
    expect(await WindowsAutostart(command:(_)async=>3).read(),AutostartState.differentAccount);
    expect(await WindowsAutostart(command:(_)async=>throw StateError('unavailable')).read(),AutostartState.unavailable);
  });
}
