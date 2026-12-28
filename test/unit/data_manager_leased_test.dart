import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/leased_entity_repository.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/data/storage_recovery_registry.dart';
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/repositories/multi_manager_transaction.dart';

/// Менеджер без `_file`: init не инициализирует файл (как widget-double).
class _NoFileManager extends DataManager<ProfileEntry> {
  _NoFileManager() : super('nofile.json', ProfileEntry.fromMap);

  @override
  Future<void> performInit({
    required Directory directory,
    required StorageLease lease,
  }) async {}
}

/// Считает вызовы хуков — проверяет единый путь публичного и leased-входа.
class _CountingManager extends DataManager<ProfileEntry> {
  _CountingManager() : super('profiles.json', ProfileEntry.fromMap);

  int addEntryHooks = 0;
  int updateAllHooks = 0;
  int deleteAllHooks = 0;
  int applyRecoveryHooks = 0;
  int dismissHooks = 0;
  int deleteCorruptHooks = 0;

  @override
  Future<int> performAddEntry(ProfileEntry entry, StorageLease lease) {
    addEntryHooks++;
    return super.performAddEntry(entry, lease);
  }

  @override
  Future<void> performUpdateAll(
    Map<int, dynamic> entries,
    StorageLease lease,
  ) {
    updateAllHooks++;
    return super.performUpdateAll(entries, lease);
  }

  @override
  Future<void> performDeleteAll(List<int> ids, StorageLease lease) {
    deleteAllHooks++;
    return super.performDeleteAll(ids, lease);
  }

  @override
  Future<RecoveryApplyResult> performApplyRecovery(
    File corruptFile,
    List<dynamic> recoveredRaw,
    StorageLease lease,
  ) {
    applyRecoveryHooks++;
    return super.performApplyRecovery(corruptFile, recoveredRaw, lease);
  }

  @override
  Future<List<String>> performDismissQuarantine({
    File? source,
    required StorageLease lease,
  }) {
    dismissHooks++;
    return super.performDismissQuarantine(source: source, lease: lease);
  }

