import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/category_entry.dart';

void main() {
  group('CategoryEntry', () {
    test('fromJson с полными данными возвращает объект с name и cardio', () {
      const map = <String, dynamic>{
        'id': 1,
        'name': 'Спина',
        'cardio': 5,
      };

      final category = CategoryEntry.fromMap(map);

      expect(category.id, equals(1));
      expect(category.name, equals('Спина'));
      expect(category.cardio, equals(5));
    });

    test('fromJson без cardio ожидает default value 0', () {
      const map = <String, dynamic>{
        'id': 2,
        'name': 'Грудь',
      };

      final category = CategoryEntry.fromMap(map);

      expect(category.id, equals(2));
      expect(category.name, equals('Грудь'));
      expect(category.cardio, equals(0));
    });

    test('toMap возвращает правильный map с id, name, cardio', () {
      final category = CategoryEntry(
        id: 100,
        name: 'Тест',
        cardio: 10,
      );

      final map = category.toMap();

      expect(map['id'], equals(100));
      expect(map['name'], equals('Тест'));
      expect(map['cardio'], equals(10));
    });

    test('toMap возвращает 0 для cardio если не установлен', () {
      final category = CategoryEntry(
        id: 200,
        name: 'Тест 2',
        // cardio по умолчанию 0
      );

      final map = category.toMap();

      expect(map['id'], equals(200));
      expect(map['name'], equals('Тест 2'));
      expect(map['cardio'], equals(0));
    });

    test('все 7 дефолтных категорий создаются с ожидаемыми именами', () {
      final categories = <CategoryEntry>[];

      for (final name in defaultCategoryNames) {
        final category = CategoryEntry(
          id: name.hashCode,
          name: name,
          cardio: defaultCardioCategoryNames.contains(name) ? 1 : 0,
        );
        categories.add(category);
      }

      expect(categories.length, equals(7));
      expect(categories.map((c) => c.name).contains('Спина'), isTrue);
      expect(categories.map((c) => c.name).contains('Грудь'), isTrue);
      expect(categories.map((c) => c.name).contains('Ноги'), isTrue);
      expect(categories.map((c) => c.name).contains('Руки'), isTrue);
      expect(categories.map((c) => c.name).contains('Плечи'), isTrue);
      expect(categories.map((c) => c.name).contains('Торс'), isTrue);
      expect(categories.map((c) => c.name).contains('Все тело'), isTrue);
    });

    test('дефолтный cardio = 1 только у категории «Все тело»', () {
      final categories = <CategoryEntry>[];

      for (final name in defaultCategoryNames) {
        final category = CategoryEntry(
          id: name.hashCode,
          name: name,
          cardio: defaultCardioCategoryNames.contains(name) ? 1 : 0,
        );
        categories.add(category);
      }

      expect(
        categories.where((c) => c.cardio == 1).map((c) => c.name),
        ['Все тело'],
      );
      expect(categories.where((c) => c.cardio == 0).length, 6);
    });

    test('fromJson с cardio как null ожидает default 0', () {
      const map = <String, dynamic>{
        'id': 901,
        'name': 'Ноги',
        'cardio': null,
      };

      final category = CategoryEntry.fromMap(map);

      expect(category.name, equals('Ноги'));
      expect(category.cardio, equals(0));
    });
  });
}
