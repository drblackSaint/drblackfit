import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/storage_recovery_registry.dart';
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';

WorkoutEntry _workout(int exerciseId) => WorkoutEntry(
  id: 0,
  date: '2026-01-01',
  exerciseId: exerciseId,
  sets: 3,
  reps: 10,
  weight: 50,
  order: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory otherDir;
  late Future<Directory> Function() originalProvider;

  setUp(() async {
    originalProvider = DataManager.directoryProvider;
    StorageRecoveryRegistry.resetForTests();
    BackupManager.reset();
    AppDataStore.debugHook = null;
    DataManager.persistChanges = true;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_restore_');
    otherDir = await Directory.systemTemp.createTemp('drblackfit_restore2_');
    DataManager.directoryProvider = () async => tempDir;
    BackupManager.appDocDirProvider = () async => tempDir;
  });

  tearDown(() async {
    AppDataStore.debugHook = null;
    StorageRecoveryRegistry.resetForTests();
    BackupManager.reset();
    DataManager.directoryProvider = originalProvider;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
    if (await otherDir.exists()) await otherDir.delete(recursive: true);
  });

  Future<RestoreExecution> runLocked(
    AppDataStore store,
    Directory docsDir,
    String zip, {
    String name = 'backup.zip',
  }) {
    return StorageWriteGate.shared.run(
      (lease) => BackupManager.performRestoreLocked(
        store: store,
        appDocDir: docsDir,
        zipPath: zip,
        archiveName: name,
        lease: lease,
      ),
    );
  }

  Future<String> writeValidZip() async {
    final store = await AppDataStore.createForTesting();
    if (store.workouts.isEmpty) {
      await store.addWorkout(_workout(store.exercises.first.id));
    }
    final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
    expect(bytes, isNotNull);
    final zipPath = '${tempDir.path}/valid_restore.zip';
    await File(zipPath).writeAsBytes(bytes!, flush: true);
    return zipPath;
  }

  test('storageBlocked: cache-барьер, prepared-журнал, mismatch каталога',
      () async {
    final store = await AppDataStore.createForTesting();
    final zip = await writeValidZip();
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);

    StorageRecoveryRegistry.setCacheNeedsResync(key, true);
    var exec = await runLocked(store, tempDir, zip);
    expect(exec.outcome, RestoreOutcome.storageBlocked);
    StorageRecoveryRegistry.setCacheNeedsResync(key, false);

    await Directory('${tempDir.path}/.drblackfit_tx/tx-evil').create(
      recursive: true,
    );
    exec = await runLocked(store, tempDir, zip);
    expect(exec.outcome, RestoreOutcome.storageBlocked);
    await Directory('${tempDir.path}/.drblackfit_tx').delete(recursive: true);

    exec = await runLocked(store, otherDir, zip);
    expect(exec.outcome, RestoreOutcome.storageBlocked);
  });

  test('pendingRecoveryExists вычисляется под lease', () async {
    final zip = await writeValidZip();
    await File(
      '${tempDir.path}/$kWorkoutsFileName.recovery-pending.json',
    ).writeAsString('[]');
    final store = await AppDataStore.createForTesting();
    expect(store.hasAnyPendingRecovery, isTrue);
    final exec = await runLocked(store, tempDir, zip);
    expect(exec.outcome, RestoreOutcome.pendingRecoveryExists);
  });

  test('invalidBackup до auto-backup', () async {
    final store = await AppDataStore.createForTesting();
    final bad = File('${tempDir.path}/bad.zip');
    await bad.writeAsString('not a zip');
    final exec = await runLocked(store, tempDir, bad.path);
    expect(exec.outcome, RestoreOutcome.invalidBackup);
    final backups = tempDir
        .listSync()
        .where((e) => e.path.contains('backup_pre_restore_'))
        .toList();
    expect(backups, isEmpty);
  });

  test('успех: reload с тем же lease, listener после закрытия lease, запись '
      'встаёт в очередь', () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    await store.addWorkout(_workout(exerciseId));
    final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
    final zip = '${tempDir.path}/valid.zip';
    await File(zip).writeAsBytes(bytes!, flush: true);

    var calls = 0;
    Future<int>? inner;
    store.addListener(() {
      calls++;
      inner ??= store.addWorkout(_workout(exerciseId));
    });
    final exec = await runLocked(store, tempDir, zip);
    expect(exec.outcome, RestoreOutcome.success);
    expect(calls, 1);
    expect(inner, isNotNull);
    expect(store.workouts, hasLength(1));
    await inner!;
    expect(store.workouts, hasLength(2));
    expect(store.storageNeedsResync, isFalse);
  });

  test('reload failed: cache-барьер до освобождения lease; успешный reload '
      'снимает', () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    await store.addWorkout(_workout(exerciseId));
    final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
    final zip = '${tempDir.path}/valid.zip';
    await File(zip).writeAsBytes(bytes!, flush: true);
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);

    var hookActive = true;
    AppDataStore.debugHook = (point) async {
      if (hookActive && point == 'reload:after-managers') {
        throw StateError('reload boom');
      }
    };
    final exec = await runLocked(store, tempDir, zip);
    expect(exec.outcome, RestoreOutcome.reloadFailed);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isTrue);
    hookActive = false;
    await store.reloadAll();
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isFalse);
    expect(store.storageNeedsResync, isFalse);
  });

  test('unpack failed + rollback failed: барьер, данные-сообщения', () async {
    final store = await AppDataStore.createForTesting();
    await store.addWorkout(_workout(store.exercises.first.id));
    final zip = await writeValidZip();
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    BackupManager.extractZipToDocsProvider =
        (file, dir) async => false;
    final exec = await runLocked(store, tempDir, zip);
    expect(exec.outcome, RestoreOutcome.unpackFailedRollbackFailed);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isTrue);
    expect(
      exec.messages.any((m) => m.kind == RestoreMessageKind.error),
      isTrue,
    );
    await store.reloadAll();
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isFalse);
  });
}
