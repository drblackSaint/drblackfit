import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/storage_write_gate.dart';

void main() {
  late StorageWriteGate gate;

  setUp(() {
    gate = StorageWriteGate.shared.createForTesting();
  });

  test('FIFO: два вызова по порядку, третий ждёт второй; isBusy', () async {
    final log = <String>[];
    final releaseFirst = Completer<void>();
    final first = gate.run((lease) async {
      log.add('start1');
      await releaseFirst.future;
      log.add('end1');
    });
    final second = gate.run((lease) async {
      log.add('start2');
    });
    final third = gate.run((lease) async {
      log.add('start3');
    });

    await Future<void>.delayed(Duration.zero);
    expect(log, ['start1']);
    expect(gate.isBusy, isTrue);

    releaseFirst.complete();
    await Future.wait([first, second, third]);
    expect(log, ['start1', 'end1', 'start2', 'start3']);
    expect(gate.isBusy, isFalse);
  });

  test('ошибка первого доходит до первого, второй и третий выполняются',
      () async {
    final first = gate.run<void>((lease) async {
      throw StateError('boom');
    });
    final second = gate.run((lease) async => 42);
    final third = gate.run((lease) async => 'ok');

    await expectLater(first, throwsA(isA<StateError>()));
    expect(await second, 42);
    expect(await third, 'ok');
    expect(gate.isBusy, isFalse);
  });

  test('вложенный run из зоны активного lease бросает StateError', () async {
    final outer = gate.run((lease) async {
      var threw = false;
      try {
        await gate.run((inner) async {});
      } on StateError {
        threw = true;
      }
      expect(threw, isTrue);
      return 7;
    });
    expect(await outer, 7);
    expect(await gate.run((lease) async => 8), 8);
  });

  test('неактивный lease после завершения отклоняется', () async {
    late StorageLease saved;
    await gate.run((lease) async {
      saved = lease;
      expect(lease.isActive, isTrue);
      expect(identical(lease.gate, gate), isTrue);
    });
    expect(saved.isActive, isFalse);
    expect(() => saved.addPostRelease(() {}), throwsStateError);

    final foreign = StorageWriteGate.shared.createForTesting();
    await expectLater(
      foreign.run((lease) async {
        expect(identical(lease.gate, foreign), isTrue);
      }),
      completes,
    );
  });

  test('post-release callback видит закрытый lease и isBusy до хвоста',
      () async {
    var activeInCallback = true;
    var busyInCallback = false;
    final order = <String>[];
    await gate.run((lease) async {
      lease.addPostRelease(() {
        activeInCallback = lease.isActive;
        busyInCallback = gate.isBusy;
        order.add('cb1');
      });
      lease.addPostRelease(() {
        order.add('cb2');
      });
    });
    expect(activeInCallback, isFalse);
    expect(busyInCallback, isTrue);
    expect(order, ['cb1', 'cb2']);
    expect(gate.isBusy, isFalse);
  });

  test('callback вызывается при успехе и при ошибке', () async {
    var successCalled = false;
    final ok = gate.run((lease) async {
      lease.addPostRelease(() => successCalled = true);
      return 1;
    });
    expect(await ok, 1);
    expect(successCalled, isTrue);

    var errorCalled = false;
    final failed = gate.run<void>((lease) async {
      lease.addPostRelease(() => errorCalled = true);
      throw Exception('action failed');
    });
    await expectLater(failed, throwsA(isA<Exception>()));
    expect(errorCalled, isTrue);
  });

  test('ошибка callback не превращает успешную action в ошибку и не блокирует',
      () async {
    final result = await gate.run((lease) async {
      lease.addPostRelease(() => throw StateError('callback failed'));
      lease.addPostRelease(() {});
      return 5;
    });
    expect(result, 5);
    expect(await gate.run((lease) async => 6), 6);
    expect(gate.isBusy, isFalse);
  });

  test('следующий run, поставленный из callback, стартует после callback',
      () async {
    final order = <String>[];
    final first = gate.run((lease) async {
      lease.addPostRelease(() {
        order.add('callback');
        unawaited(
          gate.run((inner) async {
            order.add('next');
          }),
        );
      });
    });
    await first;
    await Future<void>.delayed(Duration.zero);
    expect(order, ['callback', 'next']);
    expect(gate.isBusy, isFalse);
  });
}
