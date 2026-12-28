import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/repositories/corruption_monitor.dart';

/// Phase 3 (B3(c)): pending detection и `PendingWriteException`.
///
/// Карантин эмулируется **реальным I/O** во временном каталоге: битый
/// `workouts.json` / `settings.json` → `AppDataStore.init()` оставляет
/// менеджер в `_wasQuarantined = true`, и следующий `_saveData` пишет не
/// в main, а в `<base>.recovery-pending.json`. `persistChanges` в
/// pending-тестах **не выключается** — иначе pending не появится.
///
/// Покрывает:
///  - `PendingWriteException<int>` / `PendingWriteExceptionVoid` с
///    корректным `result`/`pendingBases` на переходе `false → true`;
///  - инкремент `corruptionVersion` **до** `notifyListeners`;
///  - падение listener'а не подавляет pending;
///  - H2: сбой I/O в `_refreshCorruptionInfoSilent` не выходит наружу и
///    не подменяет `PendingWriteException`.
/// DataManager, у которого список карантинов падает IO-ошибкой.
class _ThrowingListManager extends DataManager<WorkoutEntry> {
  _ThrowingListManager() : super('workouts.json', WorkoutEntry.fromMap);

  @override
  Future<List<CorruptFile>> listCorruptFiles() async {
    throw const FileSystemException('boom');
  }
}

/// Settings-менеджер, поднимающий pending на первой записи (как widget
/// double), но без диска (`persistChanges=false`).
class _PendingSettingsManager extends DataManager<SettingsEntry> {
  _PendingSettingsManager()
      : super('settings.json', SettingsEntry.fromMap, isReferenceTable: true);

  bool _pending = false;

  @override
  bool get hasPendingRecovery => _pending;

  @override
  Future<List<CorruptFile>> listCorruptFiles() async => const [];

  @override
  Future<int> performAddEntry(SettingsEntry entry, StorageLease lease) {
    _pending = true;
    return super.performAddEntry(entry, lease);
  }

