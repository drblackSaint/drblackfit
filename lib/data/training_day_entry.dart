import 'package:flutter/foundation.dart';
import 'json_helpers.dart';
import 'planned_exercise.dart';
import 'profile_owned_entry.dart';

/// Разбирает список запланированных упражнений устойчиво: невалидные
/// элементы отбрасываются с `debugPrint`, валидные сохраняются.
/// `null`/отсутствие `exercises` → пустой список.
List<PlannedExercise> _parseExercises(dynamic raw) {
  if (raw is! List) return [];
  final result = <PlannedExercise>[];
  for (final item in raw) {
    if (item is! Map<String, dynamic>) {
      debugPrint('TrainingDayEntry: skipped non-map exercise: $item');
      continue;
    }
    try {
      result.add(PlannedExercise.fromMap(item));
    } catch (e) {
      debugPrint('TrainingDayEntry: skipped bad exercise: $e');
    }
  }
  return result;
}

class TrainingDayEntry extends ProfileOwnedEntry {
  String name;
  List<PlannedExercise> exercises;
  int categoryId;
  String comment;

  TrainingDayEntry({
    required super.id,
    super.profileId = -1,
    required this.name,
    required this.exercises,
    this.categoryId = 0,
    this.comment = '',
  });

  @override
  Map<String, dynamic> toMap() => {
        ...super.toMap(), // id + profileId
        'name': name,
        'exercises': exercises.map((e) => e.toMap()).toList(),
        'categoryId': categoryId,
        'comment': comment,
      };

  factory TrainingDayEntry.fromMap(Map<String, dynamic> map) {
    return TrainingDayEntry(
      id: int.tryParse(map['id']?.toString() ?? '') ?? 0,
      profileId: asIntOr(map['profileId'], -1, field: 'profileId'),
      name: requireString(map['name'], field: 'name'),
      exercises: _parseExercises(map['exercises']),
      categoryId: asIntOr(map['categoryId'], 0, field: 'categoryId'),
      comment: asStringOr(map['comment'], '', field: 'comment'),
    );
  }

  /// Возвращает копию с заменой указанных полей.
  ///
  /// Используется во всех местах, где нужно пересобрать день с новым
  /// списком упражнений, не теряя `comment`, `profileId` и `categoryId`
  /// (раньше ручная сборка конструктором теряла `comment`).
  TrainingDayEntry copyWith({
    int? id,
    int? profileId,
    String? name,
    List<PlannedExercise>? exercises,
    int? categoryId,
    String? comment,
  }) {
    return TrainingDayEntry(
      id: id ?? this.id,
      profileId: profileId ?? this.profileId,
      name: name ?? this.name,
      exercises: exercises ?? this.exercises,
      categoryId: categoryId ?? this.categoryId,
      comment: comment ?? this.comment,
    );
  }
}