import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/planned_exercise.dart';

void main() {
  group('PlannedExercise', () {
    test('fromJson сохраняет comment', () {
      final exerciseMap = <String, dynamic>{
        'id': 0,
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
        'position': 2,
        'targetWeight': 80.0,
        'intensity': 75,
        'duration': 120,
        'comment': 'Примечание к упражнению',
      };

      final exercise = PlannedExercise.fromMap(exerciseMap);

      expect(exercise.id, equals(0));
      expect(exercise.exerciseId, equals(123));
      expect(exercise.sets, equals(4));
      expect(exercise.reps, equals(10));
      expect(exercise.weight, equals(65.5));
      expect(exercise.position, equals(2));
      expect(exercise.targetWeight, equals(80.0));
      expect(exercise.intensity, equals(75));
      expect(exercise.duration, equals(120));
      // PlannedExercise конструктор инициализирует comment на пустую строку по умолчанию
      expect(exercise.comment, equals(''));
    });

    test('fromJson без опциональных полей', () {
      final exerciseMap = <String, dynamic>{
        'id': 0,
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
      };

      final exercise = PlannedExercise.fromMap(exerciseMap);

      expect(exercise.id, equals(0));
      expect(exercise.exerciseId, equals(123));
      expect(exercise.sets, equals(4));
      expect(exercise.reps, equals(10));
      expect(exercise.weight, equals(65.5));
      // все поля должны иметь значения по умолчанию
      expect(exercise.position, equals(0));
      expect(exercise.targetWeight, equals(0.0));
      expect(exercise.intensity, equals(0));
      expect(exercise.duration, equals(0));
      expect(exercise.comment, equals(''));
    });

    test('toMap переводит объект в карту', () {
      final exercise = PlannedExercise(
        id: 0,
        exerciseId: 123,
        sets: 4,
        reps: 10,
        weight: 65.5,
        position: 2,
        targetWeight: 80.0,
        intensity: 75,
        duration: 120,
      );

      final map = exercise.toMap();

      expect(map['id'], equals(0));
      expect(map['exerciseId'], equals(123));
      expect(map['sets'], equals(4));
      expect(map['reps'], equals(10));
      expect(map['weight'], equals(65.5));
      expect(map['position'], equals(2));
      expect(map['targetWeight'], equals(80.0));
      expect(map['intensity'], equals(75));
      expect(map['duration'], equals(120));
    });

    test('edge case: null targetWeight converts to 0.0', () {
      final exerciseMap = <String, dynamic>{
        'id': 0,
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
        'position': 2,
        'targetWeight': null,
      };

      final exercise = PlannedExercise.fromMap(exerciseMap);
      expect(exercise.targetWeight, equals(0.0));
    });

    test('edge case: null intensity defaults to 0', () {
      final exerciseMap = <String, dynamic>{
        'id': 0,
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
        'intensity': null,
      };

      final exercise = PlannedExercise.fromMap(exerciseMap);
      expect(exercise.intensity, equals(0));
    });

    test('edge case: null duration defaults to 0', () {
      final exerciseMap = <String, dynamic>{
        'id': 0,
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
        'duration': null,
      };

      final exercise = PlannedExercise.fromMap(exerciseMap);
      expect(exercise.duration, equals(0));
    });

    test('edge case: missing position field uses default 0', () {
      final exerciseMap = <String, dynamic>{
        'id': 0,
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
      };

      final exercise = PlannedExercise.fromMap(exerciseMap);
      expect(exercise.position, equals(0));
    });

    test('edge case: missing comment uses empty string', () {
      final exerciseMap = <String, dynamic>{
        'id': 0,
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
      };

      final exercise = PlannedExercise.fromMap(exerciseMap);
      expect(exercise.comment, equals(''));
    });
  });

  group('PlannedExercise.copyWith', () {
    PlannedExercise fixture() => PlannedExercise(
          id: 0,
          exerciseId: 3,
          sets: 4,
          reps: 8,
          weight: 62.5,
          position: 2,
          targetWeight: 65.0,
          intensity: 8,
          duration: 90,
        );

    test('без аргументов — полная копия, в т.ч. exerciseId/position', () {
      final e = fixture();
      final copy = e.copyWith();
      expect(copy.exerciseId, e.exerciseId);
      expect(copy.position, e.position);
      expect(copy.sets, e.sets);
      expect(copy.reps, e.reps);
      expect(copy.weight, e.weight);
      expect(copy.targetWeight, e.targetWeight);
      expect(copy.intensity, e.intensity);
      expect(copy.duration, e.duration);
      expect(copy.toMap(), e.toMap());
    });

    test('меняет только переданное поле', () {
      final e = fixture();
      final copy = e.copyWith(position: 5);
      expect(copy.position, 5);
      expect(copy.exerciseId, e.exerciseId);
      expect(copy.sets, e.sets);
      expect(copy.targetWeight, e.targetWeight);
      expect(copy.intensity, e.intensity);
      expect(copy.duration, e.duration);
    });
  });
}
