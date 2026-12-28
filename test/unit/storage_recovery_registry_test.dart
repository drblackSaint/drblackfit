import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/storage_recovery_registry.dart';
import 'package:drblackfit/data/storage_write_gate.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory otherDir;

  setUp(() async {
    StorageRecoveryRegistry.resetForTests();
    tempDir = await Directory.systemTemp.createTemp('drblackfit_registry_');
    otherDir = await Directory.systemTemp.createTemp('drblackfit_registry2_');
  });

  tearDown(() async {
    StorageRecoveryRegistry.resetForTests();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
    if (await otherDir.exists()) await otherDir.delete(recursive: true);
  });

  test('canonicalize: один ключ для вариантов пути, разные каталоги независимы',
      () async {
    final a = await StorageRecoveryRegistry.canonicalize(tempDir);
    final b = await StorageRecoveryRegistry.canonicalize(
      Directory('${tempDir.path}/.'),
    );
    if (Platform.isWindows) {
      final c = await StorageRecoveryRegistry.canonicalize(
        Directory('${tempDir.path.toUpperCase()}/.'),
      );
      expect(c, a);
    }
    expect(b, a);
    final other = await StorageRecoveryRegistry.canonicalize(otherDir);
    expect(other, isNot(a));
  });

  test('cacheNeedsResync: соседний путь независим, reset очищает', () async {
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    final other = await StorageRecoveryRegistry.canonicalize(otherDir);
    StorageRecoveryRegistry.setCacheNeedsResync(key, true);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isTrue);
    expect(StorageRecoveryRegistry.isBlocked(key), isTrue);
    expect(StorageRecoveryRegistry.cacheNeedsResync(other), isFalse);
    expect(StorageRecoveryRegistry.isBlocked(other), isFalse);
    StorageRecoveryRegistry.setCacheNeedsResync(key, false);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isFalse);
    StorageRecoveryRegistry.setCacheNeedsResync(other, true);
    StorageRecoveryRegistry.resetForTests();
    expect(StorageRecoveryRegistry.cacheNeedsResync(other), isFalse);
  });

  test('hasPreparedJournal: только tx-* (любой) — барьер; read-only', () async {
    expect(
      await StorageRecoveryRegistry.hasPreparedJournal(tempDir),
      isFalse,
    );
    final txRoot = Directory('${tempDir.path}/.drblackfit_tx');
    await txRoot.create();
    expect(
      await StorageRecoveryRegistry.hasPreparedJournal(tempDir),
      isFalse,
    );
    await Directory('${txRoot.path}/build-1').create();
    await Directory('${txRoot.path}/retired-1').create();
    expect(
      await StorageRecoveryRegistry.hasPreparedJournal(tempDir),
      isFalse,
    );

    // tx-* без manifest / пустой / без COMMITTED — всё равно барьер.
    await Directory('${txRoot.path}/tx-empty').create();
    expect(
      await StorageRecoveryRegistry.hasPreparedJournal(tempDir),
      isTrue,
    );
    // Read-only: каталоги на месте.
    expect(await Directory('${txRoot.path}/tx-empty').exists(), isTrue);
    await Directory('${txRoot.path}/tx-empty').delete();
    expect(
      await StorageRecoveryRegistry.hasPreparedJournal(tempDir),
      isFalse,
    );

    // tx-* с битым содержимым и мусорными файлами — барьер.
    final bad = Directory('${txRoot.path}/tx-bad');
    await bad.create();
    await File('${bad.path}/manifest.json').writeAsString('{broken');
    await File('${bad.path}/COMMITTED').writeAsString('бред');
    expect(
      await StorageRecoveryRegistry.hasPreparedJournal(tempDir),
      isTrue,
    );
    // Файлы не тронуты.
    expect(
      await File('${bad.path}/manifest.json').readAsString(),
      '{broken',
    );
  });

  test('transaction owner: объявленные файлы, активность lease, clear', () async {
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    final otherKey = await StorageRecoveryRegistry.canonicalize(otherDir);
    late StorageLease saved;
    await StorageWriteGate.shared.run((lease) async {
      saved = lease;
      StorageRecoveryRegistry.registerTransactionOwner(
        lease,
        key,
        'tx-1',
        {'workouts.json'},
      );
      expect(
        StorageRecoveryRegistry.isTransactionOwner(
          lease,
          key,
          'workouts.json',
        ),
        isTrue,
      );
      // Необъявленный файл.
      expect(
        StorageRecoveryRegistry.isTransactionOwner(
          lease,
          key,
          'exercises.json',
        ),
        isFalse,
      );
      // Другой каталог.
      expect(
        StorageRecoveryRegistry.isTransactionOwner(
          lease,
          otherKey,
          'workouts.json',
        ),
        isFalse,
      );
      // Повторная регистрация без clear отклоняется.
      expect(
        () => StorageRecoveryRegistry.registerTransactionOwner(
          lease,
          key,
          'tx-2',
          {'workouts.json'},
        ),
        throwsStateError,
      );
      StorageRecoveryRegistry.clearTransactionOwner(lease);
      expect(
        StorageRecoveryRegistry.isTransactionOwner(
          lease,
          key,
          'workouts.json',
        ),
        isFalse,
      );
    });
    // После закрытия lease — всегда false.
    expect(saved.isActive, isFalse);
    expect(
      StorageRecoveryRegistry.isTransactionOwner(
        saved,
        key,
        'workouts.json',
      ),
      isFalse,
    );
    expect(
      () => StorageRecoveryRegistry.registerTransactionOwner(
        saved,
        key,
        'tx-3',
        {'workouts.json'},
      ),
      throwsStateError,
    );
  });

  test('resync owner: активный lease, независимость от tx-владельца', () async {
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    final otherKey = await StorageRecoveryRegistry.canonicalize(otherDir);
    late StorageLease saved;
    await StorageWriteGate.shared.run((lease) async {
      saved = lease;
      StorageRecoveryRegistry.registerResyncOwner(lease, key);
      expect(
        StorageRecoveryRegistry.isResyncOwner(lease, key),
        isTrue,
      );
      expect(
        StorageRecoveryRegistry.isResyncOwner(lease, otherKey),
        isFalse,
      );
      // resync не даёт прав tx-владельца.
      StorageRecoveryRegistry.registerTransactionOwner(
        lease,
        key,
        'tx-1',
        {'workouts.json'},
      );
      expect(
        StorageRecoveryRegistry.isResyncOwner(lease, key),
        isTrue,
      );
      expect(
        StorageRecoveryRegistry.isTransactionOwner(
          lease,
          key,
          'exercises.json',
        ),
        isFalse,
      );
      StorageRecoveryRegistry.clearTransactionOwner(lease);
      expect(
        StorageRecoveryRegistry.isTransactionOwner(
          lease,
          key,
          'workouts.json',
        ),
        isFalse,
      );
      StorageRecoveryRegistry.clearResyncOwner(lease);
      expect(
        StorageRecoveryRegistry.isResyncOwner(lease, key),
        isFalse,
      );
    });
    expect(
      StorageRecoveryRegistry.isResyncOwner(saved, key),
      isFalse,
    );
    expect(
      () => StorageRecoveryRegistry.registerResyncOwner(saved, key),
      throwsStateError,
    );
  });
}
