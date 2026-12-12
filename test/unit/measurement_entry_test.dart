import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/measurement_entry.dart';

void main() {
  group('MeasurementEntry', () {
    test('fromMap переводит объект в карту', () {
      final map = <String, dynamic>{
        'id': 1,
        'categoryId': 1,
        'value': 80.5,
        'date': '2026-08-31',
        'comment': 'Первое измерение',
      };

      final entry = MeasurementEntry.fromMap(map);

      expect(entry.id, equals(1));
      expect(entry.categoryId, equals(1));
      expect(entry.value, equals(80.5));
      expect(entry.date, equals('2026-08-31'));
      expect(entry.comment, equals('Первое измерение'));
    });

    test('fromMap без comment возвращает null', () {
      final map = <String, dynamic>{
        'id': 2,
        'categoryId': 2,
        'value': 75.0,
        'date': '2026-08-31',
      };

      final entry = MeasurementEntry.fromMap(map);

      expect(entry.id, equals(2));
      expect(entry.categoryId, equals(2));
      expect(entry.value, equals(75.0));
      expect(entry.date, equals('2026-08-31'));
      expect(entry.comment, isNull);
    });

    test('toMap возвращает правильный map', () {
      final entry = MeasurementEntry(id: 3, categoryId: 3, value: 72.5, date: '2026-08-30', comment: 'Уменьшился на 1 см');

      final map = entry.toMap();

      expect(map['id'], equals(3));
      expect(map['categoryId'], equals(3));
      expect(map['value'], equals(72.5));
      expect(map['date'], equals('2026-08-30'));
      expect(map['comment'], equals('Уменьшился на 1 см'));
    });

    test('fromMap конвертирует value num в double', () {
      final map = <String, dynamic>{
        'id': 4,
        'categoryId': 4,
        'value': 68,
        'date': '2026-08-29',
      };

      final entry = MeasurementEntry.fromMap(map);

      expect(entry.value, equals(68.0));
    });

    test('fromMap конвертирует value double в double', () {
      final map = <String, dynamic>{
        'id': 5,
        'categoryId': 5,
        'value': 72.3,
        'date': '2026-08-28',
      };

      final entry = MeasurementEntry.fromMap(map);

      expect(entry.value, equals(72.3));
    });

        test('profileId default is -1', () {
      final m = MeasurementEntry(
        id: 1,
        categoryId: 1,
        value: 80.0,
        date: '2026-09-19',
      );
      expect(m.profileId, -1);
    });

    test('profileId round-trip через toMap/fromMap', () {
      final m = MeasurementEntry(
        id: 1,
        profileId: 42,
        categoryId: 2,
        value: 75.5,
        date: '2026-09-19',
        comment: 'note',
      );
      final map = m.toMap();

      expect(map['profileId'], 42);
      expect(map['id'], 1);
      expect(map['categoryId'], 2);
      expect(map['value'], 75.5);

      final restored = MeasurementEntry.fromMap(map);
      expect(restored.profileId, 42);
      expect(restored.comment, 'note');
    });

    test('fromMap без profileId даёт -1', () {
      final restored = MeasurementEntry.fromMap({
        'id': 1,
        'categoryId': 1,
        'value': 80.0,
        'date': '2026-09-19',
      });
      expect(restored.profileId, -1);
    });
  });
}
