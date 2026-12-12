import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

/// Полный пользовательский workflow: тренировочный день → batch-записи
/// → редактирование → swap → новое упражнение + запись с ним → toggle
/// isExec → удаление (одиночное + bulk) → reloadAll / restart.
///
/// **Зачем:** unit-тесты покрывают каждый метод изолированно, но не
/// последовательность + restart. Инцидент 2026-11-04 (пользователь
/// завёл 7 записей, удалил 1, после restart увидел 4) не воспроизвёлся
/// в изоляции — он проявляется только в связке «шаги + restart».
///
/// **Ключевые регрессы, которые этот тест ловит:**
///  * запись пропала после restart при валидных exerciseId (orphan
///    cleanup не должен трогать валидные ссылки);
///  * запись с новым exerciseId не «повисает» (race addExercise →
///    addWorkout);
///  * `reloadAll` не теряет записи при миграциях (`order` с пропусками
///    после удаления → нормализуется 1..N в `reloadAll`, но **не** в
///    обычном `init`: миграции skip при `schemaVersion == current`);
///  * `bulkDeleteWorkouts` не удаляет лишнего.
///
/// **Что НЕ покрывает:** race addExercise → addWorkout без await (это
/// UI-уровень, нужен widget-тест с _DelayedRepository; отдельная задача).
void main() {
  late Directory tempDir;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    DataManager.persistChanges = true;
    DataManager.saveDataCallCount = 0;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_uw_');
    DataManager.directoryProvider = () async => tempDir;
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// Собирает training day из N первых упражнений store.
  /// Возвращает (dayId, [planned], [workout-entries для from-day]).
  Future<
      ({
        int dayId,
        List<PlannedExercise> planned,
      })> seedTrainingDay(
    AppDataStore store, {
    int count = 8,
    String date = '2026-11-04',
  }) async {
    final exerciseIds =
        store.exercises.take(count).map((e) => e.id).toList();
    expect(exerciseIds.length, count,
        reason: 'в store должно быть >= $count упражнений');

    final planned = <PlannedExercise>[
      for (var i = 0; i < count; i++)
        PlannedExercise(
          id: 0,
          exerciseId: exerciseIds[i],
          sets: 3,
          reps: 12,
          weight: 50.0,
          position: i + 1,
        ),
    ];
    final dayId = await store.addTrainingDay(TrainingDayEntry(
      id: 0,
      name: 'Тестовый день',
      exercises: planned,
    ));
    return (dayId: dayId, planned: planned);
  }

  /// from-day: N WorkoutEntry из planned. `order: 0` → batch назначит
  /// последовательно 1..N.
  List<WorkoutEntry> fromDay(
    List<PlannedExercise> planned, {
    String date = '2026-11-04',
  }) =>
      [
        for (final p in planned)
          WorkoutEntry(
            id: 0,
            date: date,
            exerciseId: p.exerciseId,
            sets: p.sets,
            reps: p.reps,
            weight: p.weight,
            order: 0,
          ),
      ];

  test(
    'user workflow в одной сессии: 8 → swap → +1 новое упражнение → '
    'toggle → −1 single → −2 bulk → reloadAll → 6',
    () async {
      final store = await AppDataStore.createForTesting();
      const date = '2026-11-04';

      // ──────────────────────────────────────────────────────────
      // 1. Тренировочный день + from-day (8 записей, batch)
      // ──────────────────────────────────────────────────────────
      final seed = await seedTrainingDay(store);
      final added = await store.addWorkoutsBatch(fromDay(seed.planned));
      expect(added, 8);
      expect(
        store.workouts.where((w) => w.date == date).length,
        8,
      );

      // ──────────────────────────────────────────────────────────
      // 2. updateWorkout — изменить вес у первой (order=1)
      // ──────────────────────────────────────────────────────────
      final first =
          store.workouts.firstWhere((w) => w.date == date && w.order == 1);
      await store.updateWorkout(
        first.id,
        WorkoutEntry(
          id: first.id,
          profileId: first.profileId,
          date: first.date,
          exerciseId: first.exerciseId,
          sets: 4,
          reps: 10,
          weight: 55.0,
          order: first.order,
        ),
      );
      final firstAfter =
          store.workouts.firstWhere((w) => w.id == first.id);
      expect(firstAfter.weight, 55.0);
      expect(firstAfter.sets, 4);
      expect(firstAfter.reps, 10);

      // ──────────────────────────────────────────────────────────
      // 3. updateWorkoutsBatch — swap order 2 ↔ 3
      // ──────────────────────────────────────────────────────────
      final w2 =
          store.workouts.firstWhere((w) => w.date == date && w.order == 2);
      final w3 =
          store.workouts.firstWhere((w) => w.date == date && w.order == 3);
      await store.updateWorkoutsBatch({
        w2.id: WorkoutEntry(
          id: w2.id,
          profileId: w2.profileId,
          date: w2.date,
          exerciseId: w2.exerciseId,
          sets: w2.sets,
          reps: w2.reps,
          weight: w2.weight,
          order: 3,
          isExec: w2.isExec,
        ),
        w3.id: WorkoutEntry(
          id: w3.id,
          profileId: w3.profileId,
          date: w3.date,
          exerciseId: w3.exerciseId,
          sets: w3.sets,
          reps: w3.reps,
          weight: w3.weight,
          order: 2,
          isExec: w3.isExec,
        ),
      });
      expect(
        store.workouts.firstWhere((w) => w.id == w2.id).order,
        3,
      );
      expect(
        store.workouts.firstWhere((w) => w.id == w3.id).order,
        2,
      );

      // ──────────────────────────────────────────────────────────
      // 4. addExercise — новое упражнение
      // ──────────────────────────────────────────────────────────
      final newExId = await store.addExercise(
        ExerciseEntry(id: 0, name: 'Новое упражнение', categoryId: 0),
      );
      expect(newExId, greaterThan(0));
      expect(store.exercises.any((e) => e.id == newExId), isTrue);

      // ──────────────────────────────────────────────────────────
      // 5. addWorkout с новым упражнением (order = max+1)
      // ──────────────────────────────────────────────────────────
      final newWorkoutId = await store.addWorkout(WorkoutEntry(
        id: 0,
        date: date,
        exerciseId: newExId,
        sets: 3,
        reps: 10,
        weight: 20.0,
      ));
      expect(newWorkoutId, greaterThan(0));
      expect(store.workouts.where((w) => w.date == date).length, 9);

      // ──────────────────────────────────────────────────────────
      // 6. toggle isExec на двух записях (order=1, order=2)
      // ──────────────────────────────────────────────────────────
      final toggleTargets = store.workouts
          .where((w) => w.date == date && (w.order == 1 || w.order == 2))
          .toList();
      expect(toggleTargets.length, 2);
      final toggledIds = <int>[];
      for (final w in toggleTargets) {
        await store.updateWorkout(
          w.id,
          WorkoutEntry(
            id: w.id,
            profileId: w.profileId,
            date: w.date,
            exerciseId: w.exerciseId,
            sets: w.sets,
            reps: w.reps,
            weight: w.weight,
            order: w.order,
            isExec: true,
          ),
        );
        toggledIds.add(w.id);
      }
      for (final id in toggledIds) {
        expect(
          store.workouts.firstWhere((w) => w.id == id).isExec,
          isTrue,
        );
      }

      // ──────────────────────────────────────────────────────────
      // 7. Удаление: одна одиночная + две bulk
      // ──────────────────────────────────────────────────────────
      final singleDel = store.workouts
          .firstWhere((w) => w.date == date && w.order == 4);
      final bulkDel = store.workouts
          .where((w) => w.date == date && (w.order == 5 || w.order == 6))
          .toList();
      expect(bulkDel.length, 2);

      await store.deleteWorkout(singleDel.id);
      await store.bulkDeleteWorkouts(
        bulkDel.map((w) => w.id).toList(),
      );

      expect(store.workouts.where((w) => w.date == date).length, 6);

      // ──────────────────────────────────────────────────────────
      // 8. reloadAll — миграции, пересоздание менеджеров
      // ──────────────────────────────────────────────────────────
      await store.reloadAll();

      // ──────────────────────────────────────────────────────────
      // 9. Проверки
      // ──────────────────────────────────────────────────────────
      final finalWorkouts =
          store.workouts.where((w) => w.date == date).toList();
      expect(finalWorkouts.length, 6,
          reason: '8 + 1 (новое) - 1 (single) - 2 (bulk) = 6');

      // 9а. Все exerciseId валидны — orphan cleanup не должен ничего
      //     был удалить.
      final validExerciseIds =
          store.exercises.map((e) => e.id).toSet();
      for (final w in finalWorkouts) {
        expect(
          validExerciseIds.contains(w.exerciseId),
          isTrue,
          reason: 'workout id=${w.id} ссылается на несуществующий '
              'exerciseId=${w.exerciseId}',
        );
      }

      // 9б. order нормализован 1..6 — потому что здесь `reloadAll()`
      //     прогоняет миграции force. На обычном `init()` (см. тест 2)
      //     order НЕ нормализуется, если schemaVersion == current.
      final orders = finalWorkouts.map((w) => w.order).toList()..sort();
      expect(orders, [1, 2, 3, 4, 5, 6]);

      // 9в. isExec сохранился у двух записей (order=1 и order=2
      //     до swap — id toggledIds не должны были удалиться).
      for (final id in toggledIds) {
        final w = finalWorkouts.where((w) => w.id == id).toList();
        expect(w.length, 1,
            reason: 'toggled workout id=$id пропал после reloadAll');
        expect(w.single.isExec, isTrue,
            reason: 'isExec=true не сохранился у id=$id');
      }

      // 9г. Новое упражнение на месте, запись с ним на месте.
      expect(store.exercises.any((e) => e.id == newExId), isTrue);
      expect(
        finalWorkouts.any((w) => w.exerciseId == newExId),
        isTrue,
        reason: 'запись с новым упражнением id=$newExId пропала',
      );

      // 9д. Редактирование веса сохранилось.
      final edited = finalWorkouts.firstWhere((w) => w.id == first.id);
      expect(edited.weight, 55.0);
      expect(edited.sets, 4);

      // 9е. Recovery-слой не при делах: нет pending, нет карантинов.
      expect(store.hasAnyPendingRecovery, isFalse);
      expect(store.corruptionCache, isEmpty);
    },
  );

  test(
    'user workflow с restart между сессиями: каждая сессия видит все '
    'записи предыдущей, ни одна не теряется',
    () async {
      const date = '2026-11-04';

      // ──────────────────────────────────────────────────────────
      // Сессия 1: training day + from-day (8 записей) + edit
      // ──────────────────────────────────────────────────────────
      final store1 = await AppDataStore.createForTesting();
      final seed = await seedTrainingDay(store1);
      final added = await store1.addWorkoutsBatch(fromDay(seed.planned));
      expect(added, 8);

      final first =
          store1.workouts.firstWhere((w) => w.date == date && w.order == 1);
      await store1.updateWorkout(
        first.id,
        WorkoutEntry(
          id: first.id,
          profileId: first.profileId,
          date: first.date,
          exerciseId: first.exerciseId,
          sets: 4,
          reps: 10,
          weight: 55.0,
          order: first.order,
        ),
      );

      final countBeforeRestart1 =
          store1.workouts.where((w) => w.date == date).length;
      expect(countBeforeRestart1, 8);

      // ──────────────────────────────────────────────────────────
      // Restart 1
      // ──────────────────────────────────────────────────────────
      final store2 = await AppDataStore.createForTesting();
      final afterRestart1 =
          store2.workouts.where((w) => w.date == date).toList();
      expect(
        afterRestart1.length,
        countBeforeRestart1,
        reason: 'restart не должен терять записи при валидных ссылках',
      );
      // Все exerciseId валидны — orphan cleanup не должен был
      // ничего удалить.
      final validIds2 = store2.exercises.map((e) => e.id).toSet();
      for (final w in afterRestart1) {
        expect(
          validIds2.contains(w.exerciseId),
          isTrue,
          reason: 'после restart1 workout id=${w.id} ссылается на '
              'несуществующий exerciseId=${w.exerciseId}',
        );
      }
      // Edit сохранился.
      final editedAfterRestart =
          afterRestart1.firstWhere((w) => w.id == first.id);
      expect(editedAfterRestart.weight, 55.0);

      // ──────────────────────────────────────────────────────────
      // Сессия 2: swap + addExercise + addWorkout(newEx)
      // ──────────────────────────────────────────────────────────
      final w2 = store2.workouts
          .firstWhere((w) => w.date == date && w.order == 2);
      final w3 = store2.workouts
          .firstWhere((w) => w.date == date && w.order == 3);
      await store2.updateWorkoutsBatch({
        w2.id: WorkoutEntry(
          id: w2.id,
          profileId: w2.profileId,
          date: w2.date,
          exerciseId: w2.exerciseId,
          sets: w2.sets,
          reps: w2.reps,
          weight: w2.weight,
          order: 3,
          isExec: w2.isExec,
        ),
        w3.id: WorkoutEntry(
          id: w3.id,
          profileId: w3.profileId,
          date: w3.date,
          exerciseId: w3.exerciseId,
          sets: w3.sets,
          reps: w3.reps,
          weight: w3.weight,
          order: 2,
          isExec: w3.isExec,
        ),
      });

      final newExId = await store2.addExercise(
        ExerciseEntry(id: 0, name: 'Новое', categoryId: 0),
      );
      final newWorkoutId = await store2.addWorkout(WorkoutEntry(
        id: 0,
        date: date,
        exerciseId: newExId,
        sets: 3,
        reps: 10,
        weight: 20.0,
      ));
      expect(newWorkoutId, greaterThan(0));

      final countBeforeRestart2 =
          store2.workouts.where((w) => w.date == date).length;
      expect(countBeforeRestart2, 9);

      // ──────────────────────────────────────────────────────────
      // Restart 2
      // ──────────────────────────────────────────────────────────
      final store3 = await AppDataStore.createForTesting();
      final afterRestart2 =
          store3.workouts.where((w) => w.date == date).toList();
      expect(
        afterRestart2.length,
        countBeforeRestart2,
        reason: 'после restart2 потеряны записи '
            '(before=$countBeforeRestart2, after=${afterRestart2.length})',
      );
      // Новое упражнение и запись с ним — на месте.
      expect(store3.exercises.any((e) => e.id == newExId), isTrue,
          reason: 'addExercise не сохранился на диск');
      expect(
        afterRestart2.any((w) => w.exerciseId == newExId),
        isTrue,
        reason: 'addWorkout с новым упражнением не сохранился',
      );
      // Swap сохранился (w2.order=3, w3.order=2).
      expect(
        afterRestart2.firstWhere((w) => w.id == w2.id).order,
        3,
      );
      expect(
        afterRestart2.firstWhere((w) => w.id == w3.id).order,
        2,
      );

      // ──────────────────────────────────────────────────────────
      // Сессия 3: toggle isExec + удаление (single + bulk)
      // ──────────────────────────────────────────────────────────
      final toggleTargets = store3.workouts
          .where((w) => w.date == date && (w.order == 1 || w.order == 2))
          .toList();
      expect(toggleTargets.length, 2);
      final toggledIds = <int>[];
      for (final w in toggleTargets) {
        await store3.updateWorkout(
          w.id,
          WorkoutEntry(
            id: w.id,
            profileId: w.profileId,
            date: w.date,
            exerciseId: w.exerciseId,
            sets: w.sets,
            reps: w.reps,
            weight: w.weight,
            order: w.order,
            isExec: true,
          ),
        );
        toggledIds.add(w.id);
      }

      final singleDel = store3.workouts
          .firstWhere((w) => w.date == date && w.order == 4);
      final bulkDel = store3.workouts
          .where((w) => w.date == date && (w.order == 5 || w.order == 6))
          .toList();
      await store3.deleteWorkout(singleDel.id);
      await store3.bulkDeleteWorkouts(
        bulkDel.map((w) => w.id).toList(),
      );

      final countBeforeRestart3 =
          store3.workouts.where((w) => w.date == date).length;
      expect(countBeforeRestart3, 6);

      // ──────────────────────────────────────────────────────────
      // Restart 3 — финальная проверка
      // ──────────────────────────────────────────────────────────
      final store4 = await AppDataStore.createForTesting();
      final finalWorkouts =
          store4.workouts.where((w) => w.date == date).toList();
      expect(
        finalWorkouts.length,
        6,
        reason: 'после restart3 должно остаться ровно 6 записей',
      );

      // Все exerciseId валидны.
      final validIds4 = store4.exercises.map((e) => e.id).toSet();
      for (final w in finalWorkouts) {
        expect(
          validIds4.contains(w.exerciseId),
          isTrue,
          reason: 'workout id=${w.id} ссылается на несуществующий '
              'exerciseId=${w.exerciseId}',
        );
      }

      // order НЕ нормализуется на обычном restart: `init()` пропускает
      // миграции при schemaVersion == current (`_migrateOldOrdersIfNeeded`
      // в схеме версий, force — только в `reloadAll()` после restore).
      // Поэтому после удаления order=4,5,6 остались «дырки»: 1,2,3,7,8,9.
      // Это by design, `WorkoutTable` сортирует по order и не показывает
      // сами значения — пользователь «дырок» не видит.
      final orders = finalWorkouts.map((w) => w.order).toList()..sort();
      expect(orders, [1, 2, 3, 7, 8, 9]);

      // isExec сохранился.
      for (final id in toggledIds) {
        final found = finalWorkouts.where((w) => w.id == id).toList();
        expect(found.length, 1,
            reason: 'toggled id=$id потерялся после всех restart');
        expect(found.single.isExec, isTrue);
      }

      // Редактирование и новое упражнение — на месте.
      expect(
        finalWorkouts.firstWhere((w) => w.id == first.id).weight,
        55.0,
      );
      expect(
        finalWorkouts.any((w) => w.exerciseId == newExId),
        isTrue,
      );

      // Recovery-слой не при делах.
      expect(store4.hasAnyPendingRecovery, isFalse);
      expect(store4.corruptionCache, isEmpty);
    },
  );
}