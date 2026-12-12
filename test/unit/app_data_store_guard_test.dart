import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/base_entry.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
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

/// In-memory репозиторий для `AppDataStore.withManagers`.
///
/// [failOnWrite] — имитация IO-сбоя: любая mutating-операция бросает
/// переданное исключение (`RepositoryIoException` в тесте отката
/// `switchProfile`).
class _FakeRepository<T extends BaseEntry> implements EntityRepository<T> {
  _FakeRepository({List<T> entries = const [], this.failOnWrite})
      : _entries = List<T>.of(entries);

  final List<T> _entries;
  final RepositoryException? failOnWrite;

  Future<void> _write() async {
    final error = failOnWrite;
    if (error != null) throw error;
  }

  @override
  Future<void> init() async {}

  @override
  List<T> getAllEntries() => List.unmodifiable(_entries);

  @override
  Future<int> addEntry(T entry) async {
    await _write();
    _entries.add(entry);
    return entry.id;
  }

  @override
  Future<void> insertEntry(T entry) async {
    await _write();
    _entries.add(entry);
  }

  @override
  Future<void> updateEntry(int id, T entry) async {
    await _write();
    final index = _entries.indexWhere((e) => e.id == id);
    if (index != -1) _entries[index] = entry;
  }

  @override
  Future<void> deleteEntry(int id) async {
    await _write();
    _entries.removeWhere((e) => e.id == id);
  }

  @override
  Future<List<int>> addAll(List<T> entries) async {
    await _write();
    _entries.addAll(entries);
    return entries.map((e) => e.id).toList();
  }

  @override
  Future<void> insertAll(List<dynamic> entries) async {
    await _write();
  }

  @override
  Future<void> updateAll(Map<int, dynamic> entries) async {
    await _write();
  }

  @override
  Future<void> deleteAll(List<int> ids) async {
    await _write();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_guard_');
    DataManager.directoryProvider = () async => tempDir;
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// Bootstrap реального store поверх временной папки с опциональными
  /// предзаписанными файлами (как в `app_data_store_test.dart`).
  Future<AppDataStore> bootstrap({
    Map<String, String> preFiles = const {},
  }) async {
    for (final entry in preFiles.entries) {
      await File('${tempDir.path}/${entry.key}')
          .writeAsString(entry.value);
    }
    return AppDataStore.createForTesting();
  }

  WorkoutEntry workout() => WorkoutEntry(
        id: 0,
        date: '2026-11-03',
        exerciseId: 1,
        sets: 3,
        reps: 10,
        weight: 50.0,
      );

  // ==================== canMutate ====================

  group('canMutate', () {
    test('true при здоровых profiles и выбранном профиле', () async {
      final store = await bootstrap();
      expect(store.currentProfileId, greaterThan(0));
      expect(store.canMutate, isTrue);
      expect(store.canMutateReference, isTrue);
    });

    test('false при карантине profiles, canMutateReference — true', () async {
      final store = await bootstrap(preFiles: {'profiles.json': 'not json'});
      expect(store.canMutate, isFalse);
      expect(
        store.canMutateReference,
        isTrue,
        reason: 'справочники общие и не зависят от активного профиля',
      );
    });

    test('false, если активный профиль не выбран (_currentProfileId == 0)',
        () async {
      final store = await bootstrap(preFiles: {
        'profiles.json': '[{"id":0,"name":"Zero"}]',
      });
      expect(store.currentProfileId, 0);
      expect(store.canMutate, isFalse);
    });
  });

  // ==================== RepositoryNotReadyException ====================

  group('_ensureProfileAvailable — RepositoryNotReadyException', () {
    Future<AppDataStore> storeWithoutActiveProfile() => bootstrap(preFiles: {
          'profiles.json': '[{"id":0,"name":"Zero"}]',
        });

    test('addWorkout при _currentProfileId == 0', () async {
      final store = await storeWithoutActiveProfile();
      await expectLater(
        () => store.addWorkout(workout()),
        throwsA(
          isA<RepositoryNotReadyException>()
              .having((e) => e.reason, 'reason', isNotEmpty),
        ),
      );
    });

    test('markLongPressSeen при _currentProfileId == 0 (requireProfile: true)',
        () async {
      final store = await storeWithoutActiveProfile();
      await expectLater(
        () => store.markLongPressSeen(),
        throwsA(isA<RepositoryNotReadyException>()),
      );
    });
  });

  // ==================== Карантин profiles ====================

  group('карантин profiles блокирует profile-scoped мутации', () {
    Future<AppDataStore> quarantinedProfiles() =>
        bootstrap(preFiles: {'profiles.json': 'not json'});

    test('switchProfile бросает RepositoryQuarantinedException', () async {
      final store = await quarantinedProfiles();
      final before = store.currentProfileId;

      await expectLater(
        () => store.switchProfile(1),
        throwsA(
          isA<RepositoryQuarantinedException>()
              .having((e) => e.fileName, 'fileName', 'profiles.json'),
        ),
      );
      expect(store.currentProfileId, before,
          reason: 'карантин — явная ошибка, состояние не меняется');
    });

    test('deleteWorkout бросает RepositoryQuarantinedException', () async {
      final store = await quarantinedProfiles();
      await expectLater(
        () => store.deleteWorkout(1),
        throwsA(isA<RepositoryQuarantinedException>()),
      );
    });

    test('clearSettings бросает RepositoryQuarantinedException', () async {
      final store = await quarantinedProfiles();
      await expectLater(
        () => store.clearSettings(),
        throwsA(isA<RepositoryQuarantinedException>()),
      );
    });

    test('updateWorkoutsBatch бросает RepositoryQuarantinedException',
        () async {
      final store = await quarantinedProfiles();
      await expectLater(
        () => store.updateWorkoutsBatch({1: workout()}),
        throwsA(isA<RepositoryQuarantinedException>()),
      );
    });

    test('markLongPressSeen бросает RepositoryQuarantinedException', () async {
      final store = await quarantinedProfiles();
      await expectLater(
        () => store.markLongPressSeen(),
        throwsA(isA<RepositoryQuarantinedException>()),
      );
    });
  });

  // ==================== switchProfile: откат ====================

  group('switchProfile — откат _currentProfileId при ошибке _saveAppState', () {
    test('RepositoryIoException → id возвращается к прежнему', () async {
      final store = AppDataStore.withManagers(
        exerciseManager: _FakeRepository<ExerciseEntry>(),
        categoryManager: _FakeRepository<CategoryEntry>(),
        trainingDayManager: _FakeRepository<TrainingDayEntry>(),
        workoutManager: _FakeRepository<WorkoutEntry>(),
        settingsManager: _FakeRepository<SettingsEntry>(),
        measurementCategoryManager:
            _FakeRepository<MeasurementCategoryEntry>(),
        measurementManager: _FakeRepository<MeasurementEntry>(),
        dayCategoryManager: _FakeRepository<DayCategoryEntry>(),
        profileManager: _FakeRepository<ProfileEntry>(entries: [
          ProfileEntry(id: 1, name: 'A'),
          ProfileEntry(id: 2, name: 'B'),
        ]),
        appStateManager: _FakeRepository<AppState>(
          failOnWrite: const RepositoryIoException(
            fileName: 'app_state.json',
            operation: 'save',
          ),
        ),
      );
      await store.refreshProfiles();
      expect(store.currentProfileId, 0);

      await expectLater(
        () => store.switchProfile(2),
        throwsA(isA<RepositoryIoException>()),
      );
      expect(store.currentProfileId, 0,
          reason: 'запись не удалась — in-memory состояние откатано');
    });

    test('успешное переключение сохраняет id', () async {
      final store = AppDataStore.withManagers(
        exerciseManager: _FakeRepository<ExerciseEntry>(),
        categoryManager: _FakeRepository<CategoryEntry>(),
        trainingDayManager: _FakeRepository<TrainingDayEntry>(),
        workoutManager: _FakeRepository<WorkoutEntry>(),
        settingsManager: _FakeRepository<SettingsEntry>(),
        measurementCategoryManager:
            _FakeRepository<MeasurementCategoryEntry>(),
        measurementManager: _FakeRepository<MeasurementEntry>(),
        dayCategoryManager: _FakeRepository<DayCategoryEntry>(),
        profileManager: _FakeRepository<ProfileEntry>(entries: [
          ProfileEntry(id: 1, name: 'A'),
          ProfileEntry(id: 2, name: 'B'),
        ]),
        appStateManager: _FakeRepository<AppState>(),
      );
      await store.refreshProfiles();

      await store.switchProfile(2);
      expect(store.currentProfileId, 2);
    });
  });
}
