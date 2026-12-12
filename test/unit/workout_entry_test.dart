import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/workout_entry.dart';

void main() {
  group('WorkoutEntry', () {
    test('fromJson сохраняет comment', () {
      final workoutMap = <String, dynamic>{
        'id': 42,
        'date': '2026-08-30',
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
        'calories': 250.0,
        'isExtra': false,
        'isExec': true,
        'order': 1,
        'targetWeight': 80.0,
        'intensity': 75,
        'duration': 120,
        'comment': 'Комментарий к подходу',
      };

      final workout = WorkoutEntry.fromMap(workoutMap);

      expect(workout.id, equals(42));
      expect(workout.date, equals('2026-08-30'));
      expect(workout.exerciseId, equals(123));
      expect(workout.sets, equals(4));
      expect(workout.reps, equals(10));
      expect(workout.weight, equals(65.5));
      expect(workout.calories, equals(250.0));
      expect(workout.isExtra, equals(false));
      expect(workout.isExec, equals(true));
      expect(workout.order, equals(1));
      expect(workout.targetWeight, equals(80.0));
      expect(workout.intensity, equals(75));
      expect(workout.duration, equals(120));
      // comment сохраняет переданное значение из map
      expect(workout.comment, equals('Комментарий к подходу'));
    });

    test('fromJson без опциональных полей', () {
      final workoutMap = <String, dynamic>{
        'id': 42,
        'date': '2026-08-30',
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
      };

      final workout = WorkoutEntry.fromMap(workoutMap);

      expect(workout.id, equals(42));
      expect(workout.date, equals('2026-08-30'));
      expect(workout.exerciseId, equals(123));
      expect(workout.sets, equals(4));
      expect(workout.reps, equals(10));
      expect(workout.weight, equals(65.5));
      // все поля должны иметь значения по умолчанию
      expect(workout.calories, equals(0.0));
      expect(workout.isExtra, equals(false));
      expect(workout.isExec, equals(false));
      expect(workout.order, equals(0));
      expect(workout.targetWeight, equals(0.0));
      expect(workout.intensity, equals(0));
      expect(workout.duration, equals(0));
      expect(workout.comment, equals(''));
    });

    test('toMap переводит объект в карту', () {
      final workout = WorkoutEntry(
        id: 42,
        date: '2026-08-30',
        exerciseId: 123,
        sets: 4,
        reps: 10,
        weight: 65.5,
        calories: 250.0,
        isExtra: false,
        isExec: true,
        order: 1,
        targetWeight: 80.0,
        intensity: 75,
        duration: 120,
      );

      final map = workout.toMap();

      expect(map['id'], equals(42));
      expect(map['date'], equals('2026-08-30'));
      expect(map['exerciseId'], equals(123));
      expect(map['sets'], equals(4));
      expect(map['reps'], equals(10));
      expect(map['weight'], equals(65.5));
      expect(map['calories'], equals(250.0));
      expect(map['isExtra'], equals(false));
      expect(map['isExec'], equals(true));
      expect(map['order'], equals(1));
      expect(map['targetWeight'], equals(80.0));
      expect(map['intensity'], equals(75));
      expect(map['duration'], equals(120));
      expect(map['comment'], equals(''));
    });

    test('edge case: null calories converts to 0.0', () {
      final workoutMap = <String, dynamic>{
        'id': 42,
        'date': '2026-08-30',
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
        'calories': null,
      };

      final workout = WorkoutEntry.fromMap(workoutMap);
      expect(workout.calories, equals(0.0));
    });

    test('edge case: null targetWeight converts to 0.0', () {
      final workoutMap = <String, dynamic>{
        'id': 42,
        'date': '2026-08-30',
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
        'targetWeight': null,
      };

      final workout = WorkoutEntry.fromMap(workoutMap);
      expect(workout.targetWeight, equals(0.0));
    });

    test('edge case: missing isExtra defaults to false', () {
      final workoutMap = <String, dynamic>{
        'id': 42,
        'date': '2026-08-30',
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
      };

      final workout = WorkoutEntry.fromMap(workoutMap);
      expect(workout.isExtra, equals(false));
    });

    test('edge case: missing isExec defaults to false', () {
      final workoutMap = <String, dynamic>{
        'id': 42,
        'date': '2026-08-30',
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
      };

      final workout = WorkoutEntry.fromMap(workoutMap);
      expect(workout.isExec, equals(false));
    });

    test('edge case: missing order defaults to 0', () {
      final workoutMap = <String, dynamic>{
        'id': 42,
        'date': '2026-08-30',
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
      };

      final workout = WorkoutEntry.fromMap(workoutMap);
      expect(workout.order, equals(0));
    });

    test('edge case: missing intensity defaults to 0', () {
      final workoutMap = <String, dynamic>{
        'id': 42,
        'date': '2026-08-30',
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
      };

      final workout = WorkoutEntry.fromMap(workoutMap);
      expect(workout.intensity, equals(0));
    });

    test('edge case: missing duration defaults to 0', () {
      final workoutMap = <String, dynamic>{
        'id': 42,
        'date': '2026-08-30',
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
      };

      final workout = WorkoutEntry.fromMap(workoutMap);
      expect(workout.duration, equals(0));
    });

    test('edge case: missing comment uses empty string', () {
      final workoutMap = <String, dynamic>{
        'id': 42,
        'date': '2026-08-30',
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
      };

      final workout = WorkoutEntry.fromMap(workoutMap);
      expect(workout.comment, equals(''));
    });

    test('date format validation: yyyy-MM-dd', () {
      final workoutMap = <String, dynamic>{
        'id': 42,
        'date': '2026-08-30',
        'exerciseId': 123,
        'sets': 4,
        'reps': 10,
        'weight': 65.5,
      };

      final workout = WorkoutEntry.fromMap(workoutMap);
      expect(workout.date, equals('2026-08-30'));
    });

        test('profileId default is -1', () {
      final w = WorkoutEntry(
        id: 1,
        date: '2026-09-19',
        exerciseId: 100,
        sets: 3,
        reps: 10,
        weight: 50.0,
      );
      expect(w.profileId, -1);
    });

    test('profileId round-trip через toMap/fromMap', () {
      final w = WorkoutEntry(
        id: 1,
        profileId: 42,
        date: '2026-09-19',
        exerciseId: 100,
        sets: 3,
        reps: 10,
        weight: 50.0,
        calories: 120.0,
        comment: 'ok',
      );
      final map = w.toMap();

      expect(map['profileId'], 42);
      expect(map['id'], 1);
      expect(map['date'], '2026-09-19');
      expect(map['sets'], 3);
      expect(map['comment'], 'ok');

      final restored = WorkoutEntry.fromMap(map);
      expect(restored.profileId, 42);
      expect(restored.comment, 'ok');
      expect(restored.calories, 120.0);
    });

    test('fromMap без profileId даёт -1', () {
      final restored = WorkoutEntry.fromMap({
        'id': 1,
        'date': '2026-09-19',
        'exerciseId': 100,
        'sets': 3,
        'reps': 10,
        'weight': 50.0,
      });
      expect(restored.profileId, -1);
    });
  });

  group('WorkoutEntry.completedSets', () {
    Map<String, dynamic> map({Object? completedSets, int sets = 3}) => {
          'id': 1,
          'date': '2026-09-19',
          'exerciseId': 100,
          'sets': sets,
          'reps': 10,
          'weight': 50.0,
          'completedSets': ?completedSets,
        };

    test('по умолчанию 0', () {
      expect(WorkoutEntry.fromMap(map()).completedSets, 0);
      expect(
        WorkoutEntry(
          id: 1,
          date: '2026-09-19',
          exerciseId: 100,
          sets: 3,
          reps: 10,
          weight: 50,
        ).completedSets,
        0,
      );
    });

    test('валидное значение сохраняется и пишется в toMap', () {
      final w = WorkoutEntry.fromMap(map(completedSets: 2));
      expect(w.completedSets, 2);
      expect(w.toMap()['completedSets'], 2);
    });

    test('completedSets > sets клампится по sets', () {
      expect(WorkoutEntry.fromMap(map(completedSets: 7)).completedSets, 3);
    });

    test('отрицательное значение клампится в 0', () {
      expect(WorkoutEntry.fromMap(map(completedSets: -2)).completedSets, 0);
    });

    test('кардио (sets == 0) всегда 0', () {
      expect(
        WorkoutEntry.fromMap(map(sets: 0, completedSets: 5)).completedSets,
        0,
      );
    });

    test('copyWith сохраняет и меняет поле', () {
      final w = WorkoutEntry.fromMap(map(completedSets: 2));
      expect(w.copyWith().completedSets, 2);
      expect(w.copyWith(completedSets: 3).completedSets, 3);
      expect(w.copyWith(comment: 'x').completedSets, 2);
    });

    test('round-trip toMap/fromMap', () {
      final w = WorkoutEntry.fromMap(map(completedSets: 1));
      expect(WorkoutEntry.fromMap(w.toMap()).completedSets, 1);
    });
  });
}
