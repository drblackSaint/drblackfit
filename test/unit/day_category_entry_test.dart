import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/day_category_entry.dart';

void main() {
  test('DayCategoryEntry отMap переводит объект в карту', () {
    final map = <String, dynamic>{
      'id': 1,
      'name': 'Monday',
    };

    final entry = DayCategoryEntry.fromMap(map);

    expect(entry.id, equals(1));
    expect(entry.name, equals('Monday'));
  });

  test('DayCategoryEntry отMap без name возвращает пустую строку', () {
    final map = <String, dynamic>{
      'id': 2,
    };

    final entry = DayCategoryEntry.fromMap(map);

    expect(entry.id, equals(2));
    expect(entry.name, equals(''));
  });

  test('DayCategoryEntry toMap возвращает правильный map', () {
    final entry = DayCategoryEntry(id: 3, name: 'Tuesday');

    final map = entry.toMap();

    expect(map['id'], equals(3));
    expect(map['name'], equals('Tuesday'));
  });

  test('DayCategoryEntry отMap с int id конвертирует в int', () {
    final map = <String, dynamic>{
      'id': 4,
      'name': 'Wednesday',
    };

    final entry = DayCategoryEntry.fromMap(map);

    expect(entry.id, equals(4));
    expect(entry.name, equals('Wednesday'));
  });

  test('DayCategoryEntry отMap с числовым id конвертирует в int', () {
    final map = <String, dynamic>{
      'id': 5,
      'name': 'Thursday',
    };

    final entry = DayCategoryEntry.fromMap(map);

    expect(entry.id, equals(5));
    expect(entry.name, equals('Thursday'));
  });
}
