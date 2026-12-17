import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/data_manager.dart';
import '../data/exercise_entry.dart';
import '../data/category_entry.dart';
import '../data/training_day_entry.dart';
import '../data/workout_entry.dart';
import '../data/settings_entry.dart';
import '../data/settings_patch.dart';
import '../data/tree_font_sizes.dart';
import '../data/measurement_category_entry.dart';
import '../data/measurement_entry.dart';
import '../data/day_category_entry.dart';
import '../data/profile_entry.dart';
import '../data/app_state.dart';
import '../utils/icon_picker.dart';
import '../constants.dart';

import 'package:intl/intl.dart';

import '../data/entity_repository.dart';
import '../data/repository_exceptions.dart';
import '../utils/corruption_recovery.dart';
import '../utils/iterable_lookup.dart';
import 'corruption_monitor.dart';
import 'multi_manager_transaction.dart';

export 'corruption_monitor.dart'
    show CorruptionInfo, SkippedRecordsInfo, OrphanReport;

class AppDataStore extends ChangeNotifier {
  static final AppDataStore _instance = AppDataStore._internal();
  factory AppDataStore() => _instance;

  AppDataStore._internal() {
    _initCorruptionMonitor();
  }

  void _initCorruptionMonitor() {
    _corruption = CorruptionMonitor(
      managersByBase: () => _managersByBase,
      reloadAll: reloadAll,
      notifyListeners: _notifyListenersSafely,
    );
  }

  /// Фабрика для тестов: создаёт независимый экземпляр (не singleton)
  /// и выполняет полный цикл инициализации.
  @visibleForTesting
  static Future<AppDataStore> createForTesting() async {
    final store = AppDataStore._internal();
    await store.init();
    return store;
  }

  late EntityRepository<ExerciseEntry> _exerciseManager;
  late EntityRepository<CategoryEntry> _categoryManager;
  late EntityRepository<TrainingDayEntry> _trainingDayManager;
  late EntityRepository<WorkoutEntry> _workoutManager;
  late EntityRepository<SettingsEntry> _settingsManager;
  late EntityRepository<MeasurementCategoryEntry> _measurementCategoryManager;
  late EntityRepository<MeasurementEntry> _measurementManager;
  late EntityRepository<DayCategoryEntry> _dayCategoryManager;
  late EntityRepository<ProfileEntry> _profileManager;
  late EntityRepository<AppState> _appStateManager;

  late final CorruptionMonitor _corruption;

  /// `base` → менеджер для карантинов/recovery (только `kCorruptionBases`;
  /// `app_state` не входит — у него спец-режим без pending).
  late Map<String, EntityRepository> _managersByBase;

  // Полные списки (все профили). Фильтрация — в геттерах.
  List<ExerciseEntry> _exercises = [];
  List<CategoryEntry> _categories = [];
  List<TrainingDayEntry> _trainingDays = [];
  List<WorkoutEntry> _workouts = [];
  Map<int, SettingsEntry> _settingsByProfile = {};
  List<MeasurementCategoryEntry> _measurementCategories = [];
  List<MeasurementEntry> _measurements = [];
  List<DayCategoryEntry> _dayCategories = [];
  List<ProfileEntry> _profiles = [];
  int _currentProfileId = 0;
  int _schemaVersion = 0;
  String? _lastOrphanNoticeKey;

  // Счётчики версий: инкрементируются в каждом refresh*, чтобы экраны
  // могли пропустить пересчёт производных структур, если релевантные
  // данные не менялись (см. Progress-экраны).
  int _workoutsVersion = 0;
  int _exercisesVersion = 0;
  int _categoriesVersion = 0;
  int _trainingDaysVersion = 0;
  int _measurementsVersion = 0;
  int _measurementCategoriesVersion = 0;
  int _dayCategoriesVersion = 0;
  int _settingsVersion = 0;
  int _profilesVersion = 0;

  int get workoutsVersion => _workoutsVersion;
  int get exercisesVersion => _exercisesVersion;
  int get categoriesVersion => _categoriesVersion;
  int get trainingDaysVersion => _trainingDaysVersion;
  int get measurementsVersion => _measurementsVersion;
  int get measurementCategoriesVersion => _measurementCategoriesVersion;
  int get dayCategoriesVersion => _dayCategoriesVersion;
  int get settingsVersion => _settingsVersion;
  int get profilesVersion => _profilesVersion;
  int get corruptionVersion => _corruption.version;

  /// Кэш сводки по карантинам (владелец — `CorruptionMonitor`).
  /// `null` — refresh ещё не вызывался (до первого `init`).
  List<CorruptionInfo>? get corruptionCache => _corruption.cache;

  /// Сводка «часть записей не прочитана» по base'ам; пересобирается
  /// вместе с кэшем карантинов в `CorruptionMonitor.refresh`.
  List<SkippedRecordsInfo> get skippedRecords => _corruption.skipped;

  /// Отчёт об orphan-ссылках, ещё не показанный пользователю.
  OrphanReport? get pendingOrphanNotice => _corruption.orphanNotice;

  /// Помечает отчёт показанным (без notify). Идентичный отчёт не
  /// воскрешается следующим reloadAll; изменившиеся counts — покажутся.
  void acknowledgeOrphanNotice() {
    _corruption.acknowledgeOrphanNotice();
  }

  int get totalSkippedRecords => _corruption.totalSkippedRecords;

  bool get hasSkippedRecords => _corruption.hasSkippedRecords;

  /// `true`, если хотя бы у одного base есть pending. Опрашивает
  /// менеджеры напрямую (кэш может быть устаревшим).
  bool get hasAnyPendingRecovery => _corruption.hasAnyPendingRecovery;

  /// `true`, если можно выполнять mutating-операции, затрагивающие
  /// данные активного профиля: `profiles.json` не в карантине и
  /// активный профиль выбран/загружен.
  ///
  /// UI использует это для disabled-состояния кнопок. Та же проверка
  /// дублируется в `_ensureProfileAvailable`: гонка между `canMutate`
  /// и вызовом метода не должна приводить к записи с невалидным FK.
  bool get canMutate =>
      !_isQuarantined(_profileManager) && _currentProfileId > 0;

  /// `true`, если можно менять reference-таблицы (упражнения, категории
  /// упражнений/дней/измерений, профили). Не зависит от
  /// `_currentProfileId`: справочники общие для всех профилей.
  bool get canMutateReference => true;

  /// Есть ли пользовательское состояние, которое `restore` может
  /// затереть.
  ///
  /// `false` — «свежая установка»: дефолтный профиль (имя
  /// `kDefaultProfileName`, без иконки), дефолтные категории/
  /// упражнения/категории измерений с **дефолтной** привязкой
  /// упражнений к категориям (`defaultExerciseCategoryMap`), без
  /// настроек, журнала, измерений, дней и day-категорий.
  ///
  /// Используется `BackupManager.restore` как `hadData`: при `false`
  /// допускается restore без авто-бэкапа (терять нечего), при `true` —
  /// restore блокируется, если авто-бэкап не создался. Предикат
  /// консервативный: при добавлении/переименовании дефолтов старые
  /// установки будут считаться «изменёнными» (безопасно, но дефолты
  /// нужно менять вместе с этим предикатом и guard-тестом).
  ///
  /// Непокрытые края (осознанно): своп имён двух дефолтных категорий
  /// или двух упражнений одной категории не детектируется — набор
  /// имён и привязки совпадают с дефолтом. Это потеря имени, а не
  /// данных.
  bool get hasBackupWorthyData {
    if (workouts.isNotEmpty ||
        measurements.isNotEmpty ||
        trainingDays.isNotEmpty ||
        profiles.length > 1 ||
        allSettings
            .isNotEmpty || // настройки любого профиля, не только активного
        dayCategories.isNotEmpty ||
        hasAnyPendingRecovery || // pending = несохранённые данные
        (corruptionCache?.isNotEmpty ?? false)) {
      // карантин/битый main — тоже «есть что терять».
      return true;
    }
    if (profiles.any(
      (p) => p.name != kDefaultProfileName || p.iconPath != null,
    )) {
      return true;
    }
    if (categories.length != defaultCategoryNames.length ||
        categories.any(
          (c) =>
              !defaultCategoryNames.contains(c.name) ||
              c.cardio !=
                  (defaultCardioCategoryNames.contains(c.name) ? 1 : 0),
        )) {
      return true;
    }
    if (measurementCategories.length !=
            defaultMeasurementCategoryNames.length ||
        measurementCategories.any(
          (c) =>
              !defaultMeasurementCategoryNames.contains(c.name) ||
              c.targetValue != 0,
        )) {
      return true;
    }
    if (exercises.length != defaultExerciseNames.length) return true;
    // Привязка упражнение→категория: сравнение по имени категории
    // (id зависит от порядка создания и после импорта/восстановления
    // может отличаться).
    final categoryNameById = {for (final c in categories) c.id: c.name};
    return exercises.any((e) {
      final expectedCategory = defaultExerciseCategoryMap[e.name];
      if (expectedCategory == null) return true; // добавлено/переименовано
      return categoryNameById[e.categoryId] != expectedCategory;
    });
  }

  // ===== Общие для всех профилей =====
  List<ExerciseEntry> get exercises => List.unmodifiable(_exercises);
  List<CategoryEntry> get categories => List.unmodifiable(_categories);
  List<MeasurementCategoryEntry> get measurementCategories =>
      List.unmodifiable(_measurementCategories);
  List<DayCategoryEntry> get dayCategories => List.unmodifiable(_dayCategories);

  // ===== Отфильтровано по активному профилю =====
  List<TrainingDayEntry> get trainingDays =>
      _trainingDays.where((d) => d.profileId == _currentProfileId).toList();
  List<WorkoutEntry> get workouts =>
      _workouts.where((w) => w.profileId == _currentProfileId).toList();
  List<MeasurementEntry> get measurements =>
      _measurements.where((m) => m.profileId == _currentProfileId).toList();
  SettingsEntry? get settings => _settingsByProfile[_currentProfileId];

