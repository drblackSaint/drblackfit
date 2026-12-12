import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/measurement_category_entry.dart';

void main() {
  group('MeasurementCategoryEntry', () {
    test('fromMap переводит объект в карту', () {
      final map = <String, dynamic>{
        'id': 1,
        'name': 'Вес, общий',
        'targetValue': 80.0,
      };

      final entry = MeasurementCategoryEntry.fromMap(map);

      expect(entry.id, equals(1));
      expect(entry.name, equals('Вес, общий'));
      expect(entry.targetValue, equals(80.0));
    });

    test('fromMap без targetValue ожидает default 0.0', () {
      final map = <String, dynamic>{
        'id': 2,
        'name': 'Предплечье (левое), объем',
      };

      final entry = MeasurementCategoryEntry.fromMap(map);

      expect(entry.id, equals(2));
      expect(entry.name, equals('Предплечье (левое), объем'));
      expect(entry.targetValue, equals(0.0));
    });

    test('fromMap с targetValue как null возвращает 0.0', () {
      final map = <String, dynamic>{
        'id': 3,
        'name': 'Бицепс (левый), объем',
        'targetValue': null,
      };

      final entry = MeasurementCategoryEntry.fromMap(map);

      expect(entry.id, equals(3));
      expect(entry.name, equals('Бицепс (левый), объем'));
      expect(entry.targetValue, equals(0.0));
    });

    test('fromMap с targetValue как String конвертирует в double', () {
      final map = <String, dynamic>{
        'id': 4,
        'name': 'Грудь, объем',
        'targetValue': '95.5',
      };

      final entry = MeasurementCategoryEntry.fromMap(map);

      expect(entry.id, equals(4));
      expect(entry.name, equals('Грудь, объем'));
      expect(entry.targetValue, equals(95.5));
    });

    test('fromMap с targetValue как num конвертирует в double', () {
      final map = <String, dynamic>{
        'id': 5,
        'name': 'Талия, объем',
        'targetValue': 85,
      };

      final entry = MeasurementCategoryEntry.fromMap(map);

      expect(entry.id, equals(5));
      expect(entry.name, equals('Талия, объем'));
      expect(entry.targetValue, equals(85.0));
    });

    test('toMap возвращает правильный map', () {
      final entry = MeasurementCategoryEntry(id: 6, name: 'Шея, объем', targetValue: 32.0);

      final map = entry.toMap();

      expect(map['id'], equals(6));
      expect(map['name'], equals('Шея, объем'));
      expect(map['targetValue'], equals(32.0));
    });

    test('default targetValue равен 0.0', () {
      final entry = MeasurementCategoryEntry(id: 7, name: 'Вес, общий');

      expect(entry.targetValue, equals(0.0));
    });
  });
}
