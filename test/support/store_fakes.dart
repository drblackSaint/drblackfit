import 'dart:async';

import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/base_entry.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/day_category_entry.dart';
import 'package:drblackfit/data/entity_repository.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/measurement_category_entry.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

/// Store на полностью in-memory репозиториях (без диска) — для
/// widget-тестов, где нужен управляемый сбой записи.
///
/// `initialProfileId` обходит `init()`: активный профиль задаётся явно,
/// иначе все `requireProfile`-операции бросили бы
/// `RepositoryNotReadyException`.
AppDataStore buildStoreWithFakes({
  List<ProfileEntry>? profiles,
  int initialProfileId = 1,
  EntityRepository<SettingsEntry>? settingsManager,
  EntityRepository<AppState>? appStateManager,
}) {
  return AppDataStore.withManagers(
    exerciseManager: FakeRepository<ExerciseEntry>(),
    categoryManager: FakeRepository<CategoryEntry>(),
    trainingDayManager: FakeRepository<TrainingDayEntry>(),
    workoutManager: FakeRepository<WorkoutEntry>(),
    settingsManager: settingsManager ?? FakeRepository<SettingsEntry>(),
    measurementCategoryManager: FakeRepository<MeasurementCategoryEntry>(),
    measurementManager: FakeRepository<MeasurementEntry>(),
    dayCategoryManager: FakeRepository<DayCategoryEntry>(),
    profileManager: FakeRepository<ProfileEntry>(
      entries: profiles ??
          [ProfileEntry(id: 1, name: 'Основной')],
    ),
    appStateManager: appStateManager ?? FakeRepository<AppState>(),
    initialProfileId: initialProfileId,
  );
}

/// In-memory `EntityRepository` для `AppDataStore.withManagers`.
///
/// Нужен там, где widget-тест должен получить управляемый store без
/// реального файлового I/O (в fake-async реальный I/O не завершается
/// без `tester.runAsync`). `CorruptionMonitor.refresh` пропускает
/// не-`DataManager`, поэтому диск не трогается вовсе.
class FakeRepository<T extends BaseEntry> implements EntityRepository<T> {
  FakeRepository({List<T> entries = const []}) : _entries = List<T>.of(entries);

  final List<T> _entries;

  @override
  Future<void> init() async {}

  @override
  List<T> getAllEntries() => List.unmodifiable(_entries);

  @override
  Future<int> addEntry(T entry) async {
    _entries.add(entry);
    return entry.id;
  }

  @override
  Future<void> insertEntry(T entry) async {
    _entries.add(entry);
  }

  @override
  Future<void> updateEntry(int id, T entry) async {
    final index = _entries.indexWhere((e) => e.id == id);
    if (index != -1) _entries[index] = entry;
  }

  @override
  Future<void> deleteEntry(int id) async {
    _entries.removeWhere((e) => e.id == id);
  }

  @override
  Future<List<int>> addAll(List<T> entries) async {
    _entries.addAll(entries);
    return entries.map((e) => e.id).toList();
  }

  @override
  Future<void> insertAll(List<dynamic> entries) async {}

  @override
  Future<void> updateAll(Map<int, dynamic> entries) async {}

  @override
  Future<void> deleteAll(List<int> ids) async {}
}

/// Репозиторий, у которого `updateEntry` «висит» на [gate].
///
/// Нужен для реального in-flight сценария: без задержки две записи
/// выполняются в микрозадачах подряд, и guard (например
/// `_executionInFlight` в `WorkoutTable`) не успевает провериться.
/// Пока [gate] не завершён, вызов ждёт; вызовы считаются в [updateCalls]
/// (включая ожидающие).
class GatedRepository<T extends BaseEntry> extends FakeRepository<T> {
  GatedRepository({super.entries});

  Completer<void>? gate;

  int updateCalls = 0;

  @override
  Future<void> updateEntry(int id, T entry) async {
    updateCalls++;
    final g = gate;
    if (g != null) await g.future;
    return super.updateEntry(id, entry);
  }
}

/// Репозиторий, записывающий последовательность операций.
///
/// Нужен для тестов **порядка** каскада: например,
/// `deleteMeasurementCategory` обязан вызвать `deleteAll` измерений
/// раньше `deleteEntry` категории (безопасность при переходе на SQLite).
/// Результат операции — как у [FakeRepository] (in-memory, без I/O).
///
/// `log` можно передать общим для нескольких репозиториев, чтобы
/// сравнивать взаимный порядок вызовов; `label` попадает в каждую
/// запись (`'measurements.deleteAll(10,11)'`).
class RecordingRepository<T extends BaseEntry> extends FakeRepository<T> {
  RecordingRepository({
    super.entries,
    List<String>? log,
    this.label = 'repo',
  }) : log = log ?? <String>[];

  final List<String> log;
  final String label;

  void _record(String op, [List<int>? ids]) {
    final suffix = ids == null ? '' : '(${ids.join(',')})';
    log.add('$label.$op$suffix');
  }

  @override
  Future<int> addEntry(T entry) async {
    _record('addEntry');
    return super.addEntry(entry);
  }

  @override
  Future<void> insertEntry(T entry) async {
    _record('insertEntry');
    return super.insertEntry(entry);
  }

