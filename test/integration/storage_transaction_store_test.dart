import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/day_category_entry.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/measurement_category_entry.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/storage_recovery_registry.dart';
import 'package:drblackfit/data/storage_transaction.dart';
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';
import 'package:drblackfit/utils/exchange/data_importer.dart';
import 'package:drblackfit/utils/exchange/export_format.dart';
import 'package:drblackfit/utils/exchange/import_result.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/sheet_registry.dart';
import 'package:drblackfit/utils/exchange/zip_csv_writer.dart';

WorkoutEntry _workout(int exerciseId, {int profileId = -1, String date = '2026-01-01'}) =>
    WorkoutEntry(
      id: 0,
      date: date,
      exerciseId: exerciseId,
      profileId: profileId,
      sets: 3,
      reps: 10,
      weight: 50,
      order: 0,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Future<Directory> Function() originalProvider;

  setUp(() async {
    originalProvider = DataManager.directoryProvider;
    StorageRecoveryRegistry.resetForTests();
    DataManager.persistChanges = true;
    StorageTransaction.debugHook = null;
    AppDataStore.debugHook = null;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_store_tx_');
    DataManager.directoryProvider = () async => tempDir;
    BackupManager.appDocDirProvider = () async => tempDir;
  });

  tearDown(() async {
    StorageTransaction.debugHook = null;
    AppDataStore.debugHook = null;
    DataManager.persistChanges = true;
    DataManager.directoryProvider = originalProvider;
    StorageRecoveryRegistry.resetForTests();
    BackupManager.reset();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<List<String>> serviceEntries() async {
    final dir = Directory('${tempDir.path}/.drblackfit_tx');
    if (!await dir.exists()) return const [];
    return (await dir.list().toList())
        .map((e) => e.path.split(RegExp(r'[\\/]')).last)
        .toList();
  }

  Future<void> expectNoTxLeft() async {
    final names = await serviceEntries();
    expect(names.where((n) => n.startsWith('tx-')), isEmpty);
    expect(names.where((n) => n.startsWith('retired-')), isEmpty);
    expect(names.where((n) => n.startsWith('build-')), isEmpty);
  }

  Future<Map<String, List<int>>> jsonBytes() async {
    final result = <String, List<int>>{};
    for (final name in kKnownJsonFiles) {
      final f = File('${tempDir.path}/$name');
      if (await f.exists()) result[name] = await f.readAsBytes();
    }
    return result;
  }

  test('успешные все пять каскадов: tx/retired/build отсутствуют', () async {
    final store = await AppDataStore.createForTesting();

    // 1. deleteExercise.
    final exerciseId = await store.addExercise(
      ExerciseEntry(id: 0, name: 'TempEx', categoryId: 0),
    );
    await store.addWorkout(_workout(exerciseId));
    await store.addTrainingDay(
      TrainingDayEntry(
        id: 0,
        profileId: -1,
        name: 'Day',
        exercises: [
          PlannedExercise(
            id: 0,
            exerciseId: exerciseId,
            sets: 3,
            reps: 10,
            weight: 50,
          ),
        ],
      ),
    );
    await store.deleteExercise(exerciseId);
    expect(store.exercises.any((e) => e.id == exerciseId), isFalse);
    expect(store.workouts.any((w) => w.exerciseId == exerciseId), isFalse);
    expect(
      store.trainingDays.every(
        (d) => d.exercises.every((e) => e.exerciseId != exerciseId),
      ),
      isTrue,
    );
    await expectNoTxLeft();

    // 2. deleteCategory.
    final categoryId = await store.addCategory(
      CategoryEntry(id: 0, name: 'TempCat'),
    );
    final exInCat = await store.addExercise(
      ExerciseEntry(id: 0, name: 'CatEx', categoryId: categoryId),
    );
    await store.deleteCategory(categoryId);
    expect(store.categories.any((c) => c.id == categoryId), isFalse);
    expect(
      store.exercises.firstWhere((e) => e.id == exInCat).categoryId,
      0,
    );
    await expectNoTxLeft();

    // 3. deleteMeasurementCategory.
    final mcId = await store.addMeasurementCategory(
      MeasurementCategoryEntry(id: 0, name: 'TempMC'),
    );
    final measurementId = await store.addMeasurement(
      MeasurementEntry(
        id: 0,
        profileId: -1,
        categoryId: mcId,
        date: '2026-01-01',
        value: 10,
      ),
    );
    await store.deleteMeasurementCategory(mcId);
    expect(store.measurementCategories.any((c) => c.id == mcId), isFalse);
    expect(store.allMeasurements.any((m) => m.id == measurementId), isFalse);
    await expectNoTxLeft();

    // 4. deleteDayCategory.
    final dcId = await store.addDayCategory(
      DayCategoryEntry(id: 0, name: 'TempDC'),
    );
    final dayId = await store.addTrainingDay(
      TrainingDayEntry(
        id: 0,
        profileId: -1,
        name: 'CatDay',
        exercises: const [],
        categoryId: dcId,
        comment: 'keep',
      ),
    );
    await store.deleteDayCategory(dcId);
    expect(store.dayCategories.any((c) => c.id == dcId), isFalse);
    final day = store.trainingDays.firstWhere((d) => d.id == dayId);
    expect(day.categoryId, 0);
    expect(day.comment, 'keep');
    await expectNoTxLeft();

    // 5. deleteProfile (с app_state в транзакции).
    final profileId = await store.addProfile(
      ProfileEntry(id: 0, name: 'TempProfile'),
    );
    await store.addWorkout(_workout(
      store.exercises.first.id,
      profileId: profileId,
    ));
    await store.deleteProfile(profileId);
    expect(store.profiles.any((p) => p.id == profileId), isFalse);
    expect(store.allWorkouts.any((w) => w.profileId == profileId), isFalse);
    await expectNoTxLeft();
    expect(store.storageNeedsResync, isFalse);
  });

  test('сбой после части записей до COMMITTED: pre-image байты, reload, '
      'запись снова разрешена', () async {
    final store = await AppDataStore.createForTesting();
    final profileId = await store.addProfile(
      ProfileEntry(id: 0, name: 'Victim'),
    );
    await store.addWorkout(_workout(store.exercises.first.id));
    final before = await jsonBytes();
    final beforeProfileId = store.currentProfileId;

    await store.switchProfile(profileId);
    final beforeSwitchProfile = profileId;
    final beforeBytes2 = await jsonBytes();
    // Сбой записи app_state на этапе _saveAppState: temp-путь занят
    // каталогом. Удаляется текущий профиль → app_state пишется.
    await Directory('${tempDir.path}/$kAppStateFileName.tmp').create();

    await expectLater(
      store.deleteProfile(profileId),
      throwsA(isA<RepositoryIoException>()),
    );
    final afterBytes = await jsonBytes();
    for (final name in beforeBytes2.keys) {
      expect(afterBytes[name], beforeBytes2[name], reason: name);
    }
    expect(store.currentProfileId, beforeSwitchProfile);
    expect(store.profiles.any((p) => p.id == profileId), isTrue);
    expect(store.allWorkouts, isNotEmpty);
    expect(store.storageNeedsResync, isFalse);
    await expectNoTxLeft();

    await Directory('${tempDir.path}/$kAppStateFileName.tmp').delete();
    // После снятия сбоя операция проходит.
    await store.deleteProfile(profileId);
    expect(store.profiles.any((p) => p.id == profileId), isFalse);
    await expectNoTxLeft();
    // Неиспользованные переменные-снимки — sanity.
    expect(before, isNotEmpty);
    expect(beforeProfileId, greaterThan(0));
  });

  test('COMMITTED + retire failure: успех, барьер, backup отказывает, '
      'reloadAll дочищает', () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = await store.addExercise(
      ExerciseEntry(id: 0, name: 'RetireEx', categoryId: 0),
    );
    await store.addWorkout(_workout(exerciseId));

    var failedOnce = false;
    StorageTransaction.debugHook = (point, txDir) async {
      if (!failedOnce && point == 'before-retire') {
        failedOnce = true;
        throw const FileSystemException('retire boom');
      }
    };
    await store.deleteExercise(exerciseId);
    expect(store.exercises.any((e) => e.id == exerciseId), isFalse);
    // tx с COMMITTED остался, store сразу заблокирован.
    final names = await serviceEntries();
    expect(names.where((n) => n.startsWith('tx-')), hasLength(1));
    expect(store.storageNeedsResync, isTrue);
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isTrue);

    await expectLater(
      store.addWorkout(_workout(store.exercises.first.id)),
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

    var shareCalled = false;
    BackupManager.shareProvider = (params) async {
      shareCalled = true;
      return ShareResult('', ShareResultStatus.dismissed);
    };
    final backupResult = await BackupManager.backup();
    expect(backupResult, isNotNull);
    expect(BackupManager.isBackupCancelled(backupResult), isFalse);
    expect(shareCalled, isFalse);

    // reloadAll через recoverPending дочищает COMMITTED-tx, не откатывая
    // новые байты.
    await store.reloadAll();
    expect(store.storageNeedsResync, isFalse);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isFalse);
    await expectNoTxLeft();
    expect(store.exercises.any((e) => e.id == exerciseId), isFalse);
    await store.addWorkout(_workout(store.exercises.first.id));
  });

  test('неопределимый publish: ошибка, проверка prepared, барьер при tx; '
      'подтверждённое отсутствие — без барьера', () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;

    // Случай 1: publish-check бросает, tx нет → барьера нет, build мусор.
    var publishThrow = true;
    StorageTransaction.debugHook = (point, txDir) async {
      if (publishThrow && point == 'publish') {
        throw const FileSystemException('publish boom');
      }
      if (publishThrow && point == 'publish-check') {
        throw const FileSystemException('check boom');
      }
    };
    await expectLater(
      store.deleteExercise(exerciseId),
      throwsA(isA<RepositoryIoException>()),
    );
    expect(store.storageNeedsResync, isFalse);
    expect(store.exercises.any((e) => e.id == exerciseId), isTrue);
    // build-мусор не является prepared-барьером.
    expect(await StorageRecoveryRegistry.hasPreparedJournal(tempDir), isFalse);

    // Случай 2: неопределимость с появившимся tx-* → барьер.
    publishThrow = false;
    StorageTransaction.debugHook = null;
    await store.reloadAll(); // чистит build
    await expectNoTxLeft();

    var publishBroken = true;
    StorageTransaction.debugHook = (point, txDir) async {
      if (publishBroken && point == 'publish') {
        // Имитируем «tx появился, но мы не знаем»: создаём каталог tx и
        // роняем проверку.
        await Directory(
          '${tempDir.path}/.drblackfit_tx/tx-broken',
        ).create(recursive: true);
        throw const FileSystemException('publish boom');
      }
      if (publishBroken && point == 'publish-check') {
        throw const FileSystemException('check boom');
      }
    };
    await expectLater(
      store.deleteExercise(exerciseId),
      throwsA(isA<RepositoryIoException>()),
    );
    expect(store.storageNeedsResync, isTrue);
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isTrue);
    expect(await StorageRecoveryRegistry.hasPreparedJournal(tempDir), isTrue);
    expect(store.exercises.any((e) => e.id == exerciseId), isTrue);
  });

  test('reload failed после успешного отката: оба флага true, повторный '
      'reload успешен', () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = await store.addExercise(
      ExerciseEntry(id: 0, name: 'ReloadEx', categoryId: 0),
    );
    final pre = await jsonBytes();

    // Ломаем запись exercises.json (temp-путь занят каталогом), чтобы
    // body упал после журнального prepared, и ломаем initial reload
    // после успешного отката.
    await Directory('${tempDir.path}/$kExercisesFileName.tmp').create();
    var hookActive = true;
    AppDataStore.debugHook = (point) async {
      if (hookActive && point == 'reload:after-managers') {
        throw StateError('reload boom');
      }
    };
    await expectLater(
      store.deleteExercise(exerciseId),
      throwsA(isA<RepositoryIoException>()),
    );
    await Directory('${tempDir.path}/$kExercisesFileName.tmp').delete();
    expect(store.storageNeedsResync, isTrue);
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isTrue);
    // tx уже убран (rollback успешен).
    await expectNoTxLeft();
    // Диск — pre-image.
    final after = await jsonBytes();
    for (final name in pre.keys) {
      expect(after[name], pre[name], reason: name);
    }
    // Мутации и backup отказывают.
    await expectLater(
      store.addWorkout(_workout(store.exercises.first.id)),
      throwsA(isA<RepositoryIoException>()),
    );
    var shareCalled = false;
    BackupManager.shareProvider = (params) async {
      shareCalled = true;
      return ShareResult('', ShareResultStatus.dismissed);
    };
    expect(await BackupManager.backup(), isNotNull);
    expect(shareCalled, isFalse);

    hookActive = false;
    await store.reloadAll();
    expect(store.storageNeedsResync, isFalse);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isFalse);
    expect(store.exercises.any((e) => e.id == exerciseId), isTrue);
    await store.addWorkout(_workout(store.exercises.first.id));
  });

  test('main+pending карантинированного settings: rollback восстанавливает '
      'оба файла побайтово', () async {
    await File('${tempDir.path}/$kSettingsFileName')
        .writeAsString('not json', flush: true);
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    await expectLater(
      store.patchSettings(const SettingsPatch(age: 30)),
      throwsA(isA<PendingWriteExceptionVoid>()),
    );
    expect(store.hasAnyPendingRecovery, isTrue);
    await store.addProfile(ProfileEntry(id: 0, name: 'Second'));
    final mainFile = File('${tempDir.path}/$kSettingsFileName');
    final pendingFile = File(
      '${tempDir.path}/$kSettingsFileName.recovery-pending.json',
    );
    final mainBefore = await mainFile.readAsBytes();
    final pendingBefore = await pendingFile.readAsBytes();

    await Directory('${tempDir.path}/$kAppStateFileName.tmp').create();
    await expectLater(
      store.deleteProfile(store.currentProfileId),
      throwsA(isA<RepositoryIoException>()),
    );
    await Directory('${tempDir.path}/$kAppStateFileName.tmp').delete();

    expect(await mainFile.readAsBytes(), mainBefore);
    expect(await pendingFile.readAsBytes(), pendingBefore);
    expect(store.currentProfileId, 1);
    expect(store.settings?.age, 30);
    expect(store.profiles, hasLength(2));
    expect(store.exercises.any((e) => e.id == exerciseId), isTrue);
    expect(store.storageNeedsResync, isFalse);
    await expectNoTxLeft();
  });

  test('перезапуск с prepared tx без COMMITTED: recovery до populate '
      'восстанавливает pre-image, дефолты не создаются поверх', () async {
    final store = await AppDataStore.createForTesting();
    final beforeExercises = store.exercises.length;
    final exerciseId = store.exercises.first.id;

    StorageTransaction.debugHook = (point, txDir) async {
      if (point == 'body-returned') {
        throw StateError('simulated crash before COMMITTED');
      }
    };
    await expectLater(
      store.deleteExercise(exerciseId),
      throwsA(isA<StateError>()),
    );
    StorageTransaction.debugHook = null;
    expect(
      await StorageRecoveryRegistry.hasPreparedJournal(tempDir),
      isTrue,
    );
    expect(await StorageRecoveryRegistry.hasPreparedJournal(tempDir), isTrue);

    final restarted = await AppDataStore.createForTesting();
    expect(restarted.exercises.length, beforeExercises,
        reason: 'recovery до populate вернул pre-image');
    expect(restarted.exercises.any((e) => e.id == exerciseId), isTrue);
    expect(
      await StorageRecoveryRegistry.hasPreparedJournal(tempDir),
      isFalse,
    );
    expect(restarted.storageNeedsResync, isFalse);
    await expectNoTxLeft();
  });

  test('restore с другим app_state и старой schemaVersion: reloadAll берёт '
      'значения с диска и прогоняет миграции', () async {
    final store = await AppDataStore.createForTesting();
    final profile2 = await store.addProfile(ProfileEntry(id: 0, name: 'P2'));
    expect(store.currentProfileId, 1);
    expect(store.schemaVersion, AppState.currentSchemaVersion);

    final override = utf8.encode(jsonEncode([
      {'id': 1, 'currentProfileId': profile2, 'schemaVersion': 0},
    ]));
    // Валидный backup требует все 10 файлов: отсутствующие (свежий
    // store не создаёт workouts.json и т.п.) пишем пустым списком.
    final files = <String, List<int>>{};
    for (final name in kKnownJsonFiles) {
      final file = File('${tempDir.path}/$name');
      if (!await file.exists()) await file.writeAsString('[]');
      files[name] = name == kAppStateFileName
          ? override
          : await file.readAsBytes();
    }
    final archive = Archive();
    for (final e in files.entries) {
      archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
    }
    final zipPath = '${tempDir.path}/migrate_restore.zip';
    await File(zipPath).writeAsBytes(ZipEncoder().encode(archive));

    final exec = await StorageWriteGate.shared.run(
      (lease) => BackupManager.performRestoreLocked(
        store: store,
        appDocDir: Directory(store.storageDirectory!.path),
        zipPath: zipPath,
        archiveName: 'migrate_restore.zip',
        lease: lease,
      ),
    );
    expect(exec.outcome, RestoreOutcome.success, reason: exec.messages.map((m) => m.text).join('\n'));
    expect(store.currentProfileId, profile2);
    expect(store.schemaVersion, AppState.currentSchemaVersion);
    expect(store.profiles, hasLength(2));
  });

  test('import поверх диска с другим app_state/старой schemaVersion: '
      'reloadAll берёт значения с диска и мигрирует', () async {
    final store = await AppDataStore.createForTesting();
    final profile2 = await store.addProfile(ProfileEntry(id: 0, name: 'P2'));
    // Меняем app_state только на диске (память остаётся 1/current).
    await File('${tempDir.path}/$kAppStateFileName').writeAsString(
      jsonEncode([
        {'id': 1, 'currentProfileId': profile2, 'schemaVersion': 0},
      ]),
      flush: true,
    );
    expect(store.currentProfileId, 1);

    final importer = DataImporter(
      store: store,
      registry: SheetRegistry.standard(),
    );
    final bytes = await ZipCsvWriter().write(
      SheetPayload(sections: {
        'categories': [
          {'id': '0', 'name': 'Импорт', 'cardio': 'false'},
        ],
      }),
    );
    final result = await importer.applyImport(
      bytes,
      ExportFormat.zipCsv,
      deleteMissing: false,
    );
    expect(result.outcome, ImportOutcome.success);
    expect(store.currentProfileId, profile2);
    expect(store.schemaVersion, AppState.currentSchemaVersion);
    expect(store.categories.any((c) => c.name == 'Импорт'), isTrue);
  });

  // ========== rollback/reload при UTF-8 карантине (D3-каскад) ==========

  const utf8BadBytes = [0x5B, 0x7B, 0xFF, 0xFE, 0x7D, 0x5D];

  test('A: UTF-8 workouts (quarantined, empty) + rollback/reload сохраняет '
      'main и карантин', () async {
    var store = await AppDataStore.createForTesting();
    final victimId =
        await store.addProfile(ProfileEntry(id: 0, name: 'Victim'));
    await store.switchProfile(victimId);
    expect(store.currentProfileId, victimId);

    final workoutsFile = File('${tempDir.path}/$kWorkoutsFileName');
    await workoutsFile.writeAsBytes(utf8BadBytes, flush: true);
    store = await AppDataStore.createForTesting();
    expect(store.workouts, isEmpty);
    expect(store.currentProfileId, victimId);
    final before =
        store.corruptionCache!.firstWhere((i) => i.base == 'workouts');
    expect(before.wasQuarantined, isTrue);
    expect(before.mainQuarantined, isTrue);
    expect(before.corruptFiles, hasLength(1));
    expect(await workoutsFile.readAsBytes(), utf8BadBytes);

    final blocker = Directory('${tempDir.path}/$kAppStateFileName.tmp');
    await blocker.create();
    await expectLater(
      () => store.deleteProfile(victimId),
      throwsA(isA<RepositoryIoException>()),
    );
    await blocker.delete();

    expect(store.storageNeedsResync, isFalse);
    await expectNoTxLeft();
    expect(
      await StorageRecoveryRegistry.hasPreparedJournal(tempDir),
      isFalse,
    );
    expect(await workoutsFile.readAsBytes(), utf8BadBytes);
    expect(
      await File(
        '${tempDir.path}/$kWorkoutsFileName.recovery-pending.json',
      ).exists(),
      isFalse,
    );
    expect(store.profiles.any((p) => p.id == victimId), isTrue);
    final after =
        store.corruptionCache!.firstWhere((i) => i.base == 'workouts');
    expect(after.wasQuarantined, isTrue);
    expect(after.mainQuarantined, isTrue);
    expect(after.corruptFiles, hasLength(1));
    expect(store.allWorkouts, isEmpty);
  });

  test('B: UTF-8 workouts + заранее существующий valid pending: rollback '
      'возвращает pending побайтово (не отсутствие)', () async {
    var store = await AppDataStore.createForTesting();
    final victimId =
        await store.addProfile(ProfileEntry(id: 0, name: 'Victim'));
    await store.switchProfile(victimId);
    final exerciseId = store.exercises.first.id;
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-01-01',
      exerciseId: exerciseId,
      sets: 3,
      reps: 10,
      weight: 50,
      profileId: -1,
    ));
    final workoutsFile = File('${tempDir.path}/$kWorkoutsFileName');
    final pendingFile = File(
      '${tempDir.path}/$kWorkoutsFileName.recovery-pending.json',
    );
    final originalPendingBytes = await workoutsFile.readAsBytes();
    await pendingFile.writeAsBytes(originalPendingBytes, flush: true);
    await workoutsFile.writeAsBytes(utf8BadBytes, flush: true);

    store = await AppDataStore.createForTesting();
    expect(store.workouts, hasLength(1));
    expect(store.currentProfileId, victimId);
    final before =
        store.corruptionCache!.firstWhere((i) => i.base == 'workouts');
    expect(before.hasPending, isTrue);
    expect(before.wasQuarantined, isTrue);
    expect(before.mainQuarantined, isTrue);
    expect(before.corruptFiles, hasLength(1));
    final victimWorkoutId = store.workouts.single.id;

    final blocker = Directory('${tempDir.path}/$kAppStateFileName.tmp');
    await blocker.create();
    await expectLater(
      () => store.deleteProfile(victimId),
      throwsA(isA<RepositoryIoException>()),
    );

    // Blocker ещё стоит: rollback уже вернул main и исходный pending.
    expect(store.storageNeedsResync, isFalse);
    await expectNoTxLeft();
    expect(
      await StorageRecoveryRegistry.hasPreparedJournal(tempDir),
      isFalse,
    );
    expect(await workoutsFile.readAsBytes(), utf8BadBytes);
    expect(await pendingFile.exists(), isTrue);
    expect(await pendingFile.readAsBytes(), originalPendingBytes);
    expect(
      store.allWorkouts.map((w) => w.id),
      contains(victimWorkoutId),
    );
    expect(store.profiles.any((p) => p.id == victimId), isTrue);
    final after =
        store.corruptionCache!.firstWhere((i) => i.base == 'workouts');
    expect(after.wasQuarantined, isTrue);
    expect(after.mainQuarantined, isTrue);
    expect(after.corruptFiles, hasLength(1));

    await blocker.delete();

    // Pending уже есть → PendingWriteException нет, запись снова в pending.
    final newId = await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-01-02',
      exerciseId: exerciseId,
      sets: 3,
      reps: 10,
      weight: 50,
      profileId: -1,
    ));
    expect(newId, greaterThan(0));
    expect(store.allWorkouts.any((w) => w.id == newId), isTrue);
    expect(await workoutsFile.readAsBytes(), utf8BadBytes);
    final pendingAfter = await pendingFile.readAsBytes();
    expect(pendingAfter, isNot(originalPendingBytes));

    await store.reloadAll();
    expect(store.allWorkouts.any((w) => w.id == newId), isTrue);
    final afterReload =
        store.corruptionCache!.firstWhere((i) => i.base == 'workouts');
    expect(afterReload.wasQuarantined, isTrue);
    expect(afterReload.mainQuarantined, isTrue);
  });
}