  /// Размеры шрифтов деревьев активного профиля (дефолт и кламп — здесь,
  /// чтобы `Slider` не получил значение вне диапазона).
  ///
  /// `patchSettings` не клампит `treeFontSizes`, а `_settingsByProfile`
  /// хранит in-memory значение; поэтому нормализация нужна и на чтении.
  TreeFontSizes get treeFontSizes =>
      (_settingsByProfile[_currentProfileId]?.treeFontSizes ??
              TreeFontSizes.standard)
          .normalized();

  /// Показывать ли обучающую плашку в журнале для текущего профиля.
  ///
  /// Логика:
  ///  1. Если оба флага в SettingsEntry == true — пользователь уже освоил
  ///     жесты, плашка не нужна.
  ///  2. Если у профиля есть хотя бы одна выполненная тренировка
  ///     (isExec == true) — считаем пользователя опытным, плашку не показываем.
  ///  3. Иначе — показываем (новый профиль или профиль без выполненных записей).
  bool get workoutTipsVisible {
    final s = _settingsByProfile[_currentProfileId];
    if (s == null) return true;
    return !(s.workoutTipsDoubleTapSeen && s.workoutTipsLongPressSeen);
  }

  /// Все записи журнала всех профилей. Нужно для exchange (импорт,
  /// экспорт) и defensive-проверок `insertAll`. В UI не использовать —
  /// там есть `workouts` (отфильтровано по активному профилю).
  List<WorkoutEntry> get allWorkouts => List.unmodifiable(_workouts);

  /// Все измерения всех профилей. См. [allWorkouts].
  List<MeasurementEntry> get allMeasurements =>
      List.unmodifiable(_measurements);

  /// Все тренировочные дни всех профилей. См. [allWorkouts].
  List<TrainingDayEntry> get allTrainingDays =>
      List.unmodifiable(_trainingDays);

  /// Все настройки всех профилей. См. [allWorkouts].
  List<SettingsEntry> get allSettings =>
      List.unmodifiable(_settingsByProfile.values);

  // ===== Профили =====
  List<ProfileEntry> get profiles => List.unmodifiable(_profiles);
  int get currentProfileId => _currentProfileId;

  /// Версия схемы данных, прочитанная из `app_state.json` (или
  /// установленная `_bumpSchemaVersion`). Инкрементируется по мере
  /// расширения набора миграций в `_migrateIfNeeded`.
  int get schemaVersion => _schemaVersion;

  ProfileEntry? get currentProfile {
    for (final p in _profiles) {
      if (p.id == _currentProfileId) return p;
    }
    return null;
  }

  @visibleForTesting
  AppDataStore.withManagers({
    required EntityRepository<ExerciseEntry> exerciseManager,
    required EntityRepository<CategoryEntry> categoryManager,
    required EntityRepository<TrainingDayEntry> trainingDayManager,
    required EntityRepository<WorkoutEntry> workoutManager,
    required EntityRepository<SettingsEntry> settingsManager,
    required EntityRepository<MeasurementCategoryEntry>
    measurementCategoryManager,
    required EntityRepository<MeasurementEntry> measurementManager,
    required EntityRepository<DayCategoryEntry> dayCategoryManager,
    required EntityRepository<ProfileEntry> profileManager,
    required EntityRepository<AppState> appStateManager,

    /// Активный профиль для тестов: `init()` не вызывается, поэтому
    /// `app_state.json` не читается и `_currentProfileId` иначе остался бы
    /// `0` — а это (после B5) блокирует все `requireProfile`-операции.
    int initialProfileId = 0,
  }) {
    _currentProfileId = initialProfileId;
    _exerciseManager = exerciseManager;
    _categoryManager = categoryManager;
    _trainingDayManager = trainingDayManager;
    _workoutManager = workoutManager;
    _settingsManager = settingsManager;
    _measurementCategoryManager = measurementCategoryManager;
    _measurementManager = measurementManager;
    _dayCategoryManager = dayCategoryManager;
    _profileManager = profileManager;
    _appStateManager = appStateManager;

    _managersByBase = _buildManagersByBase();
    _initCorruptionMonitor();
  }

  Future<void> init() async {
    await _createManagers();
    await _loadAll();
    await _populateIfNeeded();
    await _migrateIfNeeded();
    await _reportOrphanedReferences();
    await _refreshCorruptionInfoSilent();
  }

  Future<void> reloadAll() async {
    await _createManagers();
    await _loadAll();
    await _migrateIfNeeded(force: true); // всегда — после restore
    await _reportOrphanedReferences();
    await _refreshCorruptionInfoSilent();
  }

  /// Прогоняет все миграции схемы и обновляет `schemaVersion`.
  ///
  /// Если `schemaVersion == current` и `force == false` — no-op.
  /// `force == true` — принудительный прогон (`reloadAll`, restore).
  ///
  /// Если `schemaVersion > current` (бэкап/данные более новой версии
  /// приложения) — миграции **пропускаются** (даже при `force`), версия
  /// сохраняется как есть. Иначе старые миграции испортили бы данные,
  /// а `_bumpSchemaVersion` понизил бы метку, и следующая версия
  /// приложения не смогла бы мигрировать корректно. Приложение
  /// работает с данными «как есть» (best-effort).
  ///
  /// `_cleanupOrphanedReferences` в этот метод **не входит** —
  /// это не миграция, а защита от битых ссылок, вызывается отдельно.
  Future<void> _migrateIfNeeded({bool force = false}) async {
    if (_schemaVersion > AppState.currentSchemaVersion) {
      debugPrint(
        'AppDataStore: schemaVersion=$_schemaVersion > '
        '${AppState.currentSchemaVersion} — миграции пропущены '
        '(данные новее приложения)',
      );
      return;
    }
    if (!force && _schemaVersion == AppState.currentSchemaVersion) {
      return;
    }

    var complete = true;
    if (await _allComplete([
      _profileManager,
      _trainingDayManager,
      _workoutManager,
      _measurementManager,
      _settingsManager,
    ])) {
      await _migrateProfilesIfNeeded();
    } else {
      complete = false;
    }
    if (await _isIncomplete(_settingsManager)) {
      complete = false;
    } else {
      await _migrateWorkoutTipsIfNeeded();
    }
    if (await _isIncomplete(_workoutManager)) {
      complete = false;
    } else {
      await _migrateOldOrdersIfNeeded();
      await _migrateNegativeCaloriesIfNeeded();
    }
    if (complete) {
      await _bumpSchemaVersion();
    } else {
      debugPrint(
        'AppDataStore: migrations deferred — incomplete/pre-skip data',
      );
    }
  }

  /// Устанавливает `schemaVersion = current` и сохраняет `app_state.json`.
  /// Идемпотентно: если уже current — no-op без записи.
  Future<void> _bumpSchemaVersion() async {
    if (_schemaVersion == AppState.currentSchemaVersion) return;
    _schemaVersion = AppState.currentSchemaVersion;
    await _saveAppState();
  }

  Future<void> _createManagers() async {
    // Reference-таблицы: id используется как FK из других файлов.
    // `applyRecovery` для них не переназначает id (см. Часть 0 плана
    // `Corrupt-fix.md`). `settings` — reference по `profileId`
    // (`_settingsByProfile` keyed by profileId, дубликат → тихая
    // потеря), id тоже не переназначаем.
    _exerciseManager = DataManager<ExerciseEntry>(
      kExercisesFileName,
      ExerciseEntry.fromMap,
      isReferenceTable: true,
    );
    await _exerciseManager.init();
    _categoryManager = DataManager<CategoryEntry>(
      kCategoriesFileName,
      CategoryEntry.fromMap,
      isReferenceTable: true,
    );
    await _categoryManager.init();
    _trainingDayManager = DataManager<TrainingDayEntry>(
      kTrainingDayFileName,
      TrainingDayEntry.fromMap,
    );
    await _trainingDayManager.init();
    _workoutManager = DataManager<WorkoutEntry>(
      kWorkoutsFileName,
      WorkoutEntry.fromMap,
    );
    await _workoutManager.init();
    _settingsManager = DataManager<SettingsEntry>(
      kSettingsFileName,
      SettingsEntry.fromMap,
      isReferenceTable: true,
      uniqueKeyOf: (s) => s.profileId,
    );
    await _settingsManager.init();
    _measurementCategoryManager = DataManager<MeasurementCategoryEntry>(
      kMeasurementCategoriesFileName,
      MeasurementCategoryEntry.fromMap,
      isReferenceTable: true,
    );
    await _measurementCategoryManager.init();
    _measurementManager = DataManager<MeasurementEntry>(
      kMeasurementsFileName,
      MeasurementEntry.fromMap,
    );
    await _measurementManager.init();
    _dayCategoryManager = DataManager<DayCategoryEntry>(
      kDayCategoriesFileName,
      DayCategoryEntry.fromMap,
      isReferenceTable: true,
    );
    await _dayCategoryManager.init();
    _profileManager = DataManager<ProfileEntry>(
      kProfilesFileName,
      ProfileEntry.fromMap,
      isReferenceTable: true,
    );
    await _profileManager.init();
    _appStateManager = DataManager<AppState>(
      kAppStateFileName,
      AppState.fromMap,
    );
    await _appStateManager.init();

    _managersByBase = _buildManagersByBase();
  }

  /// Карта `base → менеджер` для карантинов/recovery (только
  /// `kCorruptionBases`; `app_state` не входит — у него спец-режим).
  /// Строится заново после `_createManagers` (менеджеры пересоздаются)
  /// и в `withManagers`.
  Map<String, EntityRepository> _buildManagersByBase() => {
    'workouts': _workoutManager,
    'exercises': _exerciseManager,
    'categories': _categoryManager,
    'trainingday': _trainingDayManager,
    'settings': _settingsManager,
    'measurement_categories': _measurementCategoryManager,
    'measurements': _measurementManager,
    'day_categories': _dayCategoryManager,
    'profiles': _profileManager,
  };

