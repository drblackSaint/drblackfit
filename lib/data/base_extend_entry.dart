import 'base_entry.dart';
import 'json_helpers.dart';

/// Общий предок сущностей с «расширенным» набором полей упражнения
/// ([PlannedExercise], [WorkoutEntry]).
///
/// Все данные-поля — `final`: изменение только через [copyWith].
/// Единственное исключение — [BaseEntry.id] (см. его docstring).
class BaseExtendEntry extends BaseEntry {
  final int sets;
  final int reps;
  final double weight;
  final double targetWeight;
  final int intensity;
  final int duration;
  final String comment;

  BaseExtendEntry({
    required super.id,
    required this.sets,
    required this.reps,
    required this.weight,
    this.targetWeight = 0.0,
    this.intensity = 0,
    this.duration = 0,
    this.comment = '',
  });

  /// Копия с изменёнными полями. Без аргументов — полная копия.
  ///
  /// Переопределяется в наследниках (`WorkoutEntry`, `PlannedExercise`)
  /// с ковариантным возвратом и своими полями.
  BaseExtendEntry copyWith({
    int? id,
    int? sets,
    int? reps,
    double? weight,
    double? targetWeight,
    int? intensity,
    int? duration,
    String? comment,
  }) =>
      BaseExtendEntry(
        id: id ?? this.id,
        sets: sets ?? this.sets,
        reps: reps ?? this.reps,
        weight: weight ?? this.weight,
        targetWeight: targetWeight ?? this.targetWeight,
        intensity: intensity ?? this.intensity,
        duration: duration ?? this.duration,
        comment: comment ?? this.comment,
      );

  @override
  Map<String, dynamic> toMap() => {
      'id': id,
      'sets': sets,
      'reps': reps,
      'weight': weight,
      'targetWeight': targetWeight,
      'intensity': intensity,
      'duration': duration,
      'comment': comment,
    };

  factory BaseExtendEntry.fromMap(Map<String, dynamic> map) {
    return BaseExtendEntry(
      id: int.tryParse(map['id']?.toString() ?? '') ?? 0,
      sets: asIntOr(map['sets'], 0, field: 'sets'),
      reps: asIntOr(map['reps'], 0, field: 'reps'),
      weight: asDoubleOr(map['weight'], 0.0, field: 'weight'),
      targetWeight: asDoubleOr(map['targetWeight'], 0.0, field: 'targetWeight'),
      intensity: asIntOr(map['intensity'], 0, field: 'intensity'),
      duration: asIntOr(map['duration'], 0, field: 'duration'),
      comment: asStringOr(map['comment'], '', field: 'comment'),
    );
  }
}