  @override
  Future<void> performUpdateEntry(
    int id,
    SettingsEntry entry,
    StorageLease lease,
  ) {
    _pending = true;
    return super.performUpdateEntry(id, entry, lease);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Future<Directory> Function() originalDirectoryProvider;

  setUp(() async {
    originalDirectoryProvider = DataManager.directoryProvider;
    DataManager.saveDataCallCount = 0;
    AppDataStore.debugHook = null;
    DataManager.persistChanges = true;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_pending_');
    DataManager.directoryProvider = () async => tempDir;
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    AppDataStore.debugHook = null;
    DataManager.directoryProvider = originalDirectoryProvider;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// Активный профиль id=1 + актуальная схема: `init()` не создаёт
  /// дефолтный профиль и не гоняет миграции (лишние записи на диск в
  /// тестах про pending не нужны).
  const validBase = {
    'app_state.json': '[{"id":1,"currentProfileId":1,"schemaVersion":1}]',
    'profiles.json': '[{"id":1,"name":"A","iconPath":null}]',
  };

  /// Записывает `preFiles` в tempDir и инициализирует store (как в
  /// `app_data_store_test.dart`).
  Future<AppDataStore> bootstrap({
    Map<String, String> preFiles = const {},
  }) async {
    for (final entry in preFiles.entries) {
      await File('${tempDir.path}/${entry.key}')
          .writeAsString(entry.value);
    }
    return AppDataStore.createForTesting();
  }

  /// Store с битым `workouts.json` (карантин workouts) и живым профилем.
  Future<AppDataStore> quarantinedWorkouts() => bootstrap(preFiles: {
        ...validBase,
        'workouts.json': 'not json',
      });

  /// Store с битым `settings.json` (карантин settings).
  Future<AppDataStore> quarantinedSettings() => bootstrap(preFiles: {
        ...validBase,
        'settings.json': 'not json',
      });

  WorkoutEntry workout({String date = '2026-11-04'}) => WorkoutEntry(
        id: 0,
        date: date,
        exerciseId: 1,
        sets: 3,
        reps: 10,
        weight: 50.0,
      );

  group('addWorkout при карантине workouts', () {
    test('бросает PendingWriteException<int> с result и pendingBases',
        () async {
      final store = await quarantinedWorkouts();
      expect(store.currentProfileId, 1);
      expect(store.hasAnyPendingRecovery, isFalse);

      await expectLater(
        () => store.addWorkout(workout()),
        throwsA(
          isA<PendingWriteException<int>>()
              .having((e) => e.result, 'result', greaterThan(0))
              .having(
                (e) => e.pendingBases,
                'pendingBases',
                equals(['workouts.json']),
              ),
        ),
      );

      expect(store.hasAnyPendingRecovery, isTrue,
          reason: 'pending-файл создан, хоть исключение и брошено');
      // `_mutate` обновил corruption-кэш до notify — баннер в UI уже
      // видит pending.
      final cache = store.corruptionCache;
      expect(cache, isNotNull);
      final info = cache!.single;
      expect(info.base, 'workouts');
      expect(info.hasPending, isTrue);
      expect(info.wasQuarantined, isTrue);
    });

    test('повторная запись при уже существующем pending не бросает '
        '(только переход false → true)', () async {
      final store = await quarantinedWorkouts();

      await expectLater(
        () => store.addWorkout(workout()),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(store.hasAnyPendingRecovery, isTrue);

      // Второй write: pending уже был — это не новый переход, warning
      // повторно не показывается, метод возвращает результат.
      final id = await store.addWorkout(workout(date: '2026-11-05'));
      expect(id, greaterThan(0));
      expect(store.hasAnyPendingRecovery, isTrue);
    });
  });

  group('corruptionVersion и notifyListeners', () {
    test('corruptionVersion инкрементится ДО notifyListeners', () async {
      final store = await quarantinedWorkouts();
      final before = store.corruptionVersion;

      final versionsAtNotify = <int>[];
      // Версия, при которой слушатель уже видит pending в кэше: это
      // уведомление из pending-ветки `_mutate`, после
      // `_refreshCorruptionInfoSilent`.
      final versionsWithPendingInCache = <int>[];
      store.addListener(() {
        versionsAtNotify.add(store.corruptionVersion);
        final cache = store.corruptionCache;
        if (cache != null &&
            cache.any((i) => i.base == 'workouts' && i.hasPending)) {
          versionsWithPendingInCache.add(store.corruptionVersion);
        }
      });

      await expectLater(
        () => store.addWorkout(workout()),
        throwsA(isA<PendingWriteException<int>>()),
      );

      expect(versionsAtNotify, isNotEmpty,
          reason: 'pending-переход обязан уведомить слушателей');
      expect(versionsAtNotify.last, greaterThan(before),
          reason: 'к моменту последнего notify версия уже инкрементирована');
      expect(versionsWithPendingInCache, isNotEmpty,
          reason: 'кэш карантинов пересобран до notify');
      expect(versionsWithPendingInCache.last, greaterThan(before),
          reason: 'pending виден слушателю только после инкремента версии');
    });

    test('исключение в listener не подавляет PendingWriteException',
        () async {
      final store = await quarantinedWorkouts();
      store.addListener(() => throw StateError('bad listener'));

      await expectLater(
        () => store.addWorkout(workout()),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(store.hasAnyPendingRecovery, isTrue,
          reason: 'запись уже состоялась — падение виджета её не отменяет');
    });
  });

  group('PendingWriteExceptionVoid', () {
    test('patchSettings при карантине settings — pendingBases корректен',
        () async {
      final store = await quarantinedSettings();
      expect(store.hasAnyPendingRecovery, isFalse);

      await expectLater(
        () => store.patchSettings(const SettingsPatch(age: 30)),
        throwsA(
          isA<PendingWriteExceptionVoid>().having(
            (e) => e.pendingBases,
            'pendingBases',
            equals(['settings.json']),
          ),
        ),
      );

      expect(store.hasAnyPendingRecovery, isTrue);
    });

    test('markLongPressSeen (requireProfile: true) ловит pending', () async {
      final store = await quarantinedSettings();

      await expectLater(
        () => store.markLongPressSeen(),
        throwsA(
          isA<PendingWriteExceptionVoid>().having(
            (e) => e.pendingBases,
            'pendingBases',
            equals(['settings.json']),
          ),
        ),
      );

      expect(store.hasAnyPendingRecovery, isTrue);
    });

    test('updateWorkoutsBatch ловит pending, когда записи загружены из main',
        () async {
      // main валиден, pending не читается: `_loadData` переименовывает
      // его в `.corrupt-`, `_hasPendingRecovery = false`, но менеджер
      // остаётся `_wasQuarantined = true`. Следующий save → pending
      // (переход false → true), при этом записи есть в памяти —
      // `updateAll` реально пишет файл.
      final store = await bootstrap(preFiles: {
        ...validBase,
        'workouts.json': '[{"id":1,"profileId":1,"date":"2026-11-03",'
            '"exerciseId":1,"sets":3,"reps":10,"weight":50.0,'
            '"calories":0.0,"isExtra":false,"isExec":false,"order":1,'
            '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]',
        'workouts.json.recovery-pending.json': 'not json',
      });
      expect(store.workouts, hasLength(1));
      expect(store.hasAnyPendingRecovery, isFalse);

      await expectLater(
        () => store.updateWorkoutsBatch({
          1: WorkoutEntry(
            id: 1,
            date: '2026-11-03',
            exerciseId: 1,
            sets: 4,
            reps: 8,
            weight: 60.0,
            order: 1,
          ),
        }),
        throwsA(
          isA<PendingWriteExceptionVoid>().having(
            (e) => e.pendingBases,
            'pendingBases',
            equals(['workouts.json']),
          ),
        ),
      );

      expect(store.hasAnyPendingRecovery, isTrue);
      expect(store.workouts.single.sets, 4,
          reason: 'изменение в памяти применилось до pending-записи');
    });
  });

  // ==================== H2: silent refresh не пробрасывает ====================

  group('H2: _refreshCorruptionInfoSilent глотает IO-ошибки', () {
    test('_mutate доходит до PendingWriteException, а не падает на refresh',
        () async {
      final store = await quarantinedWorkouts();

      var deleted = false;
      Object? deleteError;
      store.addListener(() {
        // `refreshWorkouts()` уже записал pending и уведомил. Удаляем
        // каталог, чтобы последующий `_refreshCorruptionInfoSilent()`
        // упал на `listCorruptFiles()` (`Directory.list` на удалённом
        // каталоге бросает PathNotFoundException). До фикса H2 эта
        // ошибка вылетала из `_mutate` вместо PendingWriteException.
        if (deleted || !store.hasAnyPendingRecovery) return;
        deleted = true;
        try {
          tempDir.deleteSync(recursive: true);
        } catch (e) {
          deleteError = e;
        }
      });

      await expectLater(
        () => store.addWorkout(workout()),
        throwsA(isA<PendingWriteException<int>>()),
      );

      expect(deleteError, isNull);
      expect(deleted, isTrue);
      expect(await tempDir.exists(), isFalse,
          reason: 'каталог действительно удалён — refresh обязан был упасть');
    });

    test('refreshSilent глотает IO-ошибку listCorruptFiles', () async {
      // С init под lease уведомления доставляются post-release, поэтому
      // удалить каталог «между load и refresh» из listener'а больше
      // нельзя. H2 проверяем напрямую на CorruptionMonitor: IO-ошибка
      // refresh не выходит наружу и кэш остаётся несобранным.
      final monitor = CorruptionMonitor(
        managersByBase: () => {'workouts': _ThrowingListManager()},
        reloadAll: ({StorageLease? lease}) async {},
        notifyListeners: ({StorageLease? lease}) {},
      );
      await expectLater(monitor.refreshSilent(), completes);
      expect(monitor.cache, isNull);
    });

    test('_mutate: IO-ошибка refresh не маскирует PendingWriteExceptionVoid',
        () async {
      DataManager.persistChanges = false;
      final settings = _PendingSettingsManager();
      final store = AppDataStore.withManagers(
        exerciseManager: DataManager<ExerciseEntry>(
          'exercises.json',
          ExerciseEntry.fromMap,
        ),
        categoryManager: DataManager<CategoryEntry>(
          'categories.json',
          CategoryEntry.fromMap,
        ),
        trainingDayManager: DataManager<TrainingDayEntry>(
          'trainingday.json',
          TrainingDayEntry.fromMap,
        ),
        workoutManager: _ThrowingListManager(),
        settingsManager: settings,
        measurementCategoryManager: DataManager<MeasurementCategoryEntry>(
          'measurement_categories.json',
          MeasurementCategoryEntry.fromMap,
        ),
        measurementManager: DataManager<MeasurementEntry>(
          'measurements.json',
          MeasurementEntry.fromMap,
        ),
        dayCategoryManager: DataManager<DayCategoryEntry>(
          'day_categories.json',
          DayCategoryEntry.fromMap,
        ),
        profileManager: DataManager<ProfileEntry>(
          'profiles.json',
          ProfileEntry.fromMap,
        ),
        appStateManager: DataManager<AppState>(
          'app_state.json',
          AppState.fromMap,
        ),
        initialProfileId: 1,
      );
      var notified = 0;
      store.addListener(() => notified++);

      await expectLater(
        store.patchSettings(const SettingsPatch(age: 30)),
        throwsA(isA<PendingWriteExceptionVoid>()),
      );
      // Refresh упал на listCorruptFiles (workouts) — проглочен; кэш не
      // собран, уведомление всё равно доставлено post-release.
      expect(store.corruptionCache, isNull);
      expect(notified, 2,
          reason: 'refreshSettings + pending-branch: оба notify доставлены');
      expect(store.settings?.age, 30);
    });

    test('init: IO-ошибка refresh перед финальным silent-refresh проглочена',
        () async {
      DataManager.persistChanges = false;
      AppDataStore.debugHook = (point) async {
        if (point == 'init:before-refresh') {
          await tempDir.delete(recursive: true);
        }
      };
      final store = await AppDataStore.createForTesting();
      expect(await tempDir.exists(), isFalse);
      expect(store.corruptionCache, isNull,
          reason: 'refresh упал на удалённом каталоге, исключение проглочено');
      expect(store.profiles, isNotEmpty);
      expect(store.currentProfileId, greaterThan(0));
    });
  });
}