  @override
  Future<void> performDeleteCorruptFile(File f, StorageLease lease) {
    deleteCorruptHooks++;
    return super.performDeleteCorruptFile(f, lease);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Future<Directory> Function() originalProvider;

  setUp(() async {
    originalProvider = DataManager.directoryProvider;
    StorageRecoveryRegistry.resetForTests();
    DataManager.persistChanges = true;
    DataManager.directoryProvider = () async => tempDir;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_dm_leased_');
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    DataManager.directoryProvider = originalProvider;
    StorageRecoveryRegistry.resetForTests();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  DataManager<ProfileEntry> manager([String name = 'p.json']) =>
      DataManager<ProfileEntry>(name, ProfileEntry.fromMap);

  List<File> copies(String base, {bool pending = false}) => Directory(tempDir.path)
      .listSync()
      .whereType<File>()
      .where((f) {
        final n = f.path.split(RegExp(r'[\\/]')).last;
        return pending
            ? n.startsWith('$base.recovery-pending.corrupt-')
            : n.startsWith('$base.corrupt-');
      })
      .toList();

  test('старый API под gate: Future.wait двух add сохраняет обе записи',
      () async {
    final dm = manager(kWorkoutsFileName);
    await dm.init();
    final ids = await Future.wait([
      dm.addEntry(ProfileEntry(id: 0, name: 'A')),
      dm.addEntry(ProfileEntry(id: 0, name: 'B')),
    ]);
    expect(ids.toSet(), {1, 2});
    final raw = await File('${tempDir.path}/$kWorkoutsFileName').readAsString();
    expect((jsonDecode(raw) as List).length, 2);
    expect(dm.getAllEntries().length, 2);
  });

  test('leased-вызов с активным lease не ждёт второй раз', () async {
    final dm = manager(kWorkoutsFileName);
    await dm.init();
    await StorageWriteGate.shared.run((lease) async {
      await dm.addEntryLeased(ProfileEntry(id: 0, name: 'A'), lease);
      expect(dm.getAllEntries().length, 1);
      // Старый публичный метод внутри lease дал бы повторный вход.
      await expectLater(
        dm.addEntry(ProfileEntry(id: 0, name: 'B')),
        throwsStateError,
      );
    });
    expect(dm.getAllEntries().length, 1);
  });

  test('неактивный/чужой lease → StateError', () async {
    final dm = manager(kWorkoutsFileName);
    await dm.init();
    late StorageLease saved;
    await StorageWriteGate.shared.run((lease) async => saved = lease);
    expect(
      () => dm.addEntryLeased(ProfileEntry(id: 0, name: 'X'), saved),
      throwsStateError,
    );
    final foreign = StorageWriteGate.shared.createForTesting();
    await expectLater(
      foreign.run(
        (lease) => dm.addEntryLeased(
          ProfileEntry(id: 0, name: 'Y'),
          lease,
        ),
      ),
      throwsStateError,
    );
  });

  test('ошибка _saveData откатывает _entries/_nextId', () async {
    final dm = manager('fail.json');
    await dm.init();
    await Directory('${tempDir.path}/fail.json.tmp').create();
    await expectLater(
      dm.addEntry(ProfileEntry(id: 0, name: 'A')),
      throwsA(isA<RepositoryIoException>()),
    );
    expect(dm.getAllEntries(), isEmpty);
    await Directory('${tempDir.path}/fail.json.tmp').delete();
    expect(await dm.addEntry(ProfileEntry(id: 0, name: 'B')), 1);
  });

  test('leased-варианты делегируют в те же хуки', () async {
    final dm = _CountingManager();
    await dm.init();
    await StorageWriteGate.shared.run((lease) async {
      await dm.addEntryLeased(ProfileEntry(id: 0, name: 'A'), lease);
      await dm.updateAllLeased(
        {
          1: ProfileEntry(id: 1, name: 'B'),
        },
        lease,
      );
      await dm.deleteAllLeased([1], lease);
      final r = await dm.applyRecoveryLeased(
        File('${tempDir.path}/profiles.corrupt-x.json'),
        [ProfileEntry(id: 0, name: 'C')],
        lease,
      );
      expect(r.applied, 1);
    });
    // Публичные входы идут в те же хуки.
    await dm.addEntry(ProfileEntry(id: 0, name: 'D'));
    expect(dm.addEntryHooks, 2);
    expect(dm.updateAllHooks, 1);
    expect(dm.deleteAllHooks, 1);
    expect(dm.applyRecoveryHooks, 1);
  });

  test('persistChanges=false: менеджер без _file не даёт I/O-ошибок', () async {
    DataManager.persistChanges = false;
    final dm = _NoFileManager();
    await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
    await dm.updateEntry(1, ProfileEntry(id: 1, name: 'B'));
    expect(dm.getAllEntries().single.name, 'B');
  });

  test('deleteCorruptFile: публичный и leased-вход на последней main-копии',
      () async {
    for (final leased in [false, true]) {
      final file = leased ? 'q2.json' : 'q.json';
      await File('${tempDir.path}/$file').writeAsString('not json');
      final dm = manager(file);
      await dm.init();
      expect(dm.mainQuarantined, isTrue);
      final copy = copies('q${leased ? '2' : ''}').single;
      if (leased) {
        await StorageWriteGate.shared.run(
          (lease) => dm.deleteCorruptFileLeased(copy, lease),
        );
      } else {
        await dm.deleteCorruptFile(copy);
      }
      expect(dm.mainQuarantined, isFalse);
      expect(dm.wasQuarantined, isFalse);
      expect(await copy.exists(), isFalse);
      expect(copies('q${leased ? '2' : ''}', pending: false), isEmpty);
      final resolved = Directory(tempDir.path)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('q${leased ? '2' : ''}.resolved-'))
          .toList();
      expect(resolved, hasLength(1));
      expect(await File('${tempDir.path}/$file').readAsString(), '[]');
    }
  });

  test('deleteCorruptFile: сбой save внутри dismiss (публичный и leased)',
      () async {
    for (final leased in [false, true]) {
      final base = leased ? 'q4' : 'q3';
      final file = '$base.json';
      await File('${tempDir.path}/$file').writeAsString('not json');
      await Directory('${tempDir.path}/$file.tmp').create();
      final dm = manager(file);
      await dm.init();
      expect(dm.mainQuarantined, isTrue);
      final copy = copies(base).single;
      if (leased) {
        await expectLater(
          StorageWriteGate.shared.run(
            (lease) => dm.deleteCorruptFileLeased(copy, lease),
          ),
          throwsA(isA<RepositoryIoException>()),
        );
      } else {
        await expectLater(
          () => dm.deleteCorruptFile(copy),
          throwsA(isA<RepositoryIoException>()),
        );
      }
      expect(await copy.exists(), isTrue);
      expect(dm.mainQuarantined, isTrue);
      expect(await File('${tempDir.path}/$file').readAsString(), 'not json');
    }
  });

  test('LeasedRepositoryAdapter: MultiManagerTransaction откатывает без gate',
      () async {
    DataManager.persistChanges = false;
    await StorageWriteGate.shared.run((lease) async {
      final dm = manager('adapt.json');
      await dm.initLeased(directory: tempDir, lease: lease);
      await dm.insertEntryLeased(ProfileEntry(id: 1, name: 'A'), lease);
      final adapter = LeasedRepositoryAdapter<ProfileEntry>(dm, lease);
      final tx = MultiManagerTransaction([adapter])..begin();
      await adapter.updateEntry(1, ProfileEntry(id: 1, name: 'B'));
      await adapter.deleteEntry(1);
      await adapter.insertAll([ProfileEntry(id: 2, name: 'C')]);
      await tx.rollback();
      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().single.name, 'A');
      await adapter.addAll([ProfileEntry(id: 0, name: 'D')]);
      expect(dm.getAllEntries().length, 2);
    });
  });

  test('LeasedRepositoryAdapter: неактивный/чужой lease → StateError', () async {
    DataManager.persistChanges = false;
    late LeasedRepositoryAdapter<ProfileEntry> saved;
    await StorageWriteGate.shared.run((lease) async {
      final dm = manager('adapt2.json');
      await dm.initLeased(directory: tempDir, lease: lease);
      saved = LeasedRepositoryAdapter<ProfileEntry>(dm, lease);
      expect(saved.getAllEntries(), isEmpty);
    });
    expect(() => saved.getAllEntries(), throwsStateError);
    late DataManager<ProfileEntry> sharedDm;
    await StorageWriteGate.shared.run((lease) async {
      sharedDm = manager('adapt3.json');
      await sharedDm.initLeased(directory: tempDir, lease: lease);
    });
    final foreign = StorageWriteGate.shared.createForTesting();
    await foreign.run((lease) async {
      final adapter = LeasedRepositoryAdapter<ProfileEntry>(
        sharedDm,
        lease,
      );
      await expectLater(
        () => adapter.insertAll([ProfileEntry(id: 1, name: 'X')]),
        throwsStateError,
      );
      expect(() => adapter.getAllEntries(), throwsStateError);
    });
  });

  group('guard подготовленного журнала и cache-барьера', () {
    test('init/initLeased блокирует prepared, но не cache', () async {
      final txDir = Directory('${tempDir.path}/.drblackfit_tx/tx-evil');
      await txDir.create(recursive: true);
      final dm = manager(kWorkoutsFileName);
      await expectLater(
        dm.init(),
        throwsA(
          isA<RepositoryIoException>()
              .having((e) => e.fileName, 'fileName', '.drblackfit_tx')
              .having(
                (e) => e.operation,
                'operation',
                'transaction-recovery',
              ),
        ),
      );
      await expectLater(
        StorageWriteGate.shared.run(
          (lease) => dm.initLeased(directory: tempDir, lease: lease),
        ),
        throwsA(isA<RepositoryIoException>()),
      );
      expect(await File('${tempDir.path}/$kWorkoutsFileName').exists(), isFalse);

      // cache без tx не блокирует init.
      await txDir.delete(recursive: true);
      final key = await StorageRecoveryRegistry.canonicalize(tempDir);
      StorageRecoveryRegistry.setCacheNeedsResync(key, true);
      final dm2 = manager(kExercisesFileName);
      await dm2.init();
      expect(dm2.getAllEntries(), isEmpty);
      // Мутация без resync-владельца отклоняется.
      await expectLater(
        dm2.addEntry(ProfileEntry(id: 0, name: 'A')),
        throwsA(isA<RepositoryIoException>()),
      );
    });

    test('мутации блокируются prepared и cache; владельцы дают точечное право',
        () async {
      final key = await StorageRecoveryRegistry.canonicalize(tempDir);
      final dm = manager(kWorkoutsFileName);
      await dm.init();
      final other = manager(kExercisesFileName);
      await other.init();

      await Directory('${tempDir.path}/.drblackfit_tx/tx-1').create(
        recursive: true,
      );
      await expectLater(
        dm.addEntry(ProfileEntry(id: 0, name: 'A')),
        throwsA(isA<RepositoryIoException>()),
      );
      await StorageWriteGate.shared.run((lease) async {
        // Произвольный lease не обходит prepared.
        await expectLater(
          dm.addEntryLeased(ProfileEntry(id: 0, name: 'B'), lease),
          throwsA(isA<RepositoryIoException>()),
        );
        StorageRecoveryRegistry.registerTransactionOwner(
          lease,
          key,
          'tx-1',
          {kWorkoutsFileName},
        );
        await dm.addEntryLeased(ProfileEntry(id: 0, name: 'C'), lease);
        // Необъявленный файл — отказ.
        await expectLater(
          other.addEntryLeased(ProfileEntry(id: 0, name: 'D'), lease),
          throwsA(isA<RepositoryIoException>()),
        );
        // tx-владелец не обходит cache.
        StorageRecoveryRegistry.setCacheNeedsResync(key, true);
        await expectLater(
          dm.addEntryLeased(ProfileEntry(id: 0, name: 'E'), lease),
          throwsA(isA<RepositoryIoException>()),
        );
        // resync-владелец разрешает cache, но не prepared другим файлам.
        StorageRecoveryRegistry.registerResyncOwner(lease, key);
        await dm.addEntryLeased(ProfileEntry(id: 0, name: 'F'), lease);
        await expectLater(
          other.addEntryLeased(ProfileEntry(id: 0, name: 'G'), lease),
          throwsA(isA<RepositoryIoException>()),
        );
        StorageRecoveryRegistry.clearResyncOwner(lease);
        StorageRecoveryRegistry.clearTransactionOwner(lease);
      });
      expect(dm.getAllEntries().length, 2);
    });

    test('build-* не блокирует; persistChanges=false не опрашивает registry',
        () async {
      await Directory('${tempDir.path}/.drblackfit_tx/build-1').create(
        recursive: true,
      );
      final dm = manager(kWorkoutsFileName);
      await dm.init();
      await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      expect(dm.getAllEntries().length, 1);

      DataManager.persistChanges = false;
      final mem = _NoFileManager();
      final key = await StorageRecoveryRegistry.canonicalize(tempDir);
      StorageRecoveryRegistry.setCacheNeedsResync(key, true);
      await mem.addEntry(ProfileEntry(id: 0, name: 'B'));
      expect(mem.getAllEntries().length, 1);
    });
  });
}
