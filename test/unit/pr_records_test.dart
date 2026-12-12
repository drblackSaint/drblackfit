import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/utils/calorie_calculator.dart';
import 'package:drblackfit/utils/pr_records.dart';

void main() {
  WorkoutEntry entry({
    int id = 0,
    String date = '2026-01-01',
    int exerciseId = 1,
    double weight = 100,
    int reps = 5,
    int sets = 3,
    int order = 0,
    bool isExec = true,
    bool isExtra = false,
    int completedSets = 0,
  }) => WorkoutEntry(
    id: id,
    profileId: 1,
    date: date,
    exerciseId: exerciseId,
    sets: sets,
    reps: reps,
    weight: weight,
    isExec: isExec,
    isExtra: isExtra,
    order: order,
    completedSets: completedSets,
  );

  PersonalRecords build(
    List<WorkoutEntry> workouts, {
    Map<int, bool> isCardio = const {},
  }) => buildPersonalRecords(workouts: workouts, isCardio: isCardio);

  group('buildPersonalRecords', () {
    test('пустой журнал', () {
      final records = build([]);
      expect(records.isEmpty, isTrue);
      expect(records.totalRecords, 0);
      expect(records.latestDate, isNull);
      expect(records.bestOverall, isEmpty);
    });

    test('одна запись даёт три рекорда без previousValue', () {
      final records = build([entry()]);
      expect(records.totalRecords, 3);
      expect(records.history[1]!.length, 3);
      for (final record in records.history[1]!) {
        expect(record.previousValue, isNull);
      }
      expect(records.latest[1]![PrMetric.weight]!.value, 100);
      expect(records.latest[1]![PrMetric.tonnage]!.value, 1500);
      expect(
        records.latest[1]![PrMetric.oneRm]!.value,
        closeTo(CalorieCalculator.calculate1RM(100, 5), 0.0001),
      );
      expect(records.latestDate, '2026-01-01');
    });

    test('строгое улучшение создаёт записи и previousValue', () {
      final records = build([
        entry(id: 1, date: '2026-01-01'),
        entry(id: 2, date: '2026-01-02', weight: 105),
      ]);
      final weightHistory = records.history[1]!
          .where((r) => r.metric == PrMetric.weight)
          .toList();
      expect(weightHistory.length, 2);
      expect(weightHistory.last.value, 105);
      expect(weightHistory.last.previousValue, 100);
      expect(records.latest[1]![PrMetric.weight]!.value, 105);
    });

    test('равенство и ухудшение не создают рекорд', () {
      final records = build([
        entry(id: 1, date: '2026-01-01', weight: 105),
        entry(id: 2, date: '2026-01-02', weight: 105),
        entry(id: 3, date: '2026-01-03', weight: 100),
      ]);
      expect(records.history[1]!.length, 3, reason: 'три метрики');
      final weights = records.history[1]!
          .where((r) => r.metric == PrMetric.weight)
          .toList();
      expect(weights.length, 1);
      expect(weights.single.date, '2026-01-01');
    });

    test('невыполненная запись не участвует', () {
      final records = build([entry(weight: 200, isExec: false)]);
      expect(records.isEmpty, isTrue);
    });

    test('кардио не участвует', () {
      final records = build(
        [entry(exerciseId: 2, weight: 200)],
        isCardio: {2: true},
      );
      expect(records.isEmpty, isTrue);
    });

    test('нулевые вес/повторения/подходы не участвуют', () {
      expect(build([entry(weight: 0)]).isEmpty, isTrue);
      expect(build([entry(reps: 0)]).isEmpty, isTrue);
      expect(build([entry(sets: 0)]).isEmpty, isTrue);
    });

    test('два упражнения независимы, bestOverall — максимум', () {
      final records = build([
        entry(id: 1, exerciseId: 1, weight: 100),
        entry(id: 2, exerciseId: 2, weight: 120),
      ]);
      expect(records.latest[1]![PrMetric.weight]!.value, 100);
      expect(records.latest[2]![PrMetric.weight]!.value, 120);
      expect(records.bestOverall[PrMetric.weight]!.exerciseId, 2);
    });

    test('сортировка date → order → workoutEntryId', () {
      final records = build([
        entry(id: 2, order: 1, weight: 110),
        entry(id: 1, order: 1, weight: 100),
        entry(id: 3, order: 2, weight: 90),
      ]);
      final weights = records.history[1]!
          .where((r) => r.metric == PrMetric.weight)
          .map((r) => r.value)
          .toList();
      expect(weights, [100, 110]);
    });

    test('история хранит все рекорды, latest — последний', () {
      final records = build([
        entry(id: 1, date: '2026-01-01', weight: 100),
        entry(id: 2, date: '2026-01-02', weight: 110),
        entry(id: 3, date: '2026-01-03', weight: 120),
      ]);
      expect(records.history[1]!.length, 9);
      expect(records.latest[1]![PrMetric.weight]!.value, 120);
    });

    test('равный вес с большими повторами не создаёт новый вес-рекорд', () {
      final records = build([
        entry(id: 1, date: '2026-01-01', weight: 100, reps: 5),
        entry(id: 2, date: '2026-01-02', weight: 100, reps: 10),
      ]);
      final weights = records.history[1]!
          .where((r) => r.metric == PrMetric.weight)
          .toList();
      expect(weights.length, 1);
      expect(weights.single.reps, 5);
    });

    test('isExtra участвует', () {
      final records = build([entry(isExtra: true, weight: 130)]);
      expect(records.latest[1]![PrMetric.weight]!.value, 130);
    });

    test('latestDate — максимальная дата текущих рекордов', () {
      final records = build([
        entry(id: 1, date: '2026-01-01', weight: 100),
        entry(id: 2, date: '2026-03-01', weight: 110),
      ]);
      expect(records.latestDate, '2026-03-01');
    });

    test('reps > 36 не даёт 1ПМ, но вес и тоннаж остаются', () {
      final records = build([entry(reps: 40)]);
      expect(records.latest[1]![PrMetric.oneRm], isNull);
      expect(records.latest[1]![PrMetric.weight], isNotNull);
      expect(records.latest[1]![PrMetric.tonnage], isNotNull);
      expect(records.totalRecords, 2);
    });

    test('weight NaN/Infinity исключает запись', () {
      expect(build([entry(weight: double.nan)]).isEmpty, isTrue);
      expect(build([entry(weight: double.infinity)]).isEmpty, isTrue);
    });

    test('переполненный тоннаж не мешает весу и 1ПМ', () {
      final records = build([
        entry(weight: double.maxFinite, reps: 2, sets: 1),
      ]);
      expect(records.latest[1]![PrMetric.tonnage], isNull);
      expect(records.latest[1]![PrMetric.weight], isNotNull);
    });

    test('bestOverall при равном максимуме выбирает более позднюю запись', () {
      final records = build([
        entry(id: 1, exerciseId: 1, date: '2026-01-01', weight: 100),
        entry(id: 2, exerciseId: 2, date: '2026-02-01', weight: 100),
      ]);
      expect(records.bestOverall[PrMetric.weight]!.exerciseId, 2);
    });

    test('легаси completedSets=0 при isExec=true считается выполненным', () {
      final records = build([
        entry(isExec: true, completedSets: 0, weight: 100),
      ]);
      expect(records.latest[1]![PrMetric.weight]!.value, 100);
    });

    test('партиал isExec=false не участвует', () {
      final records = build([
        entry(isExec: false, completedSets: 2, weight: 100),
      ]);
      expect(records.isEmpty, isTrue);
    });
  });
  group('recordsForMetric', () {
    PrRecord record(PrMetric metric, double value, String date, int id) =>
        PrRecord(
          exerciseId: 1,
          metric: metric,
          value: value,
          weight: 100,
          reps: 5,
          sets: 3,
          date: date,
          workoutEntryId: id,
          order: 1,
        );

    test('фильтрует метрику и сортирует по дате при обратном входе', () {
      final history = [
        record(PrMetric.weight, 110, '2026-02-01', 2),
        record(PrMetric.oneRm, 116.7, '2026-01-01', 1),
        record(PrMetric.weight, 100, '2026-01-01', 1),
        record(PrMetric.tonnage, 1500, '2026-02-01', 2),
      ];

      final weight = recordsForMetric(history, PrMetric.weight);

      expect(weight.map((r) => r.value), [100.0, 110.0]);
      expect(recordsForMetric(history, PrMetric.oneRm).length, 1);
      expect(recordsForMetric(const <PrRecord>[], PrMetric.weight), isEmpty);
    });
  });
}
