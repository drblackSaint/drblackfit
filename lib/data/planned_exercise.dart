import 'base_extend_entry.dart';
import 'json_helpers.dart';

/// Запланированное упражнение внутри [TrainingDayEntry].
///
/// Все данные-поля — `final`: изменение только через [copyWith].
/// `id` всегда 0: запланированные упражнения — embedded-объекты без
/// собственного id (см. `toMap`).
class PlannedExercise extends BaseExtendEntry  {
  final int exerciseId;
  final int position;

  PlannedExercise({
    required super.id,
    required this.exerciseId,
    required super.sets,
    required super.reps,
    required super.weight,
    this.position = 0,
    super.targetWeight = 0.0,
    super.intensity = 0,
    super.duration = 0,
    super.comment = '',
  });

  /// Копия с изменёнными полями, сохраняющая `exerciseId`/`position`.
  ///
  /// Нужна, чтобы `copyWith` у [PlannedExercise] не возвращал базовый
  /// [BaseExtendEntry] (иначе пришлось бы пересобирать объект вручную —
  /// ровно та «тихая» потеря полей, которую устраняет этот план).
  @override
  PlannedExercise copyWith({
    int? id,
    int? exerciseId,
    int? position,
    int? sets,
    int? reps,
    double? weight,
    double? targetWeight,
    int? intensity,
    int? duration,
    String? comment,
  }) =>
      PlannedExercise(
        id: id ?? this.id,
        exerciseId: exerciseId ?? this.exerciseId,
        sets: sets ?? this.sets,
        reps: reps ?? this.reps,
        weight: weight ?? this.weight,
        position: position ?? this.position,
        targetWeight: targetWeight ?? this.targetWeight,
        intensity: intensity ?? this.intensity,
        duration: duration ?? this.duration,
        comment: comment ?? this.comment,
      );

  @override
  Map<String, dynamic> toMap() => {
      'id': 0,
      'exerciseId': exerciseId,
      'sets': sets,
      'reps': reps,
      'weight': weight,
      'position': position,
      'targetWeight': targetWeight,
      'intensity': intensity,
      'duration': duration,
    };

  factory PlannedExercise.fromMap(Map<String, dynamic> map) {
    return PlannedExercise(
      id: 0,
      exerciseId: requireInt(map['exerciseId'], field: 'exerciseId'),
      sets: requireInt(map['sets'], field: 'sets'),
      reps: requireInt(map['reps'], field: 'reps'),
      weight: requireDouble(map['weight'], field: 'weight'),
      position: asIntOr(map['position'], 0, field: 'position'),
      targetWeight: asDoubleOr(map['targetWeight'], 0.0, field: 'targetWeight'),
      intensity: asIntOr(map['intensity'], 0, field: 'intensity'),
      duration: asIntOr(map['duration'], 0, field: 'duration'),
    );
  }

}