  @override
  Future<void> updateEntry(int id, T entry) async {
    _record('updateEntry', [id]);
    return super.updateEntry(id, entry);
  }

  @override
  Future<void> deleteEntry(int id) async {
    _record('deleteEntry', [id]);
    return super.deleteEntry(id);
  }

  @override
  Future<void> deleteAll(List<int> ids) async {
    _record('deleteAll', ids);
    return super.deleteAll(ids);
  }
}

/// Репозиторий, который умеет «сбросить запись на диск».
///
/// Пока [failWrites] == false работает как обычный in-memory
/// [FakeRepository]; после переключения **синхронно бросает**
/// [RepositoryIoException] из любой операции записи. Синхронный бросок
/// важен для widget-тестов: исключение превращается в обычную
/// microtask-цепочку, которую `pumpAndSettle` гарантированно доводит до
/// конца (в отличие от реального I/O в fake-async).
class FailingRepository<T extends BaseEntry> extends FakeRepository<T> {
  FailingRepository({super.entries, required this.fileName});

  final String fileName;
  bool failWrites = false;

  Never _fail() => throw RepositoryIoException(
        fileName: fileName,
        operation: 'save',
        cause: StateError('симулированный IO-сбой'),
      );

  @override
  Future<int> addEntry(T entry) async {
    if (failWrites) _fail();
    return super.addEntry(entry);
  }

  @override
  Future<void> insertEntry(T entry) async {
    if (failWrites) _fail();
    return super.insertEntry(entry);
  }

  @override
  Future<void> updateEntry(int id, T entry) async {
    if (failWrites) _fail();
    return super.updateEntry(id, entry);
  }

  @override
  Future<void> deleteEntry(int id) async {
    if (failWrites) _fail();
    return super.deleteEntry(id);
  }

  @override
  Future<List<int>> addAll(List<T> entries) async {
    if (failWrites) _fail();
    return super.addAll(entries);
  }

  @override
  Future<void> insertAll(List<dynamic> entries) async {
    if (failWrites) _fail();
    return super.insertAll(entries);
  }

  @override
  Future<void> updateAll(Map<int, dynamic> entries) async {
    if (failWrites) _fail();
    return super.updateAll(entries);
  }

  @override
  Future<void> deleteAll(List<int> ids) async {
    if (failWrites) _fail();
    return super.deleteAll(ids);
  }
}

/// In-memory репозиторий с настоящими batch-операциями и управляемым
/// сбоем записи — для тестов отката каскада.
///
/// [FakeRepository] делает `insertAll`/`updateAll`/`deleteAll` no-op'ами
/// (на этом стоят существующие тесты), поэтому откат на нём не проверить:
/// «данные не изменились» прошло бы и без транзакции. Здесь операции
/// реально меняют `_entries`, а сбой бросается **после** применения к
/// памяти — как `DataManager`: память уже изменена, `_saveData` упал.
class StatefulRepository<T extends BaseEntry> extends FakeRepository<T> {
  StatefulRepository({
    super.entries,
    this.failOnWrite,
    List<String>? log,
    this.label = 'repo',
  }) : log = log ?? <String>[];

  /// Номер write-операции (с 1), на которой бросается
  /// [RepositoryIoException]. `null` — не падает.
  final int? failOnWrite;

  /// Журнал write-операций; можно передать общий на несколько
  /// репозиториев, чтобы проверять порядок отката.
  final List<String> log;
  final String label;

  /// Сколько write-операций прошло через этот репозиторий.
  int writes = 0;

  void _afterWrite(String op) {
    writes++;
    log.add('$label.$op');
    final failAt = failOnWrite;
    if (failAt != null && writes == failAt) {
      throw RepositoryIoException(
        fileName: '$label.$op',
        operation: 'save',
        cause: StateError('симулированный IO-сбой'),
      );
    }
  }

  @override
  Future<int> addEntry(T entry) async {
    final id = await super.addEntry(entry);
    _afterWrite('addEntry');
    return id;
  }

  @override
  Future<void> insertEntry(T entry) async {
    await super.insertEntry(entry);
    _afterWrite('insertEntry');
  }

  @override
  Future<void> updateEntry(int id, T entry) async {
    await super.updateEntry(id, entry);
    _afterWrite('updateEntry');
  }

  @override
  Future<void> deleteEntry(int id) async {
    await super.deleteEntry(id);
    _afterWrite('deleteEntry');
  }

  @override
  Future<List<int>> addAll(List<T> entries) async {
    final ids = await super.addAll(entries);
    _afterWrite('addAll');
    return ids;
  }

  @override
  Future<void> insertAll(List<dynamic> entries) async {
    _entries.addAll(entries.cast<T>());
    _afterWrite('insertAll');
  }

  @override
  Future<void> updateAll(Map<int, dynamic> entries) async {
    for (final e in entries.entries) {
      final index = _entries.indexWhere((x) => x.id == e.key);
      if (index != -1) _entries[index] = e.value as T;
    }
    _afterWrite('updateAll');
  }

  @override
  Future<void> deleteAll(List<int> ids) async {
    final idSet = ids.toSet();
    _entries.removeWhere((e) => idSet.contains(e.id));
    _afterWrite('deleteAll');
  }
}
