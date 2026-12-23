import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/exercise_entry.dart';

void main() {
  group('ExerciseEntry', () {
    test('fromJson с полными данными возвращает объект с name и categoryId', () {
      const map = <String, dynamic>{
        'id': 1,
        'name': 'Пулловер лежа на скамье (гантель)',
        'categoryId': 3,
      };

      final exercise = ExerciseEntry.fromMap(map);

      expect(exercise.id, equals(1));
      expect(exercise.name, equals('Пулловер лежа на скамье (гантель)'));
      expect(exercise.categoryId, equals(3));
    });

    test('fromJson без categoryId ожидает default value 0', () {
      const map = <String, dynamic>{
        'id': 2,
        'name': 'Тяга верхняя широким хватом (блок)',
      };

      final exercise = ExerciseEntry.fromMap(map);

      expect(exercise.id, equals(2));
      expect(exercise.name, equals('Тяга верхняя широким хватом (блок)'));
      expect(exercise.categoryId, equals(0));
    });

    test('toMap возвращает правильный map с id, name, categoryId', () {
      final exercise = ExerciseEntry(
        id: 100,
        name: 'Тест Упражнение',
        categoryId: 5,
      );

      final map = exercise.toMap();

      expect(map['id'], equals(100));
      expect(map['name'], equals('Тест Упражнение'));
      expect(map['categoryId'], equals(5));
    });

    test('toMap возвращает 0 для categoryId если не установлен', () {
      final exercise = ExerciseEntry(
        id: 200,
        name: 'Тест Упражнение 2',
        // categoryId по умолчанию 0
      );

      final map = exercise.toMap();

      expect(map['id'], equals(200));
      expect(map['name'], equals('Тест Упражнение 2'));
      expect(map['categoryId'], equals(0));
    });

    test('copyWith для обновления name', () {
      final exercise = ExerciseEntry(
        id: 301,
        name: 'Старое имя',
        categoryId: 3,
      );

      final updated = exercise.copyWith(name: 'Новое имя');

      expect(updated.name, equals('Новое имя'));
      expect(updated.categoryId, equals(3));
    });

    test('copyWith для обновления categoryId', () {
      final exercise = ExerciseEntry(
        id: 401,
        name: 'Тест Упражнение',
        categoryId: 3,
      );

      final updated = exercise.copyWith(categoryId: 5);

      expect(updated.name, equals('Тест Упражнение'));
      expect(updated.categoryId, equals(5));
    });

    test('copyWith без аргументов возвращает тот же объект', () {
      final exercise = ExerciseEntry(
        id: 501,
        name: 'Тест Упражнение',
        categoryId: 3,
      );

      final unchanged = exercise.copyWith();

      expect(unchanged.id, equals(exercise.id));
      expect(unchanged.name, equals(exercise.name));
      expect(unchanged.categoryId, equals(exercise.categoryId));
    });

    test('defaultExerciseNames содержит 32 упражнения', () {
      expect(defaultExerciseNames.length, equals(32));
      expect(defaultExerciseNames.contains('Пулловер лежа на скамье (гантель)'), isTrue);
      expect(defaultExerciseNames.contains('Жим штанги лёжа'), isTrue);
      expect(
        defaultExerciseNames
            .contains('Жим ногами (горизонтальная платформа, блок)'),
        isTrue,
      );
      expect(defaultExerciseNames.contains('Жим ногами вверх (рычаг)'), isTrue);
      expect(defaultExerciseNames.contains('Бабочка обратная (блок)'), isTrue);
      expect(defaultExerciseNames.contains('Пресс лёжа на скамье'), isTrue);
      expect(defaultExerciseNames.contains('Ходьба, дорожка'), isTrue);
      expect(
        defaultExerciseNames.contains('Жим ногами в рычажном тренажёре'),
        isFalse,
      );
    });

    test('fromJson с categoryId как null ожидает default 0', () {
      const map = <String, dynamic>{
        'id': 601,
        'name': 'Тест Упражнение Null Category',
        'categoryId': null,
      };

      final exercise = ExerciseEntry.fromMap(map);

      expect(exercise.categoryId, equals(0));
    });
  });
}
