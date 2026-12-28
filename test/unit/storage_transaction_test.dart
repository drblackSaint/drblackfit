import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/data/storage_recovery_registry.dart';
import 'package:drblackfit/data/storage_transaction.dart';
import 'package:drblackfit/data/storage_write_gate.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docsDir;
  late String key;

  setUp(() async {
    StorageRecoveryRegistry.resetForTests();
    StorageTransaction.debugHook = null;
    docsDir = await Directory.systemTemp.createTemp('drblackfit_tx_');
    key = await StorageRecoveryRegistry.canonicalize(docsDir);
  });

  tearDown(() async {
    StorageTransaction.debugHook = null;
    StorageRecoveryRegistry.resetForTests();
    if (await docsDir.exists()) await docsDir.delete(recursive: true);
  });

  Future<void> writeMain(String name, String text) =>
      File('${docsDir.path}/$name').writeAsString(text, flush: true);
  Future<String> readMain(String name) =>
      File('${docsDir.path}/$name').readAsString();
  Future<List<String>> txEntries() async {
    final service = Directory('${docsDir.path}/.drblackfit_tx');
    if (!await service.exists()) return const [];
    return (await service.list().toList())
        .map((e) => e.path.split(RegExp(r'[\\/]')).last)
        .toList()
      ..sort();
  }

  test('успех: body меняет файлы, owner только внутри tx, tx убран', () async {
    await writeMain(kWorkoutsFileName, '[old]');
    final points = <String>[];
    StorageTransaction.debugHook = (point, txDir) async {
      points.add(point);
    };
    StorageLease? savedLease;
    final result = await StorageWriteGate.shared.run((lease) {
      savedLease = lease;
      return StorageTransaction.run<String>(
        docsDir: docsDir,
        fileNames: [kWorkoutsFileName, kWorkoutsFileName, 'unknown.json'],
        lease: lease,
        body: () async {
          expect(
            StorageRecoveryRegistry.isTransactionOwner(
              lease,
              key,
              kWorkoutsFileName,
            ),
            isTrue,
          );
          // Необъявленный файл — не участник.
          expect(
            StorageRecoveryRegistry.isTransactionOwner(
              lease,
              key,
              kExercisesFileName,
            ),
            isFalse,
          );
          await writeMain(kWorkoutsFileName, '[new]');
          return 'ok';
        },
      );
    });

    expect(result, 'ok');
    expect(await readMain(kWorkoutsFileName), '[new]');
    expect(await txEntries(), isEmpty);
    expect(points, contains('after-build'));
    expect(points, contains('before-retire'));
    expect(savedLease!.isActive, isFalse);
    expect(
      StorageRecoveryRegistry.isTransactionOwner(
        savedLease!,
        key,
        kWorkoutsFileName,
      ),
      isFalse,
    );
  });

  test('сбой body: pre-image main+pending, disposition rolledBack', () async {
    await writeMain(kWorkoutsFileName, '[old-main]');
    final pending = File(
      '${docsDir.path}/$kWorkoutsFileName.recovery-pending.json',
    );
    await pending.writeAsString('[old-pending]', flush: true);
    await writeMain(kExercisesFileName, '[old-exercises]');

    Object? caught;
    StorageTransactionFailure? failure;
    try {
      await StorageWriteGate.shared.run((lease) {
        return StorageTransaction.run<void>(
          docsDir: docsDir,
          fileNames: [kWorkoutsFileName, kExercisesFileName],
          lease: lease,
          body: () async {
            await writeMain(kWorkoutsFileName, '[new]');
            await pending.delete();
            await writeMain(kExercisesFileName, '[new-ex]');
            throw const FormatException('body boom');
          },
        );
      });
    } catch (e) {
      caught = e;
    }
    expect(caught, isA<StorageTransactionFailure>());
    failure = caught as StorageTransactionFailure;
    expect(
      failure.disposition,
      StorageTransactionDisposition.rolledBack,
    );
    expect(failure.originalError, isA<FormatException>());
    expect(failure.originalError.toString(), contains('body boom'));
    expect(await readMain(kWorkoutsFileName), '[old-main]');
    expect(await pending.readAsString(), '[old-pending]');
    expect(await readMain(kExercisesFileName), '[old-exercises]');
    expect(await txEntries(), isEmpty);
  });

  test('run при чужом tx и при cacheNeedsResync — отказ до build', () async {
    await Directory('${docsDir.path}/.drblackfit_tx/tx-other').create(
      recursive: true,
    );
    await expectLater(
      StorageWriteGate.shared.run(
        (lease) => StorageTransaction.run<void>(
          docsDir: docsDir,
          fileNames: [kWorkoutsFileName],
          lease: lease,
          body: () async {},
        ),
      ),
      throwsA(
        isA<RepositoryIoException>()
            .having((e) => e.fileName, 'fileName', '.drblackfit_tx')
            .having((e) => e.operation, 'operation', 'transaction-recovery'),
      ),
    );
    expect(await txEntries(), ['tx-other']);

    // Снимаем tx, ставим cache-барьер.
    await Directory('${docsDir.path}/.drblackfit_tx/tx-other').delete();
    StorageRecoveryRegistry.setCacheNeedsResync(key, true);
    await expectLater(
      StorageWriteGate.shared.run(
        (lease) => StorageTransaction.run<void>(
          docsDir: docsDir,
          fileNames: [kWorkoutsFileName],
          lease: lease,
          body: () async {},
        ),
      ),
      throwsA(isA<RepositoryIoException>()),
    );
  });

  test('неактивный lease → StateError', () async {
    late StorageLease saved;
    await StorageWriteGate.shared.run((lease) async => saved = lease);
    expect(saved.isActive, isFalse);
    await expectLater(
      StorageTransaction.run<void>(
        docsDir: docsDir,
        fileNames: [kWorkoutsFileName],
        lease: saved,
        body: () async {},
      ),
      throwsStateError,
    );
    // Чужой gate.
    final foreign = StorageWriteGate.shared.createForTesting();
    await expectLater(
      foreign.run(
        (lease) => StorageTransaction.run<void>(
          docsDir: docsDir,
          fileNames: [kWorkoutsFileName],
          lease: lease,
          body: () async {},
        ),
      ),
      throwsStateError,
    );
  });

  test('сбой отката: tx остаётся, recoveryRequired; recoverPending лечит',
      () async {
    await writeMain(kWorkoutsFileName, '[old]');
    var failRestore = true;
    StorageTransaction.debugHook = (point, txDir) async {
      if (failRestore && point == 'restore:000:main') {
        throw const FileSystemException('restore boom');
      }
    };
    await expectLater(
      StorageWriteGate.shared.run(
        (lease) => StorageTransaction.run<void>(
          docsDir: docsDir,
          fileNames: [kWorkoutsFileName],
          lease: lease,
          body: () async {
            await writeMain(kWorkoutsFileName, '[new]');
            throw StateError('body failed');
          },
        ),
      ),
      throwsA(
        isA<StorageTransactionFailure>().having(
          (f) => f.disposition,
          'disposition',
          StorageTransactionDisposition.recoveryRequired,
        ),
      ),
    );
    // Пользовательский файл ещё новый, tx сохранён.
    expect(await readMain(kWorkoutsFileName), '[new]');
    expect((await txEntries()).where((n) => n.startsWith('tx-')), isNotEmpty);

    failRestore = false;
    await StorageWriteGate.shared.run(
      (lease) => StorageTransaction.recoverPending(docsDir, lease),
    );
    expect(await readMain(kWorkoutsFileName), '[old]');
    expect((await txEntries()).where((n) => n.startsWith('tx-')), isEmpty);
  });

  test('retire failure после COMMITTED: успех, tx остаётся; recoverPending '
      'не откатывает новые байты', () async {
    await writeMain(kWorkoutsFileName, '[old]');
    var failRetire = true;
    StorageTransaction.debugHook = (point, txDir) async {
      if (failRetire && point == 'before-retire') {
        throw const FileSystemException('retire boom');
      }
    };
    final result = await StorageWriteGate.shared.run(
      (lease) => StorageTransaction.run<int>(
        docsDir: docsDir,
        fileNames: [kWorkoutsFileName],
        lease: lease,
        body: () async {
          await writeMain(kWorkoutsFileName, '[new]');
          return 9;
        },
      ),
    );
    expect(result, 9);
    expect(await readMain(kWorkoutsFileName), '[new]');
    final entries = await txEntries();
    final tx = entries.where((n) => n.startsWith('tx-')).single;
    expect(
      await File('${docsDir.path}/.drblackfit_tx/$tx/COMMITTED').exists(),
      isTrue,
    );

    failRetire = false;
    await StorageWriteGate.shared.run(
      (lease) => StorageTransaction.recoverPending(docsDir, lease),
    );
    expect(await readMain(kWorkoutsFileName), '[new]');
    expect((await txEntries()).where((n) => n.startsWith('tx-')), isEmpty);
  });

  test('маркер: точно нет → откат; валиден → коммит; невалиден → fail-closed',
      () async {
    // (b) запись маркера бросила, маркера нет → откат.
    await writeMain(kWorkoutsFileName, '[old]');
    StorageTransaction.debugHook = (point, txDir) async {
      if (point == 'marker-write') {
        throw const FileSystemException('marker boom');
      }
    };
    await expectLater(
      StorageWriteGate.shared.run(
        (lease) => StorageTransaction.run<void>(
          docsDir: docsDir,
          fileNames: [kWorkoutsFileName],
          lease: lease,
          body: () async {
            await writeMain(kWorkoutsFileName, '[new]');
          },
        ),
      ),
      throwsA(
        isA<StorageTransactionFailure>().having(
          (f) => f.disposition,
          'disposition',
          StorageTransactionDisposition.rolledBack,
        ),
      ),
    );
    expect(await readMain(kWorkoutsFileName), '[old]');

    // (a) запись маркера бросила, но валидный маркер есть → коммит.
    StorageTransaction.debugHook = (point, txDir) async {
      if (point == 'marker-write') {
        final txId = txDir.path.split(RegExp(r'[\\/]')).last.substring(3);
        await File(
          '${txDir.path}/COMMITTED',
        ).writeAsString('committed:$txId\n', flush: true);
        throw const FileSystemException('marker boom after write');
      }
    };
    final okResult = await StorageWriteGate.shared.run(
      (lease) => StorageTransaction.run<int>(
        docsDir: docsDir,
        fileNames: [kWorkoutsFileName],
        lease: lease,
        body: () async {
          await writeMain(kWorkoutsFileName, '[new-committed]');
          return 11;
        },
      ),
    );
    expect(okResult, 11);
    expect(await readMain(kWorkoutsFileName), '[new-committed]');
    expect((await txEntries()).where((n) => n.startsWith('tx-')), isEmpty);

    // (c) невалидный маркер → recoveryRequired, данные не откатываются.
    StorageTransaction.debugHook = (point, txDir) async {
      if (point == 'marker-write') {
        await File(
          '${txDir.path}/COMMITTED',
        ).writeAsString('garbage', flush: true);
        throw const FileSystemException('marker boom after garbage');
      }
    };
    await expectLater(
      StorageWriteGate.shared.run(
        (lease) => StorageTransaction.run<void>(
          docsDir: docsDir,
          fileNames: [kWorkoutsFileName],
          lease: lease,
          body: () async {
            await writeMain(kWorkoutsFileName, '[new-uncommitted]');
          },
        ),
      ),
      throwsA(
        isA<StorageTransactionFailure>().having(
          (f) => f.disposition,
          'disposition',
          StorageTransactionDisposition.recoveryRequired,
        ),
      ),
    );
    expect(await readMain(kWorkoutsFileName), '[new-uncommitted]');
    expect((await txEntries()).where((n) => n.startsWith('tx-')), isNotEmpty);

    // recoverPending на невалидном маркере — fail-closed, файлы не тронуты.
    await expectLater(
      StorageWriteGate.shared.run(
        (lease) => StorageTransaction.recoverPending(docsDir, lease),
      ),
      throwsA(isA<RepositoryIoException>()),
    );
    expect(await readMain(kWorkoutsFileName), '[new-uncommitted]');
  });

  test('present/absent main и pending восстанавливаются точно', () async {
    // main workouts отсутствует, pending присутствует; exercises main есть.
    final pending = File(
      '${docsDir.path}/$kWorkoutsFileName.recovery-pending.json',
    );
    await pending.writeAsString('[pending]', flush: true);
    await writeMain(kExercisesFileName, '[ex]');
    await expectLater(
      StorageWriteGate.shared.run(
        (lease) => StorageTransaction.run<void>(
          docsDir: docsDir,
          fileNames: [kWorkoutsFileName, kExercisesFileName],
          lease: lease,
          body: () async {
            await writeMain(kWorkoutsFileName, '[new-main]');
            await pending.writeAsString('[new-pending]', flush: true);
            await File('${docsDir.path}/$kExercisesFileName').delete();
            throw StateError('fail');
          },
        ),
      ),
      throwsA(isA<StorageTransactionFailure>()),
    );
    expect(
      await File('${docsDir.path}/$kWorkoutsFileName').exists(),
      isFalse,
    );
    expect(await pending.readAsString(), '[pending]');
    expect(await readMain(kExercisesFileName), '[ex]');
  });

  test('подменённый снимок → fail-closed до касания пользовательских файлов',
      () async {
    await writeMain(kWorkoutsFileName, '[old]');
    StorageTransaction.debugHook = (point, txDir) async {
      if (point == 'before-manifest-read') {
        final snapshot = File('${txDir.path}/snap-000-main.bin');
        await snapshot.writeAsString('[tampered]', flush: true);
      }
    };
    await expectLater(
      StorageWriteGate.shared.run(
        (lease) => StorageTransaction.run<void>(
          docsDir: docsDir,
          fileNames: [kWorkoutsFileName],
          lease: lease,
          body: () async {
            await writeMain(kWorkoutsFileName, '[new]');
            throw StateError('fail');
          },
        ),
      ),
      throwsA(
        isA<StorageTransactionFailure>().having(
          (f) => f.disposition,
          'disposition',
          StorageTransactionDisposition.recoveryRequired,
        ),
      ),
    );
    expect(await readMain(kWorkoutsFileName), '[new]');
    expect((await txEntries()).where((n) => n.startsWith('tx-')), isNotEmpty);
  });

  test('recoverPending: без COMMITTED откатывает, build/retired удаляет; '
      'cacheNeedsResync не меняет', () async {
    await writeMain(kWorkoutsFileName, '[old]');
    // Оставляем tx без COMMITTED: имитируем обрыв на marker-write, а
    // откат внутри run ломаем, чтобы tx остался на диске.
    StorageTransaction.debugHook = (point, txDir) async {
      if (point == 'marker-write') {
        throw const FileSystemException('crash');
      }
      if (point == 'restore:000:main') {
        throw const FileSystemException('rollback crash');
      }
    };
    await expectLater(
      StorageWriteGate.shared.run(
        (lease) => StorageTransaction.run<void>(
          docsDir: docsDir,
          fileNames: [kWorkoutsFileName],
          lease: lease,
          body: () async {
            await writeMain(kWorkoutsFileName, '[new]');
          },
        ),
      ),
      throwsA(isA<StorageTransactionFailure>()),
    );
    expect(await readMain(kWorkoutsFileName), '[new]');

    final service = Directory('${docsDir.path}/.drblackfit_tx');
    await Directory('${service.path}/build-dead').create(recursive: true);
    await Directory('${service.path}/retired-dead').create(recursive: true);
    await File('${service.path}/build-dead/x').writeAsString('x');
    StorageRecoveryRegistry.setCacheNeedsResync(key, true);

    StorageTransaction.debugHook = null;
    await StorageWriteGate.shared.run(
      (lease) => StorageTransaction.recoverPending(docsDir, lease),
    );
    expect(await readMain(kWorkoutsFileName), '[old]');
    final names = await txEntries();
    expect(names.where((n) => n.startsWith('tx-')), isEmpty);
    expect(names.where((n) => n.startsWith('build-')), isEmpty);
    expect(names.where((n) => n.startsWith('retired-')), isEmpty);
    // recoverPending не снимает cache-барьер.
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isTrue);
  });

  test('malformed manifest / неизвестное и дублирующее имя / traversal / '
      'txId mismatch → fail-closed без изменения файлов', () async {
    Future<Directory> makeTx(
      String txId,
      Object manifest, {
      Map<String, List<int>> snapshots = const {},
    }) async {
      final dir = Directory('${docsDir.path}/.drblackfit_tx/tx-$txId');
      await dir.create(recursive: true);
      await File('${dir.path}/manifest.json').writeAsString(
        manifest is String ? manifest : jsonEncode(manifest),
      );
      for (final e in snapshots.entries) {
        await File('${dir.path}/${e.key}').writeAsBytes(e.value, flush: true);
      }
      return dir;
    }

    final cases = <String, Future<Directory> Function()>{
      'malformed': () => makeTx('1', '{broken'),
      'unknown': () => makeTx('2', {
        'format': 1,
        'txId': '2',
        'files': [
          {'name': 'evil.json', 'main': null, 'pending': null},
        ],
      }),
      'duplicate': () => makeTx('3', {
        'format': 1,
        'txId': '3',
        'files': [
          {'name': kWorkoutsFileName, 'main': null, 'pending': null},
          {'name': kWorkoutsFileName, 'main': null, 'pending': null},
        ],
      }),
      'traversal': () => makeTx('4', {
        'format': 1,
        'txId': '4',
        'files': [
          {'name': '../workouts.json', 'main': null, 'pending': null},
        ],
      }),
      'txId mismatch': () => makeTx('5', {
        'format': 1,
        'txId': 'other',
        'files': [],
      }),
    };

    for (final entry in cases.entries) {
      await writeMain(kWorkoutsFileName, '[old]');
      final service = Directory('${docsDir.path}/.drblackfit_tx');
      if (await service.exists()) await service.delete(recursive: true);
      final tx = await entry.value();
      await expectLater(
        StorageWriteGate.shared.run(
          (lease) => StorageTransaction.recoverPending(docsDir, lease),
        ),
        throwsA(
          isA<RepositoryIoException>()
              .having((e) => e.fileName, 'fileName', '.drblackfit_tx')
              .having(
                (e) => e.operation,
                'operation',
                'transaction-recovery',
              ),
        ),
        reason: entry.key,
      );
      expect(await readMain(kWorkoutsFileName), '[old]',
          reason: '${entry.key}: пользовательский файл не тронут');
      expect(await tx.exists(), isTrue,
          reason: '${entry.key}: tx остаётся для ручного разбора');
    }
  });

  test('missing snapshot / неверные size и CRC → fail-closed без касания '
      'пользовательских файлов', () async {
    Future<void> makeTx(
      String txId, {
      required bool writeSnapshot,
      required int size,
      required int crc,
    }) async {
      final dir = Directory('${docsDir.path}/.drblackfit_tx/tx-$txId');
      await dir.create(recursive: true);
      await File('${dir.path}/manifest.json').writeAsString(jsonEncode({
        'format': 1,
        'txId': txId,
        'files': [
          {
            'name': kWorkoutsFileName,
            'main': {
              'size': size,
              'crc': crc,
              'snapshot': 'snap-000-main.bin',
            },
            'pending': null,
          },
        ],
      }));
      if (writeSnapshot) {
        await File('${dir.path}/snap-000-main.bin')
            .writeAsBytes(utf8.encode('[x]'), flush: true);
      }
    }

    final scenarios = <String, Future<void> Function()>{
      'missing snapshot': () => makeTx(
        '1',
        writeSnapshot: false,
        size: 3,
        crc: 0,
      ),
      'wrong crc': () => makeTx(
        '2',
        writeSnapshot: true,
        size: 3,
        crc: 0,
      ),
      'wrong size': () => makeTx(
        '3',
        writeSnapshot: true,
        size: 999,
        crc: 0,
      ),
    };
    for (final entry in scenarios.entries) {
      await writeMain(kWorkoutsFileName, '[old]');
      final service = Directory('${docsDir.path}/.drblackfit_tx');
      if (await service.exists()) await service.delete(recursive: true);
      await entry.value();
      await expectLater(
        StorageWriteGate.shared.run(
          (lease) => StorageTransaction.recoverPending(docsDir, lease),
        ),
        throwsA(isA<RepositoryIoException>()),
        reason: entry.key,
      );
      expect(await readMain(kWorkoutsFileName), '[old]', reason: entry.key);
      final txDirs = (await txEntries()).where((n) => n.startsWith('tx-'));
      expect(txDirs, isNotEmpty, reason: '${entry.key}: tx не удалён');
    }
  });
}
