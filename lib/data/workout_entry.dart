import 'profile_owned_entry.dart';
import 'json_helpers.dart';

/// Запись журнала тренировок.
///
/// Все данные-поля — `final`: изменение только через [copyWith].
/// Единственное исключение — `BaseEntry.id` (мутабелен для
/// `DataManager.insertAll`/restore).
class WorkoutEntry extends ProfileOwnedExtendEntry {
  final String date;
  final int exerciseId;
  final double calories;
  final bool isExtra;
  final bool isExec;
  final int order;

  /// Сколько подходов отмечено выполненными (0..[sets]).
  ///
  /// Инвариант `0 <= completedSets <= sets`; для кардио (`sets == 0`)
  /// всегда 0. Источник истины для «◐ Выполнено N из M» в карточке.
  /// `isExec` **не выводится** из этого поля на уровне модели: старые и
  /// импортированные данные могут иметь `isExec = true` при нулевом
  /// счётчике (см. `09-known-issues.md § By design`). Инвариант
  /// поддерживают `advanceExecution`/`applySetsEdit` и `fromMap`.
  final int completedSets;

  WorkoutEntry({
    required super.id,
    super.profileId = -1,
    required this.date,
    required this.exerciseId,
    required super.sets,
    required super.reps,
    required super.weight,
    this.calories = 0.0,
    this.isExtra = false,
    this.isExec = false,
    this.order = 0,
    this.completedSets = 0,
    super.targetWeight = 0.0,
    super.intensity = 0,
    super.duration = 0,
    super.comment = '',
  });

  /// Копия с изменёнными полями. Без аргументов — полная копия
  /// (включая `id` и `profileId`).
  ///
  /// Используется во всех местах, где нужно пересобрать запись с новым
  /// значением одного-двух полей, не теряя остальные (миграции, drag-reorder,
  /// перенос на другую дату, повтор тренировки, toggle выполнения, правка).
  /// Новое поле модели обязано попасть сюда и в `toMap` — это проверяется
  /// guard-тестом `test/unit/workout_entry_copywith_test.dart`.
  @override
  WorkoutEntry copyWith({
    int? id,
    int? profileId,
    String? date,
    int? exerciseId,
    int? sets,
    int? reps,
    double? weight,
    double? calories,
    bool? isExtra,
    bool? isExec,
    int? order,
    int? completedSets,
    double? targetWeight,
    int? intensity,
    int? duration,
    String? comment,
  }) =>
      WorkoutEntry(
        id: id ?? this.id,
        profileId: profileId ?? this.profileId,
        date: date ?? this.date,
        exerciseId: exerciseId ?? this.exerciseId,
        sets: sets ?? this.sets,
        reps: reps ?? this.reps,
        weight: weight ?? this.weight,
        calories: calories ?? this.calories,
        isExtra: isExtra ?? this.isExtra,
        isExec: isExec ?? this.isExec,
        order: order ?? this.order,
        completedSets: completedSets ?? this.completedSets,
        targetWeight: targetWeight ?? this.targetWeight,
        intensity: intensity ?? this.intensity,
        duration: duration ?? this.duration,
        comment: comment ?? this.comment,
      );

  @override
  Map<String, dynamic> toMap() => {
        ...super.toMap(), // id, profileId, sets, reps, weight,
                          // targetWeight, intensity, duration, comment
        'date': date,
        'exerciseId': exerciseId,
        'calories': calories,
        'isExtra': isExtra,
        'isExec': isExec,
        'order': order,
        'completedSets': completedSets,
      };

  factory WorkoutEntry.fromMap(Map<String, dynamic> map) {
    // `sets` и `completedSets` считаются до конструктора: счётчик
    // клампится по количеству подходов, поэтому `sets` нужен локально.
    final sets = requireInt(map['sets'], field: 'sets');
    final completedSets = asIntOr(
      map['completedSets'],
      0,
      field: 'completedSets',
    );
    return WorkoutEntry(
      id: int.tryParse(map['id']?.toString() ?? '') ?? 0,
      profileId: asIntOr(map['profileId'], -1, field: 'profileId'),
      date: requireDateString(map['date'], field: 'date'),
      exerciseId: requireInt(map['exerciseId'], field: 'exerciseId'),
      sets: sets,
      reps: requireInt(map['reps'], field: 'reps'),
      weight: asDoubleOr(map['weight'], 0.0, field: 'weight'),
      calories: asDoubleOr(map['calories'], 0.0, field: 'calories'),
      isExtra: asBoolOr(map['isExtra'], false, field: 'isExtra'),
      isExec: asBoolOr(map['isExec'], false, field: 'isExec'),
      order: asIntOr(map['order'], 0, field: 'order'),
      // Кардио (`sets == 0`) — счётчика нет; для силовых — clamp,
      // чтобы битое значение не сделало «1 из 0».
      completedSets:
          sets > 0 ? completedSets.clamp(0, sets).toInt() : 0,
      targetWeight: asDoubleOr(map['targetWeight'], 0.0, field: 'targetWeight'),
      intensity: asIntOr(map['intensity'], 0, field: 'intensity'),
      duration: asIntOr(map['duration'], 0, field: 'duration'),
      comment: asStringOr(map['comment'], '', field: 'comment'),
    );
  }
}
