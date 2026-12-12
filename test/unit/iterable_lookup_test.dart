import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/utils/iterable_lookup.dart';
import 'package:drblackfit/data/settings_entry.dart';

void main() {
  group('firstWhereOrNull', () {
    test('находит первый из нескольких совпадений (порядок сохраняется)', () {
      final items = [
        SettingsEntry(id: 1, weight: 70),
        SettingsEntry(id: 2, weight: 80),
        SettingsEntry(id: 3, weight: 80),
      ];

      final found = firstWhereOrNull(items, (s) => s.weight == 80.0);

      expect(found, isNotNull);
      expect(found!.id, 2,
          reason: 'должен вернуться первый по порядку, как firstWhere');
    });

    test('возвращает null для пустого списка', () {
      expect(
        firstWhereOrNull(<int>[], (e) => e > 0),
        isNull,
      );
    });

    test('возвращает null, если ничего не подошло', () {
      expect(
        firstWhereOrNull([1, 2, 3], (e) => e > 10),
        isNull,
      );
    });

    test('работает с Iterable<int>', () {
      final iterable = Iterable<int>.generate(5);

      expect(firstWhereOrNull(iterable, (e) => e == 3), 3);
      expect(firstWhereOrNull(iterable, (e) => e == 99), isNull);
    });

    test('работает с List<SettingsEntry> — дженерик не сломан', () {
      final items = [
        SettingsEntry(id: 1, gender: 'м'),
        SettingsEntry(id: 2, gender: 'ж'),
      ];

      final found = firstWhereOrNull(items, (s) => s.gender == 'ж');

      expect(found, isA<SettingsEntry>());
      expect(found!.id, 2);
    });

    test('не бросает на Iterable.empty()', () {
      expect(
        () => firstWhereOrNull(Iterable<int>.empty(), (e) => true),
        returnsNormally,
      );
      expect(firstWhereOrNull(Iterable<int>.empty(), (e) => true), isNull);
    });

    test('возвращает null на найденном первом элементе с null-полем '
        '(не путает «нет» и «есть»)',
        () {
      final items = [
        SettingsEntry(id: 1, weight: null),
        SettingsEntry(id: 2, weight: 50),
      ];

      expect(firstWhereOrNull(items, (s) => s.weight == null)!.id, 1);
      expect(firstWhereOrNull(items, (s) => s.weight == 60), isNull);
    });
  });
}