  Future<void> _loadAll() async {
    _exercises = _exerciseManager.getAllEntries();
    _categories = _categoryManager.getAllEntries();
    _trainingDays = _trainingDayManager.getAllEntries();
    _workouts = _workoutManager.getAllEntries();
    _measurementCategories = _measurementCategoryManager.getAllEntries();
    _measurements = _measurementManager.getAllEntries();
    _dayCategories = _dayCategoryManager.getAllEntries();
    _profiles = _profileManager.getAllEntries();

    final allSettings = _settingsManager.getAllEntries();
    _settingsByProfile = {for (final s in allSettings) s.profileId: s};

    // Восстанавливаем активный профиль из app_state.json
    final stateList = _appStateManager.getAllEntries();
    if (stateList.isNotEmpty) {
      _currentProfileId = stateList.first.currentProfileId;
      _schemaVersion = stateList.first.schemaVersion;
    }

    // Если активный профиль не существует — берём первый доступный
    if (_profiles.isNotEmpty &&
        !_profiles.any((p) => p.id == _currentProfileId)) {
      _currentProfileId = _profiles.first.id;
    }

    _workoutsVersion++;
    _exercisesVersion++;
    _categoriesVersion++;
    _trainingDaysVersion++;
    _measurementsVersion++;
    _measurementCategoriesVersion++;
    _dayCategoriesVersion++;
    _settingsVersion++;
    _profilesVersion++;

    _notifyListenersSafely();
  }

  Future<void> _saveAppState() async {
    final list = _appStateManager.getAllEntries();
    final state = AppState(
      id: 0,
      currentProfileId: _currentProfileId,
      schemaVersion: _schemaVersion,
    );
    if (list.isEmpty) {
      await _appStateManager.addEntry(state);
    } else {
      await _appStateManager.updateEntry(list.first.id, state);
    }
  }

  /// `true`, если underlying-репозиторий — `DataManager` в состоянии
  /// «файл повреждён в этом инстансе». Для не-`DataManager` (тесты с
  /// `_DelayedRepository`, `withManagers`) — `false`: карантина нет.
  bool _isQuarantined(EntityRepository repo) =>
      repo is DataManager && repo.wasQuarantined;

  bool _hasSkipped(EntityRepository repo) =>
      repo is DataManager && repo.skippedCount > 0;

  Future<bool> _hasPreSkip(EntityRepository repo) async =>
      repo is DataManager && await repo.hasPreSkipSnapshot();

  Future<bool> _isIncomplete(EntityRepository repo) async =>
      _isQuarantined(repo) ||
      _hasSkipped(repo) ||
      _hasPending(repo) ||
      await _hasPreSkip(repo);

  Future<bool> _allComplete(List<EntityRepository> repos) async {
    for (final repo in repos) {
      if (await _isIncomplete(repo)) return false;
    }
    return true;
  }

  /// Бросает исключение, если mutating-операция с данными профиля
  /// сейчас невозможна (симметрично [canMutate]).
  ///
  ///  1. `profiles.json` в карантине → `RepositoryQuarantinedException`:
  ///     пока профили не восстановлены, `_currentProfileId == 0`, и любая
  ///     запись с `profileId == -1` получила бы невалидный FK.
  ///     Восстановление `profileId: 0` → реальный id — отдельная операция,
  ///     которую пользователь делает явно через UI recovery.
  ///  2. `_currentProfileId <= 0` → `RepositoryNotReadyException`: файлы
  ///     в порядке, но активный профиль не выбран/не загружен.
  void _ensureProfileAvailable() {
    if (_isQuarantined(_profileManager)) {
      throw const RepositoryQuarantinedException(fileName: kProfilesFileName);
    }
    if (_currentProfileId <= 0) {
      throw const RepositoryNotReadyException(
        reason: 'активный профиль не выбран',
      );
    }
  }

  /// Общий каркас для всех mutating-методов.
  ///
  /// 1. `requireProfile` → [_ensureProfileAvailable].
  /// 2. Снимок `hasPendingRecovery` по `touches` **до** операции.
  /// 3. `op()`: `StateError` и `RepositoryException` пробрасываются как
  ///    есть, всё остальное → `RepositoryUnexpectedException`.
  /// 4. Если у кого-то из `touches` pending появился на переходе
  ///    `false → true` — обновляем corruption-кэш, уведомляем слушателей
  ///    и бросаем `PendingWriteException<T>` с результатом. Это **не
  ///    ошибка**: запись успешна, но ушла в pending-файл.
  ///
  /// `touches` — **required**: перечень менеджеров, которые может
  /// изменить `op`. Забыть его нельзя (компилятор), а неполный список
  /// означает, что pending-переход останется незамеченным.
  Future<T> _mutate<T>({
    required Future<T> Function() op,
    required List<EntityRepository> touches,
    bool requireProfile = true,
  }) async {
    if (requireProfile) _ensureProfileAvailable();

    final beforePending = <EntityRepository, bool>{
      for (final t in touches) t: _hasPending(t),
    };

    final T result;
    try {
      result = await op();
    } on StateError {
      rethrow;
    } on RepositoryException {
      rethrow;
    } catch (e, st) {
      throw RepositoryUnexpectedException(cause: e, stackTrace: st);
    }

    final newPending = touches
        .where((t) => !beforePending[t]! && _hasPending(t))
        .toList();
    if (newPending.isNotEmpty) {
      await _refreshCorruptionInfoSilent();
      _notifyListenersSafely();
      throw PendingWriteException<T>(
        result: result,
        pendingBases: newPending.map(_baseNameOf).toList(),
      );
    }

    return result;
  }

  /// То же, что [_mutate], для методов, возвращающих `void`.
  Future<void> _mutateVoid({
    required Future<void> Function() op,
    required List<EntityRepository> touches,
    bool requireProfile = true,
  }) async {
    if (requireProfile) _ensureProfileAvailable();

    final beforePending = <EntityRepository, bool>{
      for (final t in touches) t: _hasPending(t),
    };

    try {
      await op();
    } on StateError {
      rethrow;
    } on RepositoryException {
      rethrow;
    } catch (e, st) {
      throw RepositoryUnexpectedException(cause: e, stackTrace: st);
    }

    final newPending = touches
        .where((t) => !beforePending[t]! && _hasPending(t))
        .toList();
    if (newPending.isNotEmpty) {
      await _refreshCorruptionInfoSilent();
      _notifyListenersSafely();
      throw PendingWriteExceptionVoid(
        pendingBases: newPending.map(_baseNameOf).toList(),
      );
    }
  }

  /// Обёртка каскада: снимок записей до `body`, откат при **любом**
  /// исключении, проброс исходного исключения.
  ///
  /// Зачем не `_mutate`: `_mutate` пробрасывает `RepositoryException` как
  /// есть и откат не делает. Транзакция живёт внутри `op`, поэтому
  /// pending-detection и `touches` не меняются.
  ///
  /// [writeOrder] — менеджеры в порядке записи; откат идёт в обратном.
  /// `_currentProfileId` возвращается к снимку: `deleteProfile` успевает
  /// поменять его до падения `_saveAppState`.
  Future<void> _cascade(
    List<EntityRepository> writeOrder,
    Future<void> Function() body,
  ) async {
    final savedProfileId = _currentProfileId;
    final tx = MultiManagerTransaction(writeOrder)..begin();
    try {
      await body();
    } catch (_) {
      final changed = await tx.rollback();
      if (changed) {
        try {
          // Кэш/версии — из памяти менеджеров (диск не читается).
          await _loadAll();
        } catch (e, st) {
          debugPrint('AppDataStore: reload after rollback failed: $e\n$st');
        }
        if (_currentProfileId != savedProfileId) {
          _currentProfileId = savedProfileId;
          _notifyListenersSafely();
        }
      }
      rethrow;
    }
  }

  /// Уведомляет слушателей, не давая исключению из listener «съесть»
  /// pending-переход в [_mutate]/[_mutateVoid]. Один упавший виджет не
  /// должен отменять уже успешную запись.
  void _notifyListenersSafely() {
    try {
      notifyListeners();
    } catch (e, st) {
      debugPrint('AppDataStore.notifyListeners failed: $e\n$st');
    }
  }

  /// `true`, если у менеджера есть несохранённые изменения в
  /// pending-файле. Для не-`DataManager` (fakes в тестах) — `false`:
  /// pending там не бывает.
  bool _hasPending(EntityRepository r) =>
      r is DataManager && r.hasPendingRecovery;

  /// Короткое имя base для сообщения `PendingWriteException`.
  String _baseNameOf(EntityRepository r) => r is DataManager ? r.fileName : '?';

  /// Пересобирает кэш карантинов и уведомляет слушателей.
  /// Публичный — для UI (после действий в диалоге) и для внешних вызовов.
  /// В `init`/`reloadAll` используется `_refreshCorruptionInfoSilent`:
  /// там `_loadAll` уже уведомил, второй notify не нужен.
  Future<void> refreshCorruptionInfo() => _corruption.refresh();

  /// То же, но без `notifyListeners` (H2: никогда не пробрасывает).
  /// Используется в `init`/`reloadAll` и в pending-ветке
  /// `_mutate`/`_mutateVoid` (там notify делает вызывающий).
  Future<void> _refreshCorruptionInfoSilent() => _corruption.refreshSilent();

  Future<void> _populateIfNeeded() async {
    bool changed = false;

    final categoriesBlocked = await _isIncomplete(_categoryManager);

    // --- 1. Категории упражнений ---
    if (_categories.isEmpty && !categoriesBlocked) {
      await _categoryManager.addAll([
        for (final name in defaultCategoryNames)
          CategoryEntry(
            id: 0,
            name: name,
            cardio: defaultCardioCategoryNames.contains(name) ? 1 : 0,
          ),
      ]);
      changed = true;
      _categories = _categoryManager.getAllEntries();
    }

    // --- 2. Словарь категорий ---
    final categoryNameToId = categoriesBlocked
        ? <String, int>{}
        : {for (var cat in _categories) cat.name: cat.id};

    // --- 3. Упражнения ---
    final exercisesBlocked = await _isIncomplete(_exerciseManager);
    if (_exercises.isEmpty && !exercisesBlocked && !categoriesBlocked) {
      await _exerciseManager.addAll([
        for (final name in defaultExerciseNames)
          ExerciseEntry(
            id: 0,
            name: name,
            categoryId: defaultExerciseCategoryMap[name] != null
                ? (categoryNameToId[defaultExerciseCategoryMap[name]] ?? 0)
                : 0,
          ),
      ]);
      changed = true;
    }

    // --- 4. Категории измерений ---
    if (_measurementCategories.isEmpty &&
        !await _isIncomplete(_measurementCategoryManager)) {
      await _measurementCategoryManager.addAll([
        for (final name in defaultMeasurementCategoryNames)
          MeasurementCategoryEntry(id: 0, name: name),
      ]);
      changed = true;
    }

    // --- 5. Профиль по умолчанию ---
    if (_profiles.isEmpty && !await _isIncomplete(_profileManager)) {
      await _profileManager.addEntry(
        ProfileEntry(id: 0, name: kDefaultProfileName),
      );
      _profiles = _profileManager.getAllEntries();
      _currentProfileId = _profiles.first.id;
      await _saveAppState();
      changed = true;
    }

    if (changed) {
      await _loadAll();
    }
  }

  Future<void> _migrateProfilesIfNeeded() async {
    if (_profiles.isEmpty) return;
    final defaultId = _profiles.first.id;
    bool changed = false;

    // Тренировочные дни
    final daysToUpdate = <int, TrainingDayEntry>{};
    for (final day in _trainingDays) {
      if (day.profileId == -1) {
        daysToUpdate[day.id] = TrainingDayEntry(
          id: day.id,
          profileId: defaultId,
          name: day.name,
          exercises: day.exercises,
          categoryId: day.categoryId,
          comment: day.comment,
        );
      }
    }
    if (daysToUpdate.isNotEmpty) {
      await _trainingDayManager.updateAll(daysToUpdate);
      changed = true;
    }

    // Журнал
    final workoutsToUpdate = <int, WorkoutEntry>{};
    for (final w in _workouts) {
      if (w.profileId == -1) {
        workoutsToUpdate[w.id] = w.copyWith(profileId: defaultId);
      }
    }
    if (workoutsToUpdate.isNotEmpty) {
      await _workoutManager.updateAll(workoutsToUpdate);
      changed = true;
    }

    // Измерения
    final measurementsToUpdate = <int, MeasurementEntry>{};
    for (final m in _measurements) {
      if (m.profileId == -1) {
        measurementsToUpdate[m.id] = m.copyWith(profileId: defaultId);
      }
    }
    if (measurementsToUpdate.isNotEmpty) {
      await _measurementManager.updateAll(measurementsToUpdate);
      changed = true;
    }

    // Настройки
    final settingsToUpdate = <int, SettingsEntry>{};
    for (final s in _settingsManager.getAllEntries()) {
      if (s.profileId == -1) {
        settingsToUpdate[s.id] = s.copyWith(profileId: defaultId);
      }
    }
    if (settingsToUpdate.isNotEmpty) {
      await _settingsManager.updateAll(settingsToUpdate);
      changed = true;
    }

    if (changed) {
      await _loadAll();
    }
  }

  /// Одноразовая миграция: отрицательные `calories` (артефакт старого
  /// расчёта для кардио из тренировочного дня) приводятся к 0.
  /// Идемпотентно: после первого применения — no-op.
  Future<void> _migrateNegativeCaloriesIfNeeded() async {
    final toUpdate = <int, WorkoutEntry>{};
    for (final w in _workoutManager.getAllEntries()) {
      if (w.calories < 0) {
        toUpdate[w.id] = w.copyWith(calories: 0.0);
      }
    }
    if (toUpdate.isNotEmpty) {
      await _workoutManager.updateAll(toUpdate);
      await _loadAll();
    }
  }

  /// Одноразовая миграция: приводит `WorkoutEntry.order` к консистентному
  /// виду `1, 2, 3, ...` в пределах `(profileId, date)`.
  ///
  /// Срабатывает, если `order == 0` (старый формат) или нарушена
  /// последовательность. Идемпотентно: если все `order` уже корректны —
  /// no-op без записи на диск.
  ///
  /// Группировка — по `(profileId, date)`: `order` уникален в пределах
  /// профиля и даты, а не только даты. Ранее `_migrateOldOrders`
  /// в `WorkoutTable` группировал только по `date` — это давало
  /// неверные order'ы, если у двух профилей были записи в один день.
  Future<void> _migrateOldOrdersIfNeeded() async {
    final grouped = <String, List<WorkoutEntry>>{};
    for (final w in _workoutManager.getAllEntries()) {
      final key = '${w.profileId}|${w.date}';
      grouped.putIfAbsent(key, () => []).add(w);
    }

    final toUpdate = <int, WorkoutEntry>{};
    for (final list in grouped.values) {
      list.sort((a, b) {
        if (a.order != 0 && b.order != 0) return a.order.compareTo(b.order);
        return a.id.compareTo(b.id);
      });
      for (int i = 0; i < list.length; i++) {
        if (list[i].order != i + 1) {
          toUpdate[list[i].id] = list[i].copyWith(order: i + 1);
        }
      }
    }

    if (toUpdate.isEmpty) return;
    await _workoutManager.updateAll(toUpdate);
    await _loadAll();
  }

  /// Одноразовая миграция для существующих пользователей: если у профиля
  /// есть хотя бы одна выполненная тренировка и оба флага подсказок ещё
  /// не установлены — считаем, что пользователь уже опытный, и устанавливаем
  /// оба флага в true. Плашка в этом случае не покажется.
  ///
  /// Срабатывает только при полной «немоте» флагов: если хотя бы один
  /// уже установлен (например, пользователь уже делал двойной тап),
  /// миграция не трогает настройки.
  Future<void> _migrateWorkoutTipsIfNeeded() async {
    final toAdd = <SettingsEntry>[];
    final toUpdate = <int, SettingsEntry>{};

    for (final profile in _profiles) {
      final hasExecuted = _workouts.any(
        (w) => w.profileId == profile.id && w.isExec,
      );
      if (!hasExecuted) continue;

      final settings = _settingsByProfile[profile.id];
      if (settings == null) {
        toAdd.add(
          SettingsEntry(
            id: 0,
            profileId: profile.id,
            workoutTipsDoubleTapSeen: true,
            workoutTipsLongPressSeen: true,
          ),
        );
      } else if (!settings.workoutTipsDoubleTapSeen &&
          !settings.workoutTipsLongPressSeen) {
        toUpdate[settings.id] = settings.copyWith(
          workoutTipsDoubleTapSeen: true,
          workoutTipsLongPressSeen: true,
        );
      }
    }

    if (toAdd.isEmpty && toUpdate.isEmpty) return;
    if (toAdd.isNotEmpty) await _settingsManager.addAll(toAdd);
    if (toUpdate.isNotEmpty) await _settingsManager.updateAll(toUpdate);
    await _loadAll();
  }

  // ==================== Обёртки recovery ====================

  /// Применяет восстановленные данные к менеджеру `base`, затем
  /// перезагружает store. Делегирует `CorruptionMonitor`.
  Future<RecoveryApplyResult> applyRecovery(
    String base,
    File corruptFile,
    List<dynamic> recovered,
  ) => _corruption.applyRecovery(base, corruptFile, recovered);

  /// Пробует восстановить содержимое `corruptFile` для base `base`.
  /// `RecoveryAttempt<dynamic>` ковариантен:
  /// `RecoveryAttempt<WorkoutEntry>` — подтип `RecoveryAttempt<dynamic>`.
  Future<RecoveryAttempt<dynamic>> tryRecoverCorrupt(
    String base,
    File corruptFile,
  ) => _corruption.tryRecoverCorrupt(base, corruptFile);

  /// Разрешает карантин для `base`.
  Future<void> dismissQuarantine(String base) =>
      _corruption.dismissQuarantine(base);

  /// Удаляет один файл карантина и обновляет кэш (silent, H2).
  Future<void> deleteCorruptFile(String base, File f) =>
      _corruption.deleteCorruptFile(base, f);

  Future<void> _reportOrphanedReferences() async {
    final deferred =
        await _isIncomplete(_exerciseManager) ||
        await _isIncomplete(_workoutManager) ||
        await _isIncomplete(_trainingDayManager) ||
        await _isIncomplete(_categoryManager) ||
        await _isIncomplete(_profileManager);

    final existingIds = _exercises.map((e) => e.id).toSet();

    var plannedOrphaned = 0;
    var daysAffected = 0;
    for (final day in _trainingDays) {
      final missing = day.exercises
          .where((ex) => !existingIds.contains(ex.exerciseId))
          .length;
      if (missing > 0) {
        plannedOrphaned += missing;
        daysAffected++;
      }
    }

    final workoutsOrphaned = _workouts
        .where((w) => !existingIds.contains(w.exerciseId))
        .length;

    final profileIds = _profiles.map((p) => p.id).toSet();
    final profileOrphaned =
        _workouts
            .where((w) => w.profileId > 0 && !profileIds.contains(w.profileId))
            .length +
        _trainingDays
            .where((d) => d.profileId > 0 && !profileIds.contains(d.profileId))
            .length +
        _measurements
            .where((m) => m.profileId > 0 && !profileIds.contains(m.profileId))
            .length;

    final measurementCategoryIds = _measurementCategories
        .map((c) => c.id)
        .toSet();
    final dayCategoryIds = _dayCategories.map((c) => c.id).toSet();
    final categoryOrphaned =
        _measurements
            .where(
              (m) =>
                  m.categoryId > 0 &&
                  !measurementCategoryIds.contains(m.categoryId),
            )
            .length +
        _trainingDays
            .where(
              (d) => d.categoryId > 0 && !dayCategoryIds.contains(d.categoryId),
            )
            .length;

    if (!deferred &&
        workoutsOrphaned == 0 &&
        plannedOrphaned == 0 &&
        profileOrphaned == 0 &&
        categoryOrphaned == 0) {
      return;
    }

    final report = OrphanReport(
      workoutsOrphaned: workoutsOrphaned,
      plannedOrphaned: plannedOrphaned,
      daysAffected: daysAffected,
      profileOrphaned: profileOrphaned,
      categoryOrphaned: categoryOrphaned,
      deferred: deferred,
    );
    if (report.toString() == _lastOrphanNoticeKey) return;
    _lastOrphanNoticeKey = report.toString();
    _corruption.setOrphanNotice(report);
    _notifyListenersSafely();
  }

