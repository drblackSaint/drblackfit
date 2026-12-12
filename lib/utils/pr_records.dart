import '../data/workout_entry.dart';
import 'calorie_calculator.dart';

/// Силовая метрика, по которой считается личный рекорд.
enum PrMetric { oneRm, weight, tonnage }

/// Одно событие «новый личный рекорд».
class PrRecord {
  final int exerciseId;
  final PrMetric metric;

  /// Значение рекорда: 1ПМ, вес подхода или тоннаж.
  final double value;

  final double weight;
  final int reps;
  final int sets;
  final String date;
  final int workoutEntryId;
  final int order;
  final double? previousValue;

  const PrRecord({
    required this.exerciseId,
    required this.metric,
    required this.value,
    required this.weight,
    required this.reps,
    required this.sets,
    required this.date,
    required this.workoutEntryId,
    required this.order,
    this.previousValue,
  });
}

/// Производные рекорды активного профиля.
///
/// Ничего не сохраняет: строится из `WorkoutEntry` при каждом изменении
/// журнала/справочника. История — в хронологическом порядке, `latest` —
/// последний рекорд по каждой метрике.
class PersonalRecords {
  final Map<int, List<PrRecord>> history;
  final Map<int, Map<PrMetric, PrRecord>> latest;
  final Map<PrMetric, PrRecord> bestOverall;

  const PersonalRecords({
    required this.history,
    required this.latest,
    required this.bestOverall,
  });

  int get totalRecords =>
      history.values.fold(0, (sum, records) => sum + records.length);

  String? get latestDate {
    String? result;
    for (final byMetric in latest.values) {
      for (final record in byMetric.values) {
        if (result == null || record.date.compareTo(result) > 0) {
          result = record.date;
        }
      }
    }
    return result;
  }

  bool get isEmpty => totalRecords == 0;
}

/// Строит рекорды по выполненным силовым записям.
///
/// Правила:
/// - только `isExec`, не кардио, `weight > 0`, `reps > 0`, `sets > 0`;
/// - только строгое улучшение;
/// - 1ПМ не считается при `reps > 36` и для не-finite/неположительного
///   результата;
/// - тоннаж не учитывается при переполнении.
PersonalRecords buildPersonalRecords({
  required List<WorkoutEntry> workouts,
  required Map<int, bool> isCardio,
}) {
  final eligible =
      workouts
          .where(
            (w) =>
                w.isExec &&
                !(isCardio[w.exerciseId] ?? false) &&
                w.weight.isFinite &&
                w.weight > 0 &&
                w.reps > 0 &&
                w.sets > 0,
          )
          .toList()
        ..sort((a, b) {
          final byDate = a.date.compareTo(b.date);
          if (byDate != 0) return byDate;
          final byOrder = a.order.compareTo(b.order);
          if (byOrder != 0) return byOrder;
          return a.id.compareTo(b.id);
        });

  final history = <int, List<PrRecord>>{};
  final latest = <int, Map<PrMetric, PrRecord>>{};
  final bestOverall = <PrMetric, PrRecord>{};

  void addRecord(WorkoutEntry workout, PrMetric metric, double value) {
    final previous = latest[workout.exerciseId]?[metric];
    if (previous != null && value <= previous.value) return;

    final record = PrRecord(
      exerciseId: workout.exerciseId,
      metric: metric,
      value: value,
      weight: workout.weight,
      reps: workout.reps,
      sets: workout.sets,
      date: workout.date,
      workoutEntryId: workout.id,
      order: workout.order,
      previousValue: previous?.value,
    );
    history.putIfAbsent(workout.exerciseId, () => []).add(record);
    latest.putIfAbsent(workout.exerciseId, () => {})[metric] = record;

    final best = bestOverall[metric];
    if (best == null || _isLaterOrGreater(record, best)) {
      bestOverall[metric] = record;
    }
  }

  for (final workout in eligible) {
    addRecord(workout, PrMetric.weight, workout.weight);

    if (workout.reps <= 36) {
      final oneRm = CalorieCalculator.calculate1RM(
        workout.weight,
        workout.reps,
      );
      if (oneRm.isFinite && oneRm > 0) {
        addRecord(workout, PrMetric.oneRm, oneRm);
      }
    }

    final tonnage = workout.weight * workout.reps * workout.sets;
    if (tonnage.isFinite) {
      addRecord(workout, PrMetric.tonnage, tonnage);
    }
  }

  return PersonalRecords(
    history: history,
    latest: latest,
    bestOverall: bestOverall,
  );
}

/// Записи одной метрики в хронологическом порядке.
///
/// Сортирует сама: порядок входа — не контракт вызывающего, а обратный
/// порядок перевернул бы график динамики.
List<PrRecord> recordsForMetric(
  Iterable<PrRecord> history,
  PrMetric metric,
) {
  return [
    for (final record in history)
      if (record.metric == metric) record,
  ]..sort((a, b) {
    final byDate = a.date.compareTo(b.date);
    if (byDate != 0) return byDate;
    final byOrder = a.order.compareTo(b.order);
    if (byOrder != 0) return byOrder;
    return a.workoutEntryId.compareTo(b.workoutEntryId);
  });
}

/// Для `bestOverall` при равенстве выбираем более позднюю запись.
bool _isLaterOrGreater(PrRecord candidate, PrRecord current) {
  if (candidate.value != current.value) {
    return candidate.value > current.value;
  }
  final byDate = candidate.date.compareTo(current.date);
  if (byDate != 0) return byDate > 0;
  final byOrder = candidate.order.compareTo(current.order);
  if (byOrder != 0) return byOrder > 0;
  return candidate.workoutEntryId > current.workoutEntryId;
}
