import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/workout_grouping.dart';

/// Повтор выбранных записей на несколько дат (занятая + пустая) →
/// `reloadAll` → новый `AppDataStore` (рестарт). Проверяем, что порядок
/// копий и группировка по первому появлению переживают запись/чтение
/// и миграцию `order`.
void main() {
  late Directory tempDir;
  late Future<Directory> Function() originalDirectoryProvider;
  late bool originalPersistChanges;
  late int originalSaveDataCallCount;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    originalDirectoryProvider = DataManager.directoryProvider;
    originalPersistChanges = DataManager.persistChanges;
    originalSaveDataCallCount = DataManager.saveDataCallCount;
    DataManager.persistChanges = true;
    DataManager.saveDataCallCount = 0;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_repeat_it_');
    DataManager.directoryProvider = () async => tempDir;
  });

  tearDown(() async {
    DataManager.directoryProvider = originalDirectoryProvider;
    DataManager.persistChanges = originalPersistChanges;
    DataManager.saveDataCallCount = originalSaveDataCallCount;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test(
      'repeatSelectedWorkoutsMulti → reloadAll → restart: порядок и группы сохраняются',
      () async {
    final store = await AppDataStore.createForTesting();
    final exA = store.exercises[0].id;
    final exB = store.exercises[1].id;
    const sourceDate = '2026-10-10';
    const emptyTarget = '2026-10-11';
    const occupiedTarget = '2026-10-12';

    // Источник: A50(1), B60(2), A70(3); добавляем не хронологически.
    final b2 = await store.addWorkout(WorkoutEntry(
      id: 0, date: sourceDate, exerciseId: exB, sets: 3, reps: 10,
      weight: 60.0, order: 2,
    ));
    final a3 = await store.addWorkout(WorkoutEntry(
      id: 0, date: sourceDate, exerciseId: exA, sets: 3, reps: 10,
      weight: 70.0, order: 3,
    ));
    final a1 = await store.addWorkout(WorkoutEntry(
      id: 0, date: sourceDate, exerciseId: exA, sets: 3, reps: 10,
      weight: 50.0, order: 1,
    ));
    // Занятая цель: B40(order 1).
    await store.addWorkout(WorkoutEntry(
      id: 0, date: occupiedTarget, exerciseId: exB, sets: 3, reps: 10,
      weight: 40.0, order: 1,
    ));

    final added = await store.repeatSelectedWorkoutsMulti(
      workoutIds: [b2, a3, a1],
      targetDates: [DateTime(2026, 10, 12), DateTime(2026, 10, 11)],
    );
    expect(added, 6);

    List<String> snapshot(AppDataStore s) =>
        s.workouts.map((w) => jsonEncode(w.toMap())).toList()..sort();

    List<WorkoutEntry> orderedOn(AppDataStore s, String date) =>
        s.workouts.where((w) => w.date == date).toList()
          ..sort((a, b) {
            final byOrder = a.order.compareTo(b.order);
            return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
          });

    void verify(AppDataStore s) {
      final empty = orderedOn(s, emptyTarget);
      expect(empty.map((w) => w.order).toList(), [1, 2, 3]);
      expect(empty.map((w) => w.exerciseId).toList(), [exA, exB, exA]);
      expect(empty.map((w) => w.weight).toList(), [50.0, 60.0, 70.0]);

      final occupied = orderedOn(s, occupiedTarget);
      expect(occupied.map((w) => w.order).toList(), [1, 2, 3, 4]);
      expect(occupied.map((w) => w.exerciseId).toList(),
          [exB, exA, exB, exA]);
      expect(occupied.map((w) => w.weight).toList(),
          [40.0, 50.0, 60.0, 70.0]);
      expect(occupied.first.weight, 40.0,
          reason: 'существующая запись остаётся первой');

      // Группировка по первому появлению в порядке (order, id).
      final emptyGroups = groupWorkoutEntriesByExercise(empty);
      expect(emptyGroups.map((g) => g.exerciseId).toList(), [exA, exB]);
      expect(emptyGroups.first.items.map((w) => w.weight).toList(),
          [50.0, 70.0]);
      final occupiedGroups = groupWorkoutEntriesByExercise(occupied);
      expect(occupiedGroups.map((g) => g.exerciseId).toList(), [exB, exA]);
      expect(occupiedGroups.first.items.map((w) => w.weight).toList(),
          [40.0, 60.0]);
    }

    verify(store);
    final before = snapshot(store);

    await store.reloadAll();
    expect(snapshot(store), before, reason: 'reloadAll не меняет порядок');
    verify(store);

    // «Рестарт»: новый экземпляр читает те же файлы.
    final restarted = await AppDataStore.createForTesting();
    expect(snapshot(restarted), before,
        reason: 'restart читает тот же порядок');
    verify(restarted);
  });
}
