import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';

void main() {
  group('TrainingDayEntry', () {
    test('fromJson with data', () {
      final exercisesMap = <dynamic>[
        <String, dynamic>{
          'id': 0,
          'exerciseId': 100,
          'sets': 4,
          'reps': 10,
          'weight': 65.5,
          'position': 2,
          'targetWeight': 80.0,
          'intensity': 75,
          'duration': 120,
        },
        <String, dynamic>{
          'id': 0,
          'exerciseId': 101,
          'sets': 3,
          'reps': 8,
          'weight': 70.0,
          'position': 1,
          'targetWeight': 75.0,
          'intensity': 80,
          'duration': 90,
        },
      ];

      final trainingDayMap = <String, dynamic>{
        'id': 42,
        'name': 'Back Day',
        'exercises': exercisesMap,
        'categoryId': 1,
        'comment': 'Focus on biceps and forearms',
      };

      final trainingDay = TrainingDayEntry.fromMap(trainingDayMap);

      expect(trainingDay.id, equals(42));
      expect(trainingDay.name, equals('Back Day'));
      expect(trainingDay.exercises.length, equals(2));
      expect(trainingDay.categoryId, equals(1));
      // comment сохраняет переданное значение
      expect(trainingDay.comment, equals('Focus on biceps and forearms'));

      // Проверка восстановленных упражнений
      final firstExercise = trainingDay.exercises.first;
      expect(firstExercise.exerciseId, equals(100));
      expect(firstExercise.sets, equals(4));
      expect(firstExercise.reps, equals(10));
    });

    test('fromJson without exercises uses empty list', () {
      final trainingDayMap = <String, dynamic>{
        'id': 42,
        'name': 'Back Day',
        'exercises': null,
        'categoryId': 1,
        'comment': '',
      };

      final trainingDay = TrainingDayEntry.fromMap(trainingDayMap);

      expect(trainingDay.id, equals(42));
      expect(trainingDay.name, equals('Back Day'));
      expect(trainingDay.exercises.length, equals(0));
      expect(trainingDay.categoryId, equals(1));
      // comment сохраняет переданное значение или пустую строку по умолчанию
      expect(trainingDay.comment, equals(''));
    });

    test('toMap returns correct map with nested exercises', () {
      final exercise = PlannedExercise(
        id: 0,
        exerciseId: 100,
        sets: 4,
        reps: 10,
        weight: 65.5,
        position: 2,
      );

      final trainingDay = TrainingDayEntry(
        id: 42,
        name: 'Back Day',
        exercises: [exercise],
        categoryId: 1,
        comment: '',
      );

      final map = trainingDay.toMap();

      expect(map['id'], equals(42));
      expect(map['name'], equals('Back Day'));
      expect(map['exercises'].length, equals(1));
      expect(map['categoryId'], equals(1));
      // comment сохраняет переданное значение или пустую строку по умолчанию
      expect(map['comment'], equals(''));
    });

    test('edge case: missing exercises uses empty list', () {
      final trainingDayMap = <String, dynamic>{
        'id': 42,
        'name': 'Back Day',
        // отсутствует поле exercises
        'categoryId': 1,
        'comment': '',
      };

      final trainingDay = TrainingDayEntry.fromMap(trainingDayMap);
      expect(trainingDay.exercises.length, equals(0));
    });

    test('edge case: empty list for exercises', () {
      final trainingDayMap = <String, dynamic>{
        'id': 42,
        'name': 'Back Day',
        'exercises': [],
        'categoryId': 1,
        'comment': '',
      };

      final trainingDay = TrainingDayEntry.fromMap(trainingDayMap);
      expect(trainingDay.exercises.length, equals(0));
    });

    test('edge case: categoryId defaults to 0 if missing', () {
      final trainingDayMap = <String, dynamic>{
        'id': 42,
        'name': 'Back Day',
        'exercises': [],
        // отсутствует categoryId
        'comment': '',
      };

      final trainingDay = TrainingDayEntry.fromMap(trainingDayMap);
      expect(trainingDay.categoryId, equals(0));
    });

    test('edge case: comment defaults to empty string if missing', () {
      final trainingDayMap = <String, dynamic>{
        'id': 42,
        'name': 'Back Day',
        'exercises': [],
        'categoryId': 1,
        // отсутствует comment
      };

      final trainingDay = TrainingDayEntry.fromMap(trainingDayMap);
      expect(trainingDay.comment, equals(''));
    });

    test('profileId default is -1', () {
      final day = TrainingDayEntry(id: 1, name: 'Test', exercises: []);
      expect(day.profileId, -1);
    });

    test('profileId round-trip через toMap/fromMap', () {
      final day = TrainingDayEntry(
        id: 1,
        profileId: 42,
        name: 'Test',
        exercises: [],
      );
      final map = day.toMap();

      expect(map['id'], 1);
      expect(map['profileId'], 42);

      final restored = TrainingDayEntry.fromMap(map);
      expect(restored.profileId, 42);
      expect(restored.name, 'Test');
    });

    test('fromMap без profileId даёт -1', () {
      final restored = TrainingDayEntry.fromMap({
        'id': 1,
        'name': 'Test',
        'exercises': [],
      });
      expect(restored.profileId, -1);
    });

    test('toMap содержит profileId рядом с id', () {
      final day = TrainingDayEntry(
        id: 5,
        profileId: 7,
        name: 'X',
        exercises: [],
      );
      final map = day.toMap();
      expect(map.containsKey('profileId'), isTrue);
      expect(map['profileId'], 7);
    });

    // ==================== copyWith ====================
    //
    // См. регресс «Потеря TrainingDayEntry.comment при правке
    // упражнений в TrainingDayTable». `copyWith` — единая точка
    // пересборки дня, гарантирующая сохранение comment / profileId /
    // categoryId.

    group('copyWith', () {
      PlannedExercise pe(int exerciseId) => PlannedExercise(
            id: 0,
            exerciseId: exerciseId,
            sets: 3,
            reps: 10,
            weight: 50.0,
          );

      test('меняет только exercises, сохраняя остальные поля', () {
        final day = TrainingDayEntry(
          id: 1,
          profileId: 7,
          name: 'День ног',
          exercises: [pe(1)],
          categoryId: 3,
          comment: 'не забыть про разминку',
        );

        final copy = day.copyWith(exercises: [pe(1), pe(2)]);

        expect(copy.id, 1);
        expect(copy.profileId, 7);
        expect(copy.name, 'День ног');
        expect(copy.exercises.length, 2);
        expect(copy.exercises.first.exerciseId, 1);
        expect(copy.exercises.last.exerciseId, 2);
        expect(copy.categoryId, 3);
        // Ключевая проверка бага:
        expect(copy.comment, 'не забыть про разминку');
      });

      test('без аргументов эквивалентен оригиналу (toMap)', () {
        final day = TrainingDayEntry(
          id: 5,
          profileId: 2,
          name: 'X',
          exercises: [pe(10)],
          categoryId: 4,
          comment: 'test',
        );

        final copy = day.copyWith();

        expect(copy.toMap(), equals(day.toMap()));
      });

      test('comment не сбрасывается при изменении categoryId', () {
        final day = TrainingDayEntry(
          id: 1,
          name: 'X',
          exercises: [],
          comment: 'важно!',
        );

        final copy = day.copyWith(categoryId: 5);

        expect(copy.categoryId, 5);
        expect(copy.comment, 'важно!');
      });

      test('comment не сбрасывается при изменении name', () {
        final day = TrainingDayEntry(
          id: 1,
          name: 'Old',
          exercises: [],
          comment: 'важно!',
        );

        final copy = day.copyWith(name: 'New');

        expect(copy.name, 'New');
        expect(copy.comment, 'важно!');
      });
    });
  });
}