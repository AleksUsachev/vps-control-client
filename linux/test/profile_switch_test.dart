import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:vcc_client/profile_switch.dart';

void main(){
  test('active A stops before B starts; repeated clicks are ignored',()async{
    final switcher=ProfileSwitch(), stopped=Completer<bool>(), started=Completer<void>();
    final events=<String>[];
    final operation=switcher.run(stop:(){events.add('stop A');return stopped.future;},
      mayContinue:()=>true,start:(){events.add('start B');return started.future;});
    expect(events,['stop A']);
    expect(await switcher.run(stop:()async{events.add('unexpected stop');return true;},
      mayContinue:()=>true,start:()async{events.add('start C');}),isFalse);
    stopped.complete(true);
    await Future<void>.delayed(Duration.zero);
    expect(events,['stop A','start B']);
    expect(await switcher.run(stop:()async=>true,mayContinue:()=>true,start:()async{fail('overlap');}),isFalse);
    started.complete();
    expect(await operation,isTrue);
    expect(await switcher.run(stop:()async{events.add('stop B');return true;},
      mayContinue:()=>true,start:()async{events.add('start A');}),isTrue);
    expect(events,['stop A','start B','stop B','start A']);
  });
  test('unconfirmed stop never starts new profile',()async{
    final switcher=ProfileSwitch();
    await expectLater(switcher.run(stop:()async=>false,mayContinue:()=>true,start:()async{fail('unsafe start');}),throwsStateError);
    expect(await switcher.run(stop:()async=>true,mayContinue:()=>true,start:()async{}),isTrue);
  });
  test('stop exception never starts new profile',()async{
    final switcher=ProfileSwitch();
    await expectLater(switcher.run(stop:()async{throw TimeoutException('stop');},mayContinue:()=>true,start:()async{fail('unsafe start');}),throwsA(isA<TimeoutException>()));
  });
  test('quit after stop cancels replacement',()async{
    final switcher=ProfileSwitch();
    expect(await switcher.run(stop:()async=>true,mayContinue:()=>false,start:()async{fail('restart during quit');}),isFalse);
  });
  test('failed replacement releases switch lock',()async{
    final switcher=ProfileSwitch();
    await expectLater(switcher.run(stop:()async=>true,mayContinue:()=>true,start:()async{throw StateError('start failed');}),throwsStateError);
    expect(await switcher.run(stop:()async=>true,mayContinue:()=>true,start:()async{}),isTrue);
  });
}