  // ==================== Профили ====================

  Future<void> refreshProfiles() async {
    _profiles = _profileManager.getAllEntries();
    _profilesVersion++;
    _notifyListenersSafely();
  }

  Future<int> addProfile(ProfileEntry entry) => _mutate<int>(
    touches: [_profileManager],
    requireProfile: false,
    op: () async {
      final id = await _profileManager.addEntry(entry);
      await refreshProfiles();
      return id;
    },
  );

  Future<void> updateProfile(int id, ProfileEntry entry) => _mutateVoid(
    touches: [_profileManager],
    requireProfile: false,
    op: () async {
      await _profileManager.updateEntry(id, entry);
      await refreshProfiles();
    },
  );

  /// Переключает активный профиль и сохраняет выбор в `app_state.json`.
  ///
  /// При карантине `profiles.json` бросает
  /// `RepositoryQuarantinedException` — «тихий» no-op скрыл бы от
  /// пользователя, что профили не восстановлены. При ошибке записи
  /// `app_state.json` откатывает `_currentProfileId`, чтобы in-memory
  /// состояние не расходилось с диском.
  Future<void> switchProfile(int profileId) async {
    if (_isQuarantined(_profileManager)) {
      throw const RepositoryQuarantinedException(fileName: kProfilesFileName);
    }
    if (!_profiles.any((p) => p.id == profileId)) return;
    if (profileId == _currentProfileId) return;

    final savedCurrentId = _currentProfileId;
    _currentProfileId = profileId;
    try {
      await _saveAppState();
    } on RepositoryIoException {
      _currentProfileId = savedCurrentId;
      rethrow;
    }
    _notifyListenersSafely();
  }

  Future<void> deleteProfile(int id) => _mutateVoid(
    touches: [
      _trainingDayManager,
      _workoutManager,
      _measurementManager,
      _settingsManager,
      _profileManager,
    ],
    op: () async {
      if (_profiles.length <= 1) {
        throw StateError('Нельзя удалить единственный профиль');
      }
      // Порядок проверок: количество профилей → поиск id. Явный
      // контракт вместо `StateError` из `firstWhere`: текст фиксирован
      // тестом (`test/unit/app_data_store_test.dart`).
      final removed = firstWhereOrNull(_profiles, (p) => p.id == id);
      if (removed == null) {
        throw StateError('Профиль $id не найден');
      }

      await _cascade(
        [
          _trainingDayManager,
          _workoutManager,
          _measurementManager,
          _settingsManager,
          _profileManager,
          _appStateManager,
        ],
        () async {
          final dayIds = _trainingDays
              .where((d) => d.profileId == id)
              .map((d) => d.id)
              .toList();
          if (dayIds.isNotEmpty) {
            await _trainingDayManager.deleteAll(dayIds);
          }

          final workoutIds = _workouts
              .where((w) => w.profileId == id)
              .map((w) => w.id)
              .toList();
          if (workoutIds.isNotEmpty) {
            await _workoutManager.deleteAll(workoutIds);
          }

          final measurementIds = _measurements
              .where((m) => m.profileId == id)
              .map((m) => m.id)
              .toList();
          if (measurementIds.isNotEmpty) {
            await _measurementManager.deleteAll(measurementIds);
          }

          final settingsIds = _settingsManager
              .getAllEntries()
              .where((s) => s.profileId == id)
              .map((s) => s.id)
              .toList();
          if (settingsIds.isNotEmpty) {
            await _settingsManager.deleteAll(settingsIds);
          }

          await _profileManager.deleteEntry(id);

          await refreshProfiles();

          if (_currentProfileId == id) {
            _currentProfileId = _profiles.first.id;
            await _saveAppState();
          }
          await _loadAll();
        },
      );

      // Иконка — побочный эффект вне entry-level отката: удаляем
      // только после того, как каскад зафиксирован.
      await deleteIconFile(removed.iconPath);
    },
  );

  // ==================== Refresh ====================

  Future<void> refreshExercises() async {
    _exercises = _exerciseManager.getAllEntries();
    _exercisesVersion++;
    _notifyListenersSafely();
  }

  Future<void> refreshCategories() async {
    _categories = _categoryManager.getAllEntries();
    _categoriesVersion++;
    _notifyListenersSafely();
  }

  Future<void> refreshTrainingDays() async {
    _trainingDays = _trainingDayManager.getAllEntries();
    _trainingDaysVersion++;
    _notifyListenersSafely();
  }

  Future<void> refreshWorkouts() async {
    _workouts = _workoutManager.getAllEntries();
    _workoutsVersion++;
    _notifyListenersSafely();
  }

  Future<void> refreshSettings() async {
    final all = _settingsManager.getAllEntries();
    _settingsByProfile = {for (final s in all) s.profileId: s};
    _settingsVersion++;
    _notifyListenersSafely();
  }

  Future<void> refreshMeasurementCategories() async {
    _measurementCategories = _measurementCategoryManager.getAllEntries();
    _measurementCategoriesVersion++;
    _notifyListenersSafely();
  }

  Future<void> refreshMeasurements() async {
    _measurements = _measurementManager.getAllEntries();
    _measurementsVersion++;
    _notifyListenersSafely();
  }

  Future<void> refreshDayCategories() async {
    _dayCategories = _dayCategoryManager.getAllEntries();
    _dayCategoriesVersion++;
    _notifyListenersSafely();
  }

  // ==================== CRUD упражнений ====================

  Future<int> addExercise(ExerciseEntry entry) => _mutate<int>(
    touches: [_exerciseManager],
    requireProfile: false,
    op: () async {
      final id = await _exerciseManager.addEntry(entry);
      await refreshExercises();
      return id;
    },
  );

  Future<void> updateExercise(int id, ExerciseEntry entry) => _mutateVoid(
    touches: [_exerciseManager],
    requireProfile: false,
    op: () async {
      await _exerciseManager.updateEntry(id, entry);
      await refreshExercises();
    },
  );

  Future<void> deleteExercise(int id) => _mutateVoid(
    touches: [_exerciseManager, _trainingDayManager, _workoutManager],
    requireProfile: false,
    op: () async {
      await _cascade(
        [_trainingDayManager, _workoutManager, _exerciseManager],
        () async {
          // 1. Убираем упражнение из всех дней (batch update, без мутации).
          final daysToUpdate = <int, TrainingDayEntry>{};
          for (final day in _trainingDays) {
            final filtered = day.exercises
                .where((ex) => ex.exerciseId != id)
                .toList();
            if (filtered.length != day.exercises.length) {
              daysToUpdate[day.id] = TrainingDayEntry(
                id: day.id,
                profileId: day.profileId,
                name: day.name,
                exercises: filtered,
                categoryId: day.categoryId,
                comment: day.comment,
              );
            }
          }
          if (daysToUpdate.isNotEmpty) {
            await _trainingDayManager.updateAll(daysToUpdate);
          }

          // 2. Удаляем записи журнала с этим упражнением.
          final workoutIds = _workouts
              .where((w) => w.exerciseId == id)
              .map((w) => w.id)
              .toList();
          if (workoutIds.isNotEmpty) {
            await _workoutManager.deleteAll(workoutIds);
          }

          // 3. Удаляем само упражнение.
          await _exerciseManager.deleteEntry(id);

          // 4. Один цикл refresh — 3 уведомления вместо N.
          await refreshExercises();
          await refreshTrainingDays();
          await refreshWorkouts();
        },
      );
    },
  );

  /// Сколько записей журнала ссылается на упражнение — по всем профилям.
  /// Используется в диалоге подтверждения удаления.
  int countWorkoutsForExercise(int exerciseId) =>
      _workouts.where((w) => w.exerciseId == exerciseId).length;

  /// В скольких тренировочных днях встречается упражнение — по всем профилям.
  /// Считаем дни, а не вхождения: если упражнение дважды в одном дне,
  /// это всё равно один день.
  int countTrainingDaysForExercise(int exerciseId) => _trainingDays
      .where((d) => d.exercises.any((e) => e.exerciseId == exerciseId))
      .length;

  // ==================== CRUD категорий упражнений ====================

  Future<int> addCategory(CategoryEntry entry) => _mutate<int>(
    touches: [_categoryManager],
    requireProfile: false,
    op: () async {
      final id = await _categoryManager.addEntry(entry);
      await refreshCategories();
      return id;
    },
  );

  Future<void> updateCategory(int id, CategoryEntry entry) => _mutateVoid(
    touches: [_categoryManager],
    requireProfile: false,
    op: () async {
      await _categoryManager.updateEntry(id, entry);
      await refreshCategories();
    },
  );

  Future<void> deleteCategory(int id) => _mutateVoid(
    touches: [_categoryManager, _exerciseManager],
    requireProfile: false,
    op: () async {
      await _cascade([_exerciseManager, _categoryManager], () async {
        final toUpdate = <int, ExerciseEntry>{};
        for (final ex in _exercises) {
          if (ex.categoryId == id) {
            toUpdate[ex.id] = ex.copyWith(categoryId: 0);
          }
        }
        if (toUpdate.isNotEmpty) {
          await _exerciseManager.updateAll(toUpdate);
        }
        await _categoryManager.deleteEntry(id);
        await refreshExercises();
        await refreshCategories();
      });
    },
  );

  // ==================== CRUD тренировочных дней ====================

