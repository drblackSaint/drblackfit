import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/icon_picker.dart';
import 'package:flutter/services.dart';

/// Стресс-тесты на объём данных журнала тренировок.
///
/// Ядро CRUD уже покрыто сотнями unit-тестов; здесь проверяется, что при
/// тысячах записей (реалистичный сценарий для оффлайн-дневника) сохраняются
/// инварианты: целостность счётчика, нормализация `order` по ключу
/// `(profileId, date)`, изоляция профилей и корректная фильтрация по дате.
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
    // Порядок как в app_data_store_test: tempDir → directoryProvider → мокаем
    // path_provider → затем initIconPicker (он вызывает канал).
    originalDirectoryProvider = DataManager.directoryProvider;
    originalPersistChanges = DataManager.persistChanges;
    originalSaveDataCallCount = DataManager.saveDataCallCount;
    DataManager.saveDataCallCount = 0;
    DataManager.persistChanges = true;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_volume_');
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

  // ==================== Целостность счётчика при массовом вставке ====================

  group('целостность при ~3000 записях', () {
    test('batch-вставка тысяч записей → точный count, без потерь/дублей',
        () async {
      final store = await AppDataStore.createForTesting();
      final currentProfileId = store.currentProfileId;

      // Сетка: 5 дат × 6 упражнений × 100 записей = 3000.
      const numDates = 5;
      const numExercises = 6;
      const perCell = 100;
      final total = numDates * numExercises * perCell;

      final dates = <DateTime>[
        DateTime(2024, 1, 1),
        DateTime(2024, 2, 15),
        DateTime(2024, 3, 1),
        DateTime(2024, 6, 20),
        DateTime(2024, 12, 31),
      ];

      // Распределяем profileId по трём «профилям»: текущий (-1) и два
      // явных (id 7, 8). Это проверяет изоляцию профилей при массовом входе.
      final otherProfiles = [7, 8];

      final entries = <WorkoutEntry>[];
      for (var d = 0; d < numDates; d++) {
        for (var e = 0; e < numExercises; e++) {
          for (var i = 0; i < perCell; i++) {
            final profileId =
                d == 0 ? -1 : otherProfiles[(d + e) % otherProfiles.length];
            entries.add(WorkoutEntry(
              id: 0, // order==0 → нормализуется max+1 по (profileId,date)
              date: DateFormat('yyyy-MM-dd').format(dates[d]),
              exerciseId: e + 1,
              sets: 3,
              reps: 10,
              weight: 20.0,
              profileId: profileId,
            ));
          }
        }
      }

      final added = await store.addWorkoutsBatch(entries);
      expect(added, total, reason: 'batch вернул число вставленных записей');

      // Целостность после refresh(): ни одной потерянной/лишней.
      expect(store.allWorkouts.length, total);

      // Записи с profileId == -1 нормализуются к активному профилю; остальные
      // остаются в своих профилях (7/8). `workouts` — только активный профиль.
      final expectedActive = entries.where((w) => w.profileId == -1).length;
      expect(store.workouts.length, expectedActive);
      for (final w in store.workouts) {
        expect(w.profileId, currentProfileId, reason: 'workouts — только активный');
      }

      // Изоляция профилей: записи 7/8 не попадают в workouts активного профиля.
      final stray = store.allWorkouts.where((w) => w.profileId != -1 && w.profileId != currentProfileId).toList();
      expect(stray.length, total - expectedActive);
    });

    test('order==0 → max+1 по (profileId,date); уникальность order в ячейке',
        () async {
      final store = await AppDataStore.createForTesting();

      // Одна дата, 4 упражнения × 5 записей = 20 записей с order==0.
      final dateStr = DateFormat('yyyy-MM-dd').format(DateTime(2024, 5, 1));
      final entries = <WorkoutEntry>[];
      for (var e = 0; e < 4; e++) {
        for (var i = 0; i < 5; i++) {
          entries.add(WorkoutEntry(
            id: 0,
            date: dateStr,
            exerciseId: e + 1,
            sets: 3,
            reps: 10,
            weight: 20.0,
          ));
        }
      }
      await store.addWorkoutsBatch(entries);

      // В пределах (currentProfileId, date) — 20 записей с order 1..20.
      final inDay = store.workouts.where((w) => w.date == dateStr).toList();
      expect(inDay.length, 20);
      final orders = inDay.map((w) => w.order).toList()..sort();
      expect(orders, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20]);

      // Никаких дубликатов (profileId, date, order).
      final keys = inDay.map((w) => '${w.profileId}|${w.date}|${w.order}').toSet();
      expect(keys.length, 20);
    });

    test('явные order > 0 сохраняются; implicit получают уникальные порядковые числа',
        () async {
      final store = await AppDataStore.createForTesting();
      final dateStr = DateFormat('yyyy-MM-dd').format(DateTime(2024, 7, 1));

      // Смешанный batch: implicit + явные order=5.
      final entries = <WorkoutEntry>[
        WorkoutEntry(id: 0, date: dateStr, exerciseId: 1, sets: 3, reps: 10, weight: 20),
        WorkoutEntry(id: 0, date: dateStr, exerciseId: 1, sets: 3, reps: 10, weight: 20),
        WorkoutEntry(
          id: 0,
          date: dateStr,
          exerciseId: 1,
          sets: 3,
          reps: 10,
          weight: 20,
          order: 5, // явное — должно сохраниться
        ),
        WorkoutEntry(
          id: 0,
          date: dateStr,
          exerciseId: 1,
          sets: 3,
          reps: 10,
          weight: 20,
          order: 5, // ещё одно явное 5 → тоже сохраняется
        ),
      ];
      await store.addWorkoutsBatch(entries);

      final inDay = store.workouts.where((w) => w.date == dateStr).toList();
      expect(inDay.length, 4);

      // Явные order > 0 сохраняются.
      final explicitOrders = inDay.where((w) => w.order == 5).map((w) => w.order).toList();
      expect(explicitOrders.length, 2, reason: 'оба явных order=5 сохранены');

      // Implicit записи (без явного order) получили уникальные порядковые числа >= 1.
      final implicit = inDay.where((w) => w.order != 5).toList();
      expect(implicit.length, 2);
      expect(implicit.map((w) => w.order).toSet().length, 2, reason: 'implicit order уникальны');
      expect(implicit.every((w) => w.order >= 1), isTrue);
    });

    test('фильтрация по диапазону дат верна при тысячах записей', () async {
      final store = await AppDataStore.createForTesting();

      // 10 дат × 3 упражнения × 50 = 1500.
      final dates = [
        DateTime(2024, 1, 1),
        DateTime(2024, 1, 8),
        DateTime(2024, 1, 15),
        DateTime(2024, 1, 22),
        DateTime(2024, 1, 29),
        DateTime(2024, 2, 5),
        DateTime(2024, 2, 12),
        DateTime(2024, 2, 19),
        DateTime(2024, 2, 26),
        DateTime(2024, 3, 4),
      ];
      final entries = <WorkoutEntry>[];
      for (final d in dates) {
        for (var e = 0; e < 3; e++) {
          for (var i = 0; i < 50; i++) {
            entries.add(WorkoutEntry(
              id: 0,
              date: DateFormat('yyyy-MM-dd').format(d),
              exerciseId: e + 1,
              sets: 3,
              reps: 10,
              weight: 20.0,
            ));
          }
        }
      }
      await store.addWorkoutsBatch(entries);

      final all = store.allWorkouts;
      expect(all.length, 1500);

      // Ground truth — ручной where по строке даты (формат yyyy-MM-dd).
      for (final d in dates) {
        final key = DateFormat('yyyy-MM-dd').format(d);
        expect(all.where((w) => w.date == key).length, 150);
      }

      // Диапазон [2024-01-15 .. 2024-02-19] (включительно) → 6 дат × 150.
      final start = DateFormat('yyyy-MM-dd').format(DateTime(2024, 1, 15));
      final end = DateFormat('yyyy-MM-dd').format(DateTime(2024, 2, 19));
      final inRange = all.where((w) {
        final d = DateTime.parse(w.date);
        // DateTime comparison operators aren't defined on this SDK; use compareTo().
        return d.compareTo(DateTime.parse(start)) >= 0 &&
            d.compareTo(DateTime.parse(end)) <= 0;
      }).toList();
      expect(inRange.length, 6 * 150);

      // Сортировка по дате стабильна и монотонна.
      final sorted = [...inRange]..sort((a, b) => a.date.compareTo(b.date));
      expect(sorted.map((w) => w.date).toList(), inRange.map((w) => w.date).toList());
    });

    test('timing: массовая вставка ~3000 записей укладывается в разумный лимит',
        () async {
      final store = await AppDataStore.createForTesting();

      // 5 дат × 6 упражнений × 100 = 3000.
      final dates = [
        DateTime(2024, 1, 1),
        DateTime(2024, 2, 15),
        DateTime(2024, 3, 1),
        DateTime(2024, 6, 20),
        DateTime(2024, 12, 31),
      ];
      final entries = <WorkoutEntry>[];
      for (final d in dates) {
        for (var e = 0; e < 6; e++) {
          for (var i = 0; i < 100; i++) {
            entries.add(WorkoutEntry(
              id: 0,
              date: DateFormat('yyyy-MM-dd').format(d),
              exerciseId: e + 1,
              sets: 3,
              reps: 10,
              weight: 20.0,
            ));
          }
        }
      }

      final sw = Stopwatch()..start();
      final added = await store.addWorkoutsBatch(entries);
      // Capture elapsed before stop(): on this SDK Stopwatch.stop() returns void.
      final elapsed = sw.elapsed;
      sw.stop();

      expect(added, 3000);
      // Регресс-лимит: операция должна завершиться быстро (одна запись файла +
      // один refresh). При O(n²) или лишнем re-read это уйдёт за минуты.
      expect(elapsed, lessThan(Duration(seconds: 20)));
    });
  });

  group('масштабируемость чтения', () {
    test('getAllEntries на ~5000 записях не падает и возвращает все',
        () async {
      final store = await AppDataStore.createForTesting();

      // 10 дат × 5 упражнений × 100 = 5000.
      final dates = List<DateTime>.generate(10, (i) => DateTime(2024, 1, 1 + i));
      final entries = <WorkoutEntry>[];
      for (final d in dates) {
        for (var e = 0; e < 5; e++) {
          for (var i = 0; i < 100; i++) {
            entries.add(WorkoutEntry(
              id: 0,
              date: DateFormat('yyyy-MM-dd').format(d),
              exerciseId: e + 1,
              sets: 3,
              reps: 10,
              weight: 20.0,
            ));
          }
        }
      }
      await store.addWorkoutsBatch(entries);

      final all = store.allWorkouts;
      expect(all.length, 5000);
      // Каждая ячейка (дата, упражнение) содержит ровно 100 записей — ни одна не слилась/не потерялась.
      final counts = <String, int>{};
      for (final w in all) {
        final key = '${w.date}|${w.exerciseId}';
        counts[key] = (counts[key] ?? 0) + 1;
      }
      expect(counts.values.every((c) => c == 100), isTrue);

      // Чтение через репозиторий (getAllEntries — синхронный) согласовано с геттером.
      final viaRepo = store.workoutsRepository.getAllEntries();
      expect(viaRepo.length, 5000);
    });
  });
}
