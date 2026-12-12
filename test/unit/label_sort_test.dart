import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/label_sort.dart';

void main() {
  group('compareByLabel', () {
    test('пустые строки равны', () {
      expect(compareByLabel('', ''), 0);
    });

    test('одинаковые строки равны', () {
      expect(compareByLabel('Жим', 'Жим'), 0);
    });

    test('регистр не влияет на сравнение', () {
      expect(compareByLabel('абрикос', 'Абрикос'), 0);
    });

    test('базовый алфавитный порядок', () {
      final list = ['В', 'А', 'Б'];
      list.sort(compareByLabel);
      expect(list, ['А', 'Б', 'В']);
    });

    test('регистр не влияет на порядок', () {
      final list = ['яблоко', 'Абрикос', 'Банан'];
      list.sort(compareByLabel);
      expect(list, ['Абрикос', 'Банан', 'яблоко']);
    });

    test('ё нормализуется в е', () {
      expect(compareByLabel('Ёлка', 'Елка'), 0);
    });

    test('ё не уезжает в конец', () {
      final list = ['Яблоко', 'Ёлка', 'Абрикос'];
      list.sort(compareByLabel);
      expect(list, ['Абрикос', 'Ёлка', 'Яблоко']);
    });
  });

  group('sortedByLabel', () {
    test('сортирует копию, исходный не меняется', () {
      final original = ['В', 'А', 'Б'];
      final sorted = sortedByLabel(original);
      expect(sorted, ['А', 'Б', 'В']);
      expect(original, ['В', 'А', 'Б']);
    });

    test('пустой input → пустой output', () {
      expect(sortedByLabel([]), isEmpty);
    });

    test('корректно сортирует с ё и разным регистром', () {
      expect(
        sortedByLabel(['яблоко', 'Ёлка', 'Абрикос', 'ежевика']),
        ['Абрикос', 'ежевика', 'Ёлка', 'яблоко'],
      );
    });
  });
}