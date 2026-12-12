import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/utils/workout_grouping.dart';

/// Юнит-тесты чистой логики группировки записей журнала.
///
/// Виджетные сценарии (заголовок группы, сворачивание, выделение, перенос) —
/// в `test/widget/workout_table_test.dart`.
WorkoutEntry workout({
  required int id,
  required int exerciseId,
  required int order,
  String date = '2026-11-29',
  int sets = 3,
  int reps = 10,
  double weight = 50,
  bool isExec = false,
  int intensity = 0,
  int duration = 0,
}) =>
    WorkoutEntry(
      id: id,
      date: date,
      exerciseId: exerciseId,
      sets: sets,
      reps: reps,
      weight: weight,
      order: order,
      isExec: isExec,
      intensity: intensity,
      duration: duration,
    );

void main() {
  group('groupWorkoutEntriesByExercise', () {
    test('группирует по exerciseId в порядке первого появления', () {
      final grouped = groupWorkoutEntriesByExercise([
        workout(id: 1, exerciseId: 10, order: 1),
        workout(id: 2, exerciseId: 20, order: 2),
        workout(id: 3, exerciseId: 10, order: 3),
      ]);

      expect(grouped.map((g) => g.exerciseId).toList(), [10, 20]);
      expect(grouped.map((g) => g.count).toList(), [2, 1]);
    });

    test('сохраняет порядок записей внутри группы', () {
      final grouped = groupWorkoutEntriesByExercise([
        workout(id: 1, exerciseId: 10, order: 1),
        workout(id: 2, exerciseId: 10, order: 2),
        workout(id: 3, exerciseId: 10, order: 3),
      ]);

      expect(grouped.single.items.map((w) => w.id).toList(), [1, 2, 3]);
    });

    test('одиночная запись остаётся группой с count == 1', () {
      final grouped = groupWorkoutEntriesByExercise([
        workout(id: 1, exerciseId: 10, order: 1),
      ]);

      expect(grouped, hasLength(1));
      expect(grouped.single.count, 1);
    });

    test('пустой список даёт пустой результат', () {
      expect(groupWorkoutEntriesByExercise([]), isEmpty);
    });

    test('разные exerciseId не смешиваются', () {
      final grouped = groupWorkoutEntriesByExercise([
        workout(id: 1, exerciseId: 10, order: 1),
        workout(id: 2, exerciseId: 11, order: 2),
        workout(id: 3, exerciseId: 10, order: 3),
      ]);

      expect(grouped, hasLength(2));
      expect(grouped[0].exerciseId, 10);
      expect(grouped[1].exerciseId, 11);
    });

    test('не мутирует входной список', () {
      final input = [
        workout(id: 1, exerciseId: 10, order: 1),
        workout(id: 2, exerciseId: 10, order: 2),
      ];
      groupWorkoutEntriesByExercise(input);

      expect(input, hasLength(2));
      expect(input.map((w) => w.id).toList(), [1, 2]);
    });
  });

  group('formatWorkoutGroupTitle', () {
    test('склоняет «запись» по русским правилам', () {
      const expected = {
        1: '1 запись',
        2: '2 записи',
        5: '5 записей',
        11: '11 записей',
        12: '12 записей',
        21: '21 запись',
        22: '22 записи',
        25: '25 записей',
      };

      expected.forEach((count, word) {
        expect(formatWorkoutGroupTitle('Жим', count), 'Жим · $word',
            reason: 'count=$count');
      });
    });

    test('кардио-имя попадает в заголовок как есть', () {
      expect(
        formatWorkoutGroupTitle('Бег (кардио)', 2),
        'Бег (кардио) · 2 записи',
      );
    });
  });

  group('makeWorkoutGroupSummary', () {
    WorkoutExerciseGroup groupOf(List<WorkoutEntry> items) =>
        WorkoutExerciseGroup(exerciseId: 10, items: items);

    test('частично выполнено: статус как в сводке дня и диапазон', () {
      final group = groupOf([
        workout(id: 1, exerciseId: 10, order: 1, weight: 50, isExec: true),
        workout(id: 2, exerciseId: 10, order: 2, weight: 55),
        workout(id: 3, exerciseId: 10, order: 3, weight: 60),
      ]);

      final summary = makeWorkoutGroupSummary(group, isCardio: false);
      expect(summary.status, WorkoutGroupStatus.partial);
      expect(summary.statusLabel, '◐ Выполнено 1 из 3');
      expect(summary.done, 1);
      expect(summary.total, 3);
      expect(summary.preview, '50–60 кг');
    });

    test('все выполнены — «✅ Выполнено»', () {
      final group = groupOf([
        workout(id: 1, exerciseId: 10, order: 1, isExec: true),
        workout(id: 2, exerciseId: 10, order: 2, isExec: true),
      ]);

      final summary = makeWorkoutGroupSummary(group, isCardio: false);
      expect(summary.status, WorkoutGroupStatus.done);
      expect(summary.statusLabel, '✅ Выполнено');
      expect(summary.preview, '50 кг');
    });

    test('никто не выполнен — «❌ Не выполнено»', () {
      final group = groupOf([
        workout(id: 1, exerciseId: 10, order: 1),
        workout(id: 2, exerciseId: 10, order: 2),
      ]);

      final summary = makeWorkoutGroupSummary(group, isCardio: false);
      expect(summary.status, WorkoutGroupStatus.none);
      expect(summary.statusLabel, '❌ Не выполнено');
    });

    test('одинаковый вес — одно значение', () {
      final group = groupOf([
        workout(id: 1, exerciseId: 10, order: 1, weight: 50),
        workout(id: 2, exerciseId: 10, order: 2, weight: 50),
      ]);

      final summary = makeWorkoutGroupSummary(group, isCardio: false);
      expect(summary.preview, '50 кг');
    });

    test('кардио: интенсивность и длительность', () {
      final group = groupOf([
        workout(
            id: 1,
            exerciseId: 10,
            order: 1,
            intensity: 7,
            duration: 30,
            weight: 0),
        workout(
            id: 2,
            exerciseId: 10,
            order: 2,
            intensity: 8,
            duration: 35,
            weight: 0),
      ]);

      final summary = makeWorkoutGroupSummary(group, isCardio: true);
      expect(summary.preview, '7–8/10 · 30–35 мин');
    });
  });
}
