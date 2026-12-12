import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/icon_picker.dart';
import 'package:flutter/services.dart';

/// Стресс-тесты на целостность массовой вставки записей (`addWorkoutsBatch`).
///
/// Ядро CRUD уже покрыто сотнями unit-тестов; здесь проверяется, что при
/// тысячах записей сохраняются инварианты: точный счётчик вставленных записей,
/// отсутствие сливания/потери ячеек и уникальность ключа `(profileId, date)`.
///
/// Store — реальный дисковый (`AppDataStore.createForTesting()`), поэтому
/// exercised путь записи/чтения файлов, а не in-memory фэк.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late Future<Directory> Function() originalDirectoryProvider;
  late bool originalPersistChanges;
  late int originalSaveDataCallCount;

  setUp(() async {
    // Порядок как в data_volume_stress_test: tempDir → directoryProvider → мокаем
    // path_provider → затем initIconPicker (он вызывает канал).
    originalDirectoryProvider = DataManager.directoryProvider;
    originalPersistChanges = DataManager.persistChanges;
    originalSaveDataCallCount = DataManager.saveDataCallCount;
    DataManager.saveDataCallCount = 0;
    DataManager.persistChanges = true;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_batch_');
    DataManager.directoryProvider = () async => tempDir;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        if (methodCall.method == 'getApplicationDocumentsDirectory') {
          return tempDir.path;
        }
        return null;
      },
    );
    await initIconPicker(); // Кэш путей иконок для icon_picker.
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    DataManager.directoryProvider = originalDirectoryProvider;
    DataManager.persistChanges = originalPersistChanges;
    DataManager.saveDataCallCount = originalSaveDataCallCount;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('массовая вставка с профилем по умолчанию', () {
    test('сетка ~5000 записей → точный count, без сливания ячеек и дублей',
        () async {
      final store = await AppDataStore.createForTesting();

      // Сетка: 10 дат × 5 упражнений × 100 записей = 5000.
      final dates = List<DateTime>.generate(10, (i) => DateTime(2024, 1, 1 + i));
      final entries = <WorkoutEntry>[];
      for (final d in dates) {
        for (var e = 0; e < 5; e++) {
          for (var i = 0; i < 100; i++) {
            entries.add(WorkoutEntry(id: 0, date: DateFormat('yyyy-MM-dd').format(d), exerciseId: e + 1, sets: 3, reps: 10, weight: 20.0));
          }
        }
      }

      final added = await store.addWorkoutsBatch(entries);
      expect(added, entries.length, reason: 'batch вернул число вставленных записей');

      // Ни одной потерянной/лишней записи после refresh().
      expect(store.allWorkouts.length, entries.length);

      // Уникальность по ключу (profileId, date, exerciseId): 10 дат × 5 упражнений.
      final keys = store.allWorkouts.map((w) => '${w.profileId}|${w.date}|${w.exerciseId}').toSet();
      expect(keys.length, dates.length * 5);

    });
  });

  group('массовая вставка с явными профилями', () {
    test('профили изолированы: -1 → активный, остальные остаются в своих профилях',
        () async {
      final store = await AppDataStore.createForTesting();
      final currentProfileId = store.currentProfileId;

      // 2 даты × 6 упражнений × 100 записей = 1200. profileId: -1 (активный) или
      // явные 7/8 по чётности упражнения на второй дате.
      final otherProfiles = [7, 8];
      final dates = <DateTime>[DateTime(2024, 1, 1), DateTime(2024, 2, 15)];
      final entries = <WorkoutEntry>[];
      for (final d in dates) {
        for (var e = 0; e < 6; e++) {
          for (var i = 0; i < 100; i++) {
            final profileId = d == DateTime(2024, 1, 1) ? -1 : otherProfiles[e % 2];
            entries.add(WorkoutEntry(id: 0, date: DateFormat('yyyy-MM-dd').format(d), exerciseId: e + 1, sets: 3, reps: 10, weight: 20.0, profileId: profileId));
          }
        }
      }

      final added = await store.addWorkoutsBatch(entries);
      expect(added, entries.length, reason: 'batch вернул число вставленных записей');

      // Итог: ни одной потерянной/лишней.
      expect(store.allWorkouts.length, entries.length);

      // Записи с profileId == -1 нормализуются к активному профилю (600 шт.).
      final expectedActive = entries.where((w) => w.profileId == -1).length;
      expect(expectedActive, 600);
      expect(store.workouts.length, expectedActive, reason: 'workouts — только активный профиль');
      for (final w in store.workouts) {
        expect(w.profileId, currentProfileId, reason: 'workouts — только активный');
      }

      // Явные профили 7/8 изолированы и не попадают в workouts активного профиля.
      final explicit = entries.where((w) => w.profileId != -1).length;
      expect(explicit, 600);
      final stray = store.allWorkouts.where((w) => w.profileId != currentProfileId && w.profileId != -1).toList();
      expect(stray.length, explicit);
    });
  });
}