  Future<int> addTrainingDay(TrainingDayEntry entry) => _mutate<int>(
    touches: [_trainingDayManager],
    op: () async {
      final withProfile = entry.profileId == -1
          ? TrainingDayEntry(
              id: entry.id,
              profileId: _currentProfileId,
              name: entry.name,
              exercises: entry.exercises,
              categoryId: entry.categoryId,
              comment: entry.comment,
            )
          : entry;
      final id = await _trainingDayManager.addEntry(withProfile);
      await refreshTrainingDays();
      return id;
    },
  );

  Future<void> updateTrainingDay(int id, TrainingDayEntry entry) => _mutateVoid(
    touches: [_trainingDayManager],
    op: () async {
      final withProfile = entry.profileId == -1
          ? TrainingDayEntry(
              id: id,
              profileId: _currentProfileId,
              name: entry.name,
              exercises: entry.exercises,
              categoryId: entry.categoryId,
              comment: entry.comment,
            )
          : entry;
      await _trainingDayManager.updateEntry(id, withProfile);
      await refreshTrainingDays();
    },
  );

  Future<void> deleteTrainingDay(int id) => _mutateVoid(
    touches: [_trainingDayManager],
    op: () async {
      await _trainingDayManager.deleteEntry(id);
      await refreshTrainingDays();
    },
  );

  Future<void> bulkDeleteTrainingDays(List<int> ids) => _mutateVoid(
    touches: [_trainingDayManager],
    op: () async {
      if (ids.isEmpty) return;
      await _trainingDayManager.deleteAll(ids);
      await refreshTrainingDays();
    },
  );

  /// Восстанавливает тренировочный день после Undo, сохраняя его id.
  Future<void> restoreTrainingDay(TrainingDayEntry entry) => _mutateVoid(
    touches: [_trainingDayManager],
    op: () async {
      await _trainingDayManager.insertEntry(entry);
      await refreshTrainingDays();
    },
  );

  // ==================== Аналитика журнала ====================

  /// Возвращает последнюю по дате запись журнала для указанного упражнения
  /// у текущего профиля, или `null`, если истории нет.
  ///
  /// «Последняя» = максимальная дата; при равенстве дат — максимальный
  /// [WorkoutEntry.order]. Используется для автоподстановки значений
  /// при добавлении нового упражнения.
  WorkoutEntry? lastWorkoutForExercise(int exerciseId) {
    final candidates = _workouts
        .where(
          (w) => w.profileId == _currentProfileId && w.exerciseId == exerciseId,
        )
        .toList();
    if (candidates.isEmpty) return null;

    candidates.sort((a, b) {
      final byDate = b.date.compareTo(a.date);
      if (byDate != 0) return byDate;
      return b.order.compareTo(a.order);
    });
    return candidates.first;
  }

