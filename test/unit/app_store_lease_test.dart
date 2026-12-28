import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/day_category_entry.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/measurement_category_entry.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/storage_recovery_registry.dart';
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

class _ThrowingDeleteProfileManager extends DataManager<ProfileEntry> {
  _ThrowingDeleteProfileManager()
      : super(kProfilesFileName, ProfileEntry.fromMap);

  @override
  Future<void> performDeleteEntry(int id, StorageLease lease) async {
    await super.performDeleteEntry(id, lease);
    throw StateError('boom');
  }
}

WorkoutEntry _workout(int exerciseId, {String date = '2026-01-01'}) =>
    WorkoutEntry(
      id: 0,
      date: date,
      exerciseId: exerciseId,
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
    tempDir = await Directory.systemTemp.createTemp('drblackfit_lease_');
    DataManager.directoryProvider = () async => tempDir;
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    DataManager.directoryProvider = originalProvider;
    StorageRecoveryRegistry.resetForTests();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('Future.wait множества мутаций: нет потерь, файл валиден, tmp нет',
      () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    final ids = await Future.wait([
      for (var i = 0; i < 10; i++)
        store.addWorkout(_workout(exerciseId)),
      store.patchSettings(const SettingsPatch(age: 31)),
      store.addTrainingDay(TrainingDayEntry(
        id: 0,
        profileId: -1,
        name: 'Day',
        exercises: const [],
      )),
    ]);
    expect(ids.take(10).cast<int>().toSet().length, 10);
    expect(store.workouts.length, 10);
    expect(store.trainingDays.length, 1);
    final raw = await File(
      '${tempDir.path}/$kWorkoutsFileName',
    ).readAsString();
    expect((jsonDecode(raw) as List).length, 10);
    expect(
      await File('${tempDir.path}/$kWorkoutsFileName.tmp').exists(),
      isFalse,
    );
  });

  test('два patchSettings без ожидания: оба непересекающихся изменения',
      () async {
    final store = await AppDataStore.createForTesting();
    final a = store.patchSettings(const SettingsPatch(age: 30));
    final b = store.patchSettings(const SettingsPatch(defaultSets: 5));
    await Future.wait([a, b]);
    expect(store.settings!.age, 30);
    expect(store.settings!.defaultSets, 5);
  });

  test('deleteExercise + addWorkout: при сбое каскада память и файлы откатаны',
      () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    await store.addWorkout(_workout(exerciseId));
    final beforeExercises = await File(
      '${tempDir.path}/$kExercisesFileName',
    ).readAsString();
    final beforeWorkouts = await File(
      '${tempDir.path}/$kWorkoutsFileName',
    ).readAsString();

    // Ломаем запись workouts.json: temp-путь занят каталогом.
    await Directory('${tempDir.path}/$kWorkoutsFileName.tmp').create();
    await expectLater(
      store.deleteExercise(exerciseId),
      throwsA(isA<RepositoryIoException>()),
    );
    expect(store.exercises.any((e) => e.id == exerciseId), isTrue);
    expect(store.workouts, hasLength(1));
    await Directory('${tempDir.path}/$kWorkoutsFileName.tmp').delete();

    // rollback мог не записать workouts (ошибка диска) — но память
    // восстановлена; диск мог остаться частичным. Удаляем tx-барьер
    // успешным reloadAll перед проверкой байтов.
    await expectLater(store.reloadAll(), completes);
    expect(store.workouts, hasLength(1));
    expect(store.exercises.any((e) => e.id == exerciseId), isTrue);
    expect(
      await File('${tempDir.path}/$kWorkoutsFileName').readAsString(),
      beforeWorkouts,
    );
    expect(
      await File('${tempDir.path}/$kExercisesFileName').readAsString(),
      beforeExercises,
    );
  });

  test('реальная ошибка операции освобождает очередь', () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    await Directory('${tempDir.path}/$kWorkoutsFileName.tmp').create();
    await expectLater(
      store.addWorkout(_workout(exerciseId)),
      throwsA(isA<RepositoryIoException>()),
    );
    await Directory('${tempDir.path}/$kWorkoutsFileName.tmp').delete();
    expect(await store.addWorkout(_workout(exerciseId)), isPositive);
    expect(store.workouts, hasLength(1));
  });

  test('ошибка listener не ломает мутацию и не блокирует очередь', () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    var calls = 0;
    store.addListener(() {
      calls++;
      throw StateError('listener boom');
    });
    expect(await store.addWorkout(_workout(exerciseId)), 1);
    expect(store.workouts, hasLength(1));
    expect(calls, 1);
    expect(
      await store.addWorkout(_workout(exerciseId, date: '2026-02-02')),
      2,
    );
    expect(calls, 2);
  });

  test('PendingWriteException: notify доставлен после lease, очередь свободна',
      () async {
    await File('${tempDir.path}/$kWorkoutsFileName')
        .writeAsString('not json', flush: true);
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    var calls = 0;
    store.addListener(() => calls++);
    await expectLater(
      store.addWorkout(_workout(exerciseId)),
      throwsA(isA<PendingWriteException<int>>()),
    );
    expect(calls, greaterThanOrEqualTo(1),
        reason: 'уведомления pending-ветки не потеряны');
    expect(store.hasAnyPendingRecovery, isTrue);
    final secondId = await store.addWorkout(
      _workout(exerciseId, date: '2026-02-02'),
    );
    expect(secondId, isPositive);
    expect(store.workouts, hasLength(2));
  });

  test('guard барьера отдельно от canMutate: карантин профиля без барьера',
      () async {
    await File('${tempDir.path}/$kProfilesFileName')
        .writeAsString('not json', flush: true);
    final store = await AppDataStore.createForTesting();
    expect(store.canMutate, isFalse);
    final exerciseId = store.exercises.first.id;
    await expectLater(
      store.addWorkout(_workout(exerciseId)),
      throwsA(isA<RepositoryQuarantinedException>()),
      reason: 'без барьера — прежняя профильная/карантинная ошибка',
    );
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    StorageRecoveryRegistry.setCacheNeedsResync(key, true);
    expect(store.canMutateReference, isFalse);
    await expectLater(
      store.addWorkout(_workout(exerciseId)),
      throwsA(
        isA<RepositoryIoException>()
            .having((e) => e.fileName, 'fileName', '.drblackfit_tx')
            .having(
              (e) => e.operation,
              'operation',
              'transaction-recovery',
            ),
      ),
      reason: 'при барьере guard срабатывает до _ensureProfileAvailable',
    );
    StorageRecoveryRegistry.setCacheNeedsResync(key, false);
  });

  test('init при заранее стоящем cache-барьере с resync-владельцем', () async {
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    StorageRecoveryRegistry.setCacheNeedsResync(key, true);
    final store = await AppDataStore.createForTesting();
    expect(store.storageNeedsResync, isFalse);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isFalse);
    expect(store.profiles, isNotEmpty);
    await store.addWorkout(_workout(store.exercises.first.id));
    expect(store.workouts, hasLength(1));
  });

  test('listener под мутацией: unawaited-запись встаёт в очередь и видит итог',
      () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    var calls = 0;
    Future<int>? inner;
    store.addListener(() {
      calls++;
      inner ??= store.addWorkout(_workout(exerciseId, date: '2026-02-02'));
    });
    await store.addWorkout(_workout(exerciseId));
    expect(calls, 1);
    expect(inner, isNotNull);
    final innerId = await inner!;
    expect(innerId, 2);
    expect(store.workouts, hasLength(2));
  });

  test('внешний lease reloadAll: уведомление после закрытия, запись в очередь',
      () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    var calls = 0;
    Future<int>? inner;
    store.addListener(() {
      calls++;
      inner ??= store.addWorkout(_workout(exerciseId));
    });
    await StorageWriteGate.shared.run((lease) async {
      await store.reloadAll(lease: lease);
      expect(calls, 0, reason: 'listener не вызывается под активным lease');
    });
    expect(calls, 1);
    await inner!;
    expect(store.workouts, hasLength(1));
  });

  test('ошибка recovery под внешним lease: notify после закрытия lease',
      () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    var calls = 0;
    Future<int>? inner;
    store.addListener(() {
      calls++;
      inner ??= store.addWorkout(_workout(exerciseId));
    });
    await StorageWriteGate.shared.run((lease) async {
      final result = await store.applyRecovery(
        'workouts',
        File('${tempDir.path}/workouts.corrupt-x.json'),
        const [],
        lease: lease,
      );
      expect(result.success, isFalse);
      expect(calls, 0);
    });
    expect(calls, 1);
    await inner!;
    expect(store.workouts, hasLength(1));
  });

  test('refreshCorruptionInfo(lease:) уведомляет после закрытия lease',
      () async {
    final store = await AppDataStore.createForTesting();
    var calls = 0;
    store.addListener(() => calls++);
    await StorageWriteGate.shared.run((lease) async {
      await store.refreshCorruptionInfo(lease: lease);
      expect(calls, 0);
    });
    expect(calls, 1);
  });

  test('lease-aware fallback каскада: реальные DataManager persistChanges=false',
      () async {
    DataManager.persistChanges = false;
    final profileManager = _ThrowingDeleteProfileManager();
    final workouts = DataManager<WorkoutEntry>(
      kWorkoutsFileName,
      WorkoutEntry.fromMap,
    );
    final exercises = DataManager<ExerciseEntry>(
      kExercisesFileName,
      ExerciseEntry.fromMap,
    );
    final categories = DataManager<CategoryEntry>(
      kCategoriesFileName,
      CategoryEntry.fromMap,
    );
    final trainingDays = DataManager<TrainingDayEntry>(
      kTrainingDayFileName,
      TrainingDayEntry.fromMap,
    );
    final settings = DataManager<SettingsEntry>(
      kSettingsFileName,
      SettingsEntry.fromMap,
    );
    final measurementCategories = DataManager<MeasurementCategoryEntry>(
      kMeasurementCategoriesFileName,
      MeasurementCategoryEntry.fromMap,
    );
    final measurements = DataManager<MeasurementEntry>(
      kMeasurementsFileName,
      MeasurementEntry.fromMap,
    );
    final dayCategories = DataManager<DayCategoryEntry>(
      kDayCategoriesFileName,
      DayCategoryEntry.fromMap,
    );
    final appState = DataManager<AppState>(
      kAppStateFileName,
      AppState.fromMap,
    );
    await profileManager.insertEntry(ProfileEntry(id: 1, name: 'A'));
    await profileManager.insertEntry(ProfileEntry(id: 2, name: 'B'));
    await appState.insertEntry(
      AppState(id: 1, currentProfileId: 1, schemaVersion: 1),
    );
    final store = AppDataStore.withManagers(
      exerciseManager: exercises,
      categoryManager: categories,
      trainingDayManager: trainingDays,
      workoutManager: workouts,
      settingsManager: settings,
      measurementCategoryManager: measurementCategories,
      measurementManager: measurements,
      dayCategoryManager: dayCategories,
      profileManager: profileManager,
      appStateManager: appState,
      initialProfileId: 1,
    );

    // withManagers не заполняет кэш из менеджеров: добавляем профиль
    // через store, чтобы _profiles содержал >1 записи.
    final extraId = await store.addProfile(ProfileEntry(id: 0, name: 'C'));
    expect(extraId, 3);
    await expectLater(
      store.deleteProfile(extraId),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', 'boom'),
      ),
    );
    expect(profileManager.getAllEntries().map((p) => p.id), [1, 2, 3]);
    expect(store.profiles.map((p) => p.id), [1, 2, 3]);
    expect(store.canMutate, isTrue);
  });

  test('канонический storageDirectory и withManagers — in-memory', () async {
    final store = await AppDataStore.createForTesting();
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    expect(store.storageDirectory, isNotNull);
    expect(
      await StorageRecoveryRegistry.canonicalize(store.storageDirectory!),
      key,
    );
    final before = store.storageDirectory!.path;
    await store.reloadAll();
    expect(store.storageDirectory!.path, before);

    DataManager.persistChanges = false;
    final profileManager = DataManager<ProfileEntry>(
      kProfilesFileName,
      ProfileEntry.fromMap,
    );
    await profileManager.insertEntry(ProfileEntry(id: 1, name: 'A'));
    final store2 = AppDataStore.withManagers(
      exerciseManager: DataManager<ExerciseEntry>(
        kExercisesFileName,
        ExerciseEntry.fromMap,
      ),
      categoryManager: DataManager<CategoryEntry>(
        kCategoriesFileName,
        CategoryEntry.fromMap,
      ),
      trainingDayManager: DataManager<TrainingDayEntry>(
        kTrainingDayFileName,
        TrainingDayEntry.fromMap,
      ),
      workoutManager: DataManager<WorkoutEntry>(
        kWorkoutsFileName,
        WorkoutEntry.fromMap,
      ),
      settingsManager: DataManager<SettingsEntry>(
        kSettingsFileName,
        SettingsEntry.fromMap,
      ),
      measurementCategoryManager: DataManager<MeasurementCategoryEntry>(
        kMeasurementCategoriesFileName,
        MeasurementCategoryEntry.fromMap,
      ),
      measurementManager: DataManager<MeasurementEntry>(
        kMeasurementsFileName,
        MeasurementEntry.fromMap,
      ),
      dayCategoryManager: DataManager<DayCategoryEntry>(
        kDayCategoriesFileName,
        DayCategoryEntry.fromMap,
      ),
      profileManager: profileManager,
      appStateManager: DataManager<AppState>(
        kAppStateFileName,
        AppState.fromMap,
      ),
      initialProfileId: 1,
    );
    expect(store2.storageDirectory, isNull);
    expect(store2.storageNeedsResync, isFalse);
    // Заранее выставленный cache-флаг для каталога не влияет на
    // withManagers (registry не опрашивается).
    StorageRecoveryRegistry.setCacheNeedsResync(key, true);
    // store2 без exercises: addWorkout с exerciseId 1 всё равно пройдёт
    // как fallback-мутация in-memory.
    await store2.addWorkout(_workout(1));
    expect(store2.workouts, hasLength(1));
  });
}
