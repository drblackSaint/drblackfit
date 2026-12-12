import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/icon_picker.dart';
import 'package:flutter/services.dart';

/// Стресс-тесты на изоляцию явных профилей при массовой вставке.
///
/// Проверяется, что запись с `profileId != -1` не «загрязняет» другие профили:
/// записи разных профилей остаются раздельными (нет сливания/переноса), а при
/// большом объёме сохраняется точный count без потери ячеек.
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
    tempDir = await Directory.systemTemp.createTemp('drblackfit_profile_');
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

  group('явные профили', () {
    test('две записи в разных профилях не сливаются и не загрязняют друг друга',
        () async {
      final store = await AppDataStore.createForTesting();
      final currentProfileId = store.currentProfileId;

      // profileId -1 → активный профиль, 7 → явный профиль. Разные ключи (date, exercise).
      final entries = <WorkoutEntry>[
        WorkoutEntry(id: 0, date: '2024-01-01', exerciseId: 1, sets: 3, reps: 10, weight: 20.0, profileId: -1),
        WorkoutEntry(id: 0, date: '2024-01-01', exerciseId: 1, sets: 3, reps: 10, weight: 20.0, profileId: 7),
      ];

      final added = await store.addWorkoutsBatch(entries);
      expect(added, entries.length, reason: 'batch вернул число вставленных записей');

      // Никакого сливания: обе записи сохранились как отдельные.
      expect(store.allWorkouts.length, 2);

      // Активный профиль получил ровно одну запись (profileId -1).
      final active = store.workouts;
      expect(active.length, 1);
      expect(active.single.profileId, currentProfileId, reason: 'workouts — только активный');

      // Явный профиль 7 изолирован и доступен через allWorkouts.
      final explicit = store.allWorkouts.where((w) => w.profileId == 7).toList();
      expect(explicit.length, 1);
    });
  });

  group('масштабируемость', () {
    test('сетка ~5000 записей → точный count, без сливания ячеек и дублей',
        () async {
      final store = await AppDataStore.createForTesting();

      // 10 дат × 5 упражнений × 100 записей = 5000.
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
}