  /// Копирует все записи последнего дня с тренировками, произошедшего
  /// **строго до** указанной даты (по умолчанию — сегодня), на эту дату.
  ///
  /// Возвращает количество добавленных записей. `0`, если у текущего
  /// профиля нет более ранних записей.
  ///
  /// Копии помечаются как «не выполненные» (`isExec = false`). Если на
  /// целевую дату уже есть записи — новые добавляются после них с
  /// продолжающейся нумерацией `order`.
  Future<int> repeatLastWorkout({
    DateTime? targetDate,
    bool onlyIfTargetEmpty = false,
  }) => _mutate<int>(
    touches: [_workoutManager],
    op: () async {
      final target = targetDate ?? DateTime.now();
      final dateStr = DateFormat('yyyy-MM-dd').format(target);

      final profileWorkouts = _workouts
          .where((w) => w.profileId == _currentProfileId)
          .toList();
      if (profileWorkouts.isEmpty) return 0;

      // Защита: не добавлять, если на целевую дату уже есть записи.
      if (onlyIfTargetEmpty) {
        final hasTarget = profileWorkouts.any((w) => w.date == dateStr);
        if (hasTarget) return 0;
      }

      final earlierWorkouts = profileWorkouts
          .where((w) => w.date.compareTo(dateStr) < 0)
          .toList();
      if (earlierWorkouts.isEmpty) return 0;

      final lastDate = earlierWorkouts
          .map((w) => w.date)
          .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);

      final lastDayWorkouts =
          earlierWorkouts.where((w) => w.date == lastDate).toList()
            ..sort((a, b) => a.order.compareTo(b.order));

      if (lastDayWorkouts.isEmpty) return 0;

      // Следующий order на целевой дате.
      final targetWorkouts = profileWorkouts
          .where((w) => w.date == dateStr)
          .toList();
      int nextOrder = targetWorkouts.isEmpty
          ? 1
          : targetWorkouts.map((w) => w.order).reduce((a, b) => a > b ? a : b) +
                1;

      // Копируем.
      final entries = <WorkoutEntry>[];
      for (final w in lastDayWorkouts) {
        entries.add(
          w.copyWith(
            id: 0,
            profileId: _currentProfileId,
            date: dateStr,
            isExec: false,
            // Прогресс по подходам не копируем: копия — новая запись,
            // подходы в ней ещё не выполнены.
            completedSets: 0,
            order: nextOrder++,
          ),
        );
      }
      return await addWorkoutsBatch(entries);
    },
  );

  /// Копирует указанные записи журнала на сегодня.
  ///
  /// Возвращает количество добавленных записей.
  ///
  /// Если на сегодня уже есть записи — новые дописываются после них,
  /// сохраняя исходный хронологический порядок выделенных записей
  /// (сортировка по дате, затем по `order`).
  /// Все копии помечаются `isExec = false`.
  Future<int> repeatSelectedWorkouts(
    List<int> workoutIds, {
    DateTime? targetDate,
  }) => _mutate<int>(
    touches: [_workoutManager],
    op: () async {
      if (workoutIds.isEmpty) return 0;

      final target = targetDate ?? DateTime.now();
      final dateStr = DateFormat('yyyy-MM-dd').format(target);

      // Выделенные записи текущего профиля, в хронологическом порядке.
      final selected =
          _workouts
              .where(
                (w) =>
                    w.profileId == _currentProfileId &&
                    workoutIds.contains(w.id),
              )
              .toList()
            ..sort((a, b) {
              final byDate = a.date.compareTo(b.date);
              if (byDate != 0) return byDate;
              return a.order.compareTo(b.order);
            });

      if (selected.isEmpty) return 0;

      // Следующий order на сегодня.
      final todayWorkouts = _workouts
          .where((w) => w.profileId == _currentProfileId && w.date == dateStr)
          .toList();
      int nextOrder = todayWorkouts.isEmpty
          ? 1
          : todayWorkouts.map((w) => w.order).reduce((a, b) => a > b ? a : b) +
                1;

      // Копируем.
      final entries = <WorkoutEntry>[];
      for (final w in selected) {
        entries.add(
          w.copyWith(
            id: 0,
            profileId: _currentProfileId,
            date: dateStr,
            isExec: false,
            // См. `repeatLastWorkout`: прогресс подходами не копируется.
            completedSets: 0,
            order: nextOrder++,
          ),
        );
      }
      return await addWorkoutsBatch(entries);
    },
  );

  /// Повтор (копирование) выбранных записей на **несколько** дат сразу.
  /// Массовый ввод: все копии строятся и пишутся одним `addWorkoutsBatch` —
  /// одна запись файла, один `notifyListeners`. Копии — `isExec = false`,
  /// прогресс подходами (`completedSets`) не копируется (см. `repeatSelectedWorkouts`).
  /// Выбранные записи упорядочиваются по `(date, order)` — как в
  /// `repeatSelectedWorkouts`, независимо от порядка хранения и `workoutIds`.
  /// Целевые даты сортируются и дедуплицируются; входной список не меняется.
  Future<int> repeatSelectedWorkoutsMulti({
    required List<int> workoutIds,
    required List<DateTime> targetDates,
  }) => _mutate<int>(
    touches: [_workoutManager],
    op: () async {
      final dates = _uniqueSortedDates(targetDates);
      if (dates.isEmpty) return 0;

      final selected = _workouts
          .where(
            (w) =>
                w.profileId == _currentProfileId && workoutIds.contains(w.id),
          )
          .toList()
        ..sort((a, b) {
          final byDate = a.date.compareTo(b.date);
          if (byDate != 0) return byDate;
          return a.order.compareTo(b.order);
        });
      if (selected.isEmpty) return 0;

      // Копируем на каждую дату: order продолжается в пределах (профиль, дата).
      final entries = <WorkoutEntry>[];
      for (final dateStr in dates) {
        int nextOrder = _nextWorkoutOrder(_currentProfileId, dateStr);
        for (final w in selected) {
          entries.add(
            w.copyWith(
              id: 0,
              profileId: _currentProfileId,
              date: dateStr,
              isExec: false,
              // Прогресс по подходам не копируется.
              completedSets: 0,
              order: nextOrder++,
            ),
          );
        }
      }
      return await addWorkoutsBatch(entries);
    },
  );

  /// Повтор (копирование) последней тренировки **строго до** каждой из дат.
  /// Массовый ввод: все копии строятся и пишутся одним `addWorkoutsBatch` —
  /// одна запись файла, один `notifyListeners`. Копии — `isExec = false`,
  /// прогресс подходами (`completedSets`) не копируется (см. `repeatLastWorkout`).
  /// Целевые даты сортируются и дедуплицируются; `order` продолжается
  /// в пределах (текущий профиль, дата).
  Future<int> repeatLastWorkoutMulti({
    List<DateTime>? targetDates = const [],
  }) => _mutate<int>(
    touches: [_workoutManager],
    op: () async {
      final dates = _uniqueSortedDates(targetDates ?? const []);
      if (dates.isEmpty) return 0;

      // Копируем на каждую дату: берём последнюю запись строго до неё.
      final entries = <WorkoutEntry>[];
      for (final dateStr in dates) {
        final profileWorkouts = _workouts
            .where((w) => w.profileId == _currentProfileId)
            .toList();
        if (profileWorkouts.isEmpty) return 0;

        final earlierWorkouts = profileWorkouts
            .where((w) => w.date.compareTo(dateStr) < 0)
            .toList();
        if (earlierWorkouts.isEmpty) continue;

        // Источник — последняя запись строго до даты.
        final lastDate = earlierWorkouts
            .map((w) => w.date)
            .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
        final sourceDay =
            earlierWorkouts.where((w) => w.date == lastDate).toList()
              ..sort((a, b) => a.order.compareTo(b.order));

        // Копируем на целевую дату: order продолжается в пределах (профиль, дата).
        int nextOrder = _nextWorkoutOrder(_currentProfileId, dateStr);
        for (final w in sourceDay) {
          entries.add(
            w.copyWith(
              id: 0,
              profileId: _currentProfileId,
              date: dateStr,
              isExec: false,
              completedSets: 0,
              order: nextOrder++,
            ),
          );
        }
      }
      return await addWorkoutsBatch(entries);
    },
  );

  // ==================== CRUD журнала ====================

  Future<int> addWorkout(WorkoutEntry entry) => _mutate<int>(
    touches: [_workoutManager],
    op: () async {
      final profileId = entry.profileId == -1
          ? _currentProfileId
          : entry.profileId;
      // 04-storage.md: order назначается max(order) + 1 в пределах
      // (profileId, date), если вызывающий не задал свободный order ≥ 1.
      final requestedOrder = entry.order;
      final orderTaken =
          requestedOrder > 0 &&
          _workouts.any(
            (w) =>
                w.profileId == profileId &&
                w.date == entry.date &&
                w.order == requestedOrder,
          );
      final order = requestedOrder > 0 && !orderTaken
          ? requestedOrder
          : _nextWorkoutOrder(profileId, entry.date);
      final withProfile = entry.copyWith(profileId: profileId, order: order);
      final id = await _workoutManager.addEntry(withProfile);
      await refreshWorkouts();
      return id;
    },
  );

  /// Создаёт N записей журнала одним batch-вызовом: одна запись файла
  /// и один `notifyListeners`. Нормализует `profileId == -1` → текущий,
  /// `order == 0` → max+1 в пределах `(profileId, date)` с учётом
  /// предыдущих записей того же batch. Пустой список — no-op.
  ///
  /// Возвращает количество созданных записей.
  Future<int> addWorkoutsBatch(List<WorkoutEntry> entries) => _mutate<int>(
    touches: [_workoutManager],
    op: () async {
      if (entries.isEmpty) return 0;

      final nextOrderCache = <String, int>{};
      final usedOrders = <String, Set<int>>{};
      final normalized = <WorkoutEntry>[];
      for (final e in entries) {
        final profileId = e.profileId == -1 ? _currentProfileId : e.profileId;
        final key = '$profileId|${e.date}';
        final used = usedOrders.putIfAbsent(
          key,
          () => {
            for (final w in _workouts)
              if (w.profileId == profileId && w.date == e.date) w.order,
          },
        );
        var nextOrder =
            nextOrderCache[key] ?? _nextWorkoutOrder(profileId, e.date);
        int order;
        if (e.order > 0 && !used.contains(e.order)) {
          order = e.order;
        } else {
          // order == 0 или явный order уже занят (в БД/раньше в batch):
          // выдаём следующий свободный, чтобы не допустить дубль order.
          order = nextOrder;
          while (used.contains(order)) {
            order++;
          }
        }
        used.add(order);
        if (order >= nextOrder) nextOrder = order + 1;
        nextOrderCache[key] = nextOrder;
        normalized.add(e.copyWith(profileId: profileId, order: order));
      }

      await _workoutManager.addAll(normalized);
      await refreshWorkouts();
      return normalized.length;
    },
  );

  int _nextWorkoutOrder(int profileId, String date) {
    var maxOrder = 0;
    for (final w in _workouts) {
      if (w.profileId == profileId && w.date == date && w.order > maxOrder) {
        maxOrder = w.order;
      }
    }
    return maxOrder + 1;
  }

  /// Уникальные целевые даты (`yyyy-MM-dd`) по возрастанию.
  /// Не мутирует переданный список; дубликаты одной календарной даты
  /// схлопываются, чтобы не получить две копии с одним `order`.
  List<String> _uniqueSortedDates(Iterable<DateTime> dates) {
    return dates
        .map((d) => DateFormat('yyyy-MM-dd').format(d))
        .toSet()
        .toList()
      ..sort();
  }

  Future<void> updateWorkout(int id, WorkoutEntry entry) => _mutateVoid(
    touches: [_workoutManager],
    op: () async {
      final withProfile = entry.profileId == -1
          ? entry.copyWith(id: id, profileId: _currentProfileId)
          : entry;
      await _workoutManager.updateEntry(id, withProfile);
      await refreshWorkouts();
    },
  );

  /// Обновляет N записей журнала одним batch-вызовом: одна запись файла
  /// и один `notifyListeners`. Отсутствующие id пропускаются
  /// (симметрично `DataManager.updateAll`). `profileId == -1`
  /// нормализуется на текущий профиль. Пустой вход — no-op.
  Future<void> updateWorkoutsBatch(Map<int, WorkoutEntry> entries) =>
      _mutateVoid(
        touches: [_workoutManager],
        op: () async {
          if (entries.isEmpty) return;

          final normalized = <int, WorkoutEntry>{};
          for (final e in entries.entries) {
            final w = e.value;
            normalized[e.key] = w.profileId == -1
                ? w.copyWith(profileId: _currentProfileId)
                : w;
          }

          await _workoutManager.updateAll(normalized);
          await refreshWorkouts();
        },
      );

  Future<void> deleteWorkout(int id) => _mutateVoid(
    touches: [_workoutManager],
    op: () async {
      await _workoutManager.deleteEntry(id);
      await refreshWorkouts();
    },
  );

  /// Массовое удаление записей журнала одним batch-вызовом
  /// (одна запись на диск + один notifyListeners).
  Future<void> bulkDeleteWorkouts(List<int> ids) => _mutateVoid(
    touches: [_workoutManager],
    op: () async {
      if (ids.isEmpty) return;
      await _workoutManager.deleteAll(ids);
      await refreshWorkouts();
    },
  );

  /// Восстанавливает запись журнала после Undo, сохраняя её id.
  ///
  /// Если исходный `order` уже занят (например, пока запись была удалена,
  /// на тот же слот добавили новую), восстановленная запись получает
  /// следующий свободный `order` — уникальность `(profileId, date)` важнее.
  Future<void> restoreWorkout(WorkoutEntry entry) => _mutateVoid(
    touches: [_workoutManager],
    op: () async {
      final profileId = entry.profileId == -1
          ? _currentProfileId
          : entry.profileId;
      final requestedOrder = entry.order;
      final orderTaken =
          requestedOrder > 0 &&
          _workouts.any(
            (w) =>
                w.profileId == profileId &&
                w.date == entry.date &&
                w.order == requestedOrder,
          );
      final restored = requestedOrder <= 0 || orderTaken
          ? entry.copyWith(
              profileId: profileId,
              order: _nextWorkoutOrder(profileId, entry.date),
            )
          : (entry.profileId == -1
                ? entry.copyWith(profileId: profileId)
                : entry);
      await _workoutManager.insertEntry(restored);
      await refreshWorkouts();
    },
  );

  // ==================== Настройки ====================

  /// Частично меняет настройки активного профиля.
  ///
  /// Единственный путь изменения настроек «общего назначения»: в
  /// [SettingsPatch] отсутствующее поле означает «не менять», поэтому
  /// устаревший/частичный снимок не может затереть остальные настройки.
  /// Если записи у профиля ещё нет, базой служит `SettingsEntry(id: 0)`:
  /// пустой патч создаёт запись с дефолтами и `profileId` текущего
  /// профиля (seed-семантика), а на существующей записи пустой патч —
  /// no-op.
  ///
  /// Внутренние флаги `workoutTips*` в патч не входят и не меняются:
  /// их пишут только `markDoubleTapSeen` / `markLongPressSeen` /
  /// `dismissWorkoutTips`.
  Future<void> patchSettings(SettingsPatch patch) => _mutateVoid(
    touches: [_settingsManager],
    op: () async {
      final existing = _settingsByProfile[_currentProfileId];
      final base = existing ?? SettingsEntry(id: 0);
      final updated = patch
          .applyTo(base)
          .copyWith(profileId: _currentProfileId);
      if (existing == null) {
        await _settingsManager.addEntry(updated);
      } else {
        await _settingsManager.updateEntry(existing.id, updated);
      }
      await refreshSettings();
    },
  );

  /// Обновляет только флаги отображения метрик на графиках.
  /// Остальные поля SettingsEntry сохраняются из текущей записи профиля.
  ///
  /// Используется экраном прогресса упражнений: там пользователь
  /// переключает чипсы, и это не должно затирать прочие настройки.
  Future<void> saveChartFilterState({
    required bool showWeight,
    required bool showSets,
    required bool showReps,
    required bool showTonnage,
    required bool showOneRM,
    required bool showFiveRM,
  }) => _mutateVoid(
    touches: [_settingsManager],
    op: () async {
      final existing = _settingsByProfile[_currentProfileId];
      final current = existing ?? SettingsEntry(id: 0);
      final updated = current.copyWith(
        profileId: _currentProfileId,
        showWeight: showWeight,
        showSets: showSets,
        showReps: showReps,
        showTonnage: showTonnage,
        showOneRM: showOneRM,
        showFiveRM: showFiveRM,
      );
      if (existing == null) {
        await _settingsManager.addEntry(updated);
      } else {
        await _settingsManager.updateEntry(existing.id, updated);
      }
      await refreshSettings();
    },
  );

  /// Сохраняет только `restDurationSeconds`, не трогая остальные
  /// поля настроек профиля.
  Future<void> saveRestDuration(int seconds) => _mutateVoid(
    touches: [_settingsManager],
    op: () async {
      final existing = _settingsByProfile[_currentProfileId];
      final current = existing ?? SettingsEntry(id: 0);
      final updated = current.copyWith(
        profileId: _currentProfileId,
        restDurationSeconds: seconds,
      );
      if (existing == null) {
        await _settingsManager.addEntry(updated);
      } else {
        await _settingsManager.updateEntry(existing.id, updated);
      }
      await refreshSettings();
    },
  );

  Future<void> clearSettings() => _mutateVoid(
    touches: [_settingsManager],
    op: () async {
      final existing = _settingsByProfile[_currentProfileId];
      if (existing != null) {
        await _settingsManager.deleteEntry(existing.id);
      }
      await refreshSettings();
    },
  );

  /// Отметить, что пользователь выполнил двойной тап в журнале.
  /// Устанавливает только соответствующий флаг, не трогая второй.
  Future<void> markDoubleTapSeen() => _mutateVoid(
    touches: [_settingsManager],
    op: () async {
      final existing = _settingsByProfile[_currentProfileId];
      if (existing != null && existing.workoutTipsDoubleTapSeen) return;

      final current = existing ?? SettingsEntry(id: 0);
      final updated = current.copyWith(
        profileId: _currentProfileId,
        workoutTipsDoubleTapSeen: true,
      );
      if (existing == null) {
        await _settingsManager.addEntry(updated);
      } else {
        await _settingsManager.updateEntry(existing.id, updated);
      }
      await refreshSettings();
    },
  );

  /// Отметить, что пользователь открыл длинное нажатие в журнале.
  Future<void> markLongPressSeen() => _mutateVoid(
    touches: [_settingsManager],
    op: () async {
      final existing = _settingsByProfile[_currentProfileId];
      if (existing != null && existing.workoutTipsLongPressSeen) return;

      final current = existing ?? SettingsEntry(id: 0);
      final updated = current.copyWith(
        profileId: _currentProfileId,
        workoutTipsLongPressSeen: true,
      );
      if (existing == null) {
        await _settingsManager.addEntry(updated);
      } else {
        await _settingsManager.updateEntry(existing.id, updated);
      }
      await refreshSettings();
    },
  );

  /// Явное скрытие подсказки: устанавливает оба флага в true.
  /// Используется при нажатии крестика на плашке.
  Future<void> dismissWorkoutTips() => _mutateVoid(
    touches: [_settingsManager],
    op: () async {
      final existing = _settingsByProfile[_currentProfileId];
      if (existing != null &&
          existing.workoutTipsDoubleTapSeen &&
          existing.workoutTipsLongPressSeen) {
        return;
      }

      final current = existing ?? SettingsEntry(id: 0);
      final updated = current.copyWith(
        profileId: _currentProfileId,
        workoutTipsDoubleTapSeen: true,
        workoutTipsLongPressSeen: true,
      );
      if (existing == null) {
        await _settingsManager.addEntry(updated);
      } else {
        await _settingsManager.updateEntry(existing.id, updated);
      }
      await refreshSettings();
    },
  );

  // ==================== CRUD категорий измерений ====================

  Future<int> addMeasurementCategory(MeasurementCategoryEntry entry) =>
      _mutate<int>(
        touches: [_measurementCategoryManager],
        requireProfile: false,
        op: () async {
          final id = await _measurementCategoryManager.addEntry(entry);
          await refreshMeasurementCategories();
          return id;
        },
      );

  Future<void> updateMeasurementCategory(
    int id,
    MeasurementCategoryEntry entry,
  ) => _mutateVoid(
    touches: [_measurementCategoryManager],
    requireProfile: false,
    op: () async {
      await _measurementCategoryManager.updateEntry(id, entry);
      await refreshMeasurementCategories();
    },
  );

  Future<void> deleteMeasurementCategory(int id) => _mutateVoid(
    touches: [_measurementCategoryManager, _measurementManager],
    requireProfile: false,
    op: () async {
      await _cascade(
        [_measurementManager, _measurementCategoryManager],
        () async {
          // Порядок важен: сначала зависимые измерения, потом категория.
          // На JSON без FK это безразлично, но при переходе на SQLite
          // удаление категории первым шагом оставило бы висячие ссылки
          // или упало на FK. Список измерений вычисляем ДО удаления —
          // после `deleteAll` индексы/состав кэша уже другие.
          final toDelete = _measurements
              .where((m) => m.categoryId == id)
              .map((m) => m.id)
              .toList();
          if (toDelete.isNotEmpty) {
            await _measurementManager.deleteAll(toDelete);
          }
          await _measurementCategoryManager.deleteEntry(id);
          await refreshMeasurementCategories();
          await refreshMeasurements();
        },
      );
    },
  );

  Future<void> bulkDeleteMeasurements(List<int> ids) => _mutateVoid(
    touches: [_measurementManager],
    op: () async {
      if (ids.isEmpty) return;
      await _measurementManager.deleteAll(ids);
      await refreshMeasurements();
    },
  );

  // ==================== CRUD измерений ====================

  Future<int> addMeasurement(MeasurementEntry entry) => _mutate<int>(
    touches: [_measurementManager],
    op: () async {
      final withProfile = entry.profileId == -1
          ? entry.copyWith(profileId: _currentProfileId)
          : entry;
      final id = await _measurementManager.addEntry(withProfile);
      await refreshMeasurements();
      return id;
    },
  );

  Future<void> updateMeasurement(int id, MeasurementEntry entry) => _mutateVoid(
    touches: [_measurementManager],
    op: () async {
      final withProfile = entry.profileId == -1
          ? entry.copyWith(id: id, profileId: _currentProfileId)
          : entry;
      await _measurementManager.updateEntry(id, withProfile);
      await refreshMeasurements();
    },
  );

  Future<void> deleteMeasurement(int id) => _mutateVoid(
    touches: [_measurementManager],
    op: () async {
      await _measurementManager.deleteEntry(id);
      await refreshMeasurements();
    },
  );

  /// Восстанавливает измерение после Undo, сохраняя его id.
  Future<void> restoreMeasurement(MeasurementEntry entry) => _mutateVoid(
    touches: [_measurementManager],
    op: () async {
      await _measurementManager.insertEntry(entry);
      await refreshMeasurements();
    },
  );

  // ==================== CRUD категорий дней ====================

  Future<int> addDayCategory(DayCategoryEntry entry) => _mutate<int>(
    touches: [_dayCategoryManager],
    requireProfile: false,
    op: () async {
      final id = await _dayCategoryManager.addEntry(entry);
      await refreshDayCategories();
      return id;
    },
  );

  Future<void> updateDayCategory(int id, DayCategoryEntry entry) => _mutateVoid(
    touches: [_dayCategoryManager],
    requireProfile: false,
    op: () async {
      await _dayCategoryManager.updateEntry(id, entry);
      await refreshDayCategories();
    },
  );

  Future<void> deleteDayCategory(int id) => _mutateVoid(
    touches: [_dayCategoryManager, _trainingDayManager],
    requireProfile: false,
    op: () async {
      final toUpdate = <int, TrainingDayEntry>{};
      for (final day in _trainingDays) {
        if (day.categoryId == id) {
          toUpdate[day.id] = TrainingDayEntry(
            id: day.id,
            profileId: day.profileId,
            name: day.name,
            exercises: day.exercises,
            categoryId: 0,
            comment: day.comment,
          );
        }
      }
      if (toUpdate.isNotEmpty) {
        await _trainingDayManager.updateAll(toUpdate);
      }
      await _dayCategoryManager.deleteEntry(id);
      await refreshDayCategories();
      await refreshTrainingDays();
    },
  );

  // ===== Общие для всех профилей =====

  /// Возвращает map `id упражнения → является ли оно кардио`.
  /// Построен по текущим `exercises` и `categories`.
  ///
  /// Используется вместо локальных копий `_buildExerciseIsCardio`
  /// в диалогах и экранах.
  Map<int, bool> get exerciseIsCardioMap {
    final categoryCardioMap = {
      for (final c in _categories) c.id: c.cardio == 1,
    };
    return {
      for (final e in _exercises)
        e.id: categoryCardioMap[e.categoryId] ?? false,
    };
  }

  /// Возвращает `true`, если упражнение с указанным id относится
  /// к кардио-категории. `false`, если упражнение не найдено.
  bool isExerciseCardio(int exerciseId) {
    final ex = _exercises.firstWhere(
      (e) => e.id == exerciseId,
      orElse: () => ExerciseEntry(id: 0, name: ''),
    );
    if (ex.id == 0) return false;
    final cat = _categories.firstWhere(
      (c) => c.id == ex.categoryId,
      orElse: () => CategoryEntry(id: 0, name: ''),
    );
    return cat.cardio == 1;
  }

  // ==================== Exchange (репозитории для batch) ====================

  /// Репозитории для `DataImporter.applyImport` (PR4.2). НЕ для UI —
  /// UI использует высокоуровневые `add*/update*/delete*`, которые
  /// подставляют `profileId` и делают `notifyListeners`. Exchange
  /// работает batch-ами через `insertAll/updateAll/deleteAll` и в
  /// конце делает один `reloadAll()`.
  ///
  /// Тип `EntityRepository<dynamic>` (а не `EntityRepository<CategoryEntry>`)
  /// — потому что `DataImporter` применяет секции в общем цикле и
  /// не может знать конкретный `T`. `dynamic` вместо raw типа — чтобы
  /// не ловить `raw_types` lint.
  EntityRepository<dynamic> get categoriesRepository => _categoryManager;
  EntityRepository<dynamic> get dayCategoriesRepository => _dayCategoryManager;
  EntityRepository<dynamic> get measurementCategoriesRepository =>
      _measurementCategoryManager;
  EntityRepository<dynamic> get exercisesRepository => _exerciseManager;
  EntityRepository<dynamic> get trainingDaysRepository => _trainingDayManager;
  EntityRepository<dynamic> get workoutsRepository => _workoutManager;
  EntityRepository<dynamic> get measurementsRepository => _measurementManager;
}
