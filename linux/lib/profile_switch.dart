/// Serializes a connected-profile change without allowing two native sessions.
/// The native stop must prove ownership cleanup before selection/start.
class ProfileSwitch {
  bool _running=false;

  Future<bool> run({
    required Future<bool> Function() stop,
    required bool Function() mayContinue,
    required Future<void> Function() start,
  })async{
    if(_running)return false;
    _running=true;
    try{
      if(!await stop())throw StateError('switch cleanup unconfirmed');
      if(!mayContinue())return false;
      await start();
      return true;
    }finally{_running=false;}
  }
}
