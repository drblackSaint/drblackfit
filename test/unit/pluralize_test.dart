import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/utils/pluralize.dart';

void main() {
  group('pluralRu', () {
    test('one: 1, 21, 31, 101', () {
      for (final n in [1, 21, 31, 101, 1001]) {
        expect(pluralRu(n, 'файл', 'файла', 'файлов'), 'файл',
            reason: 'n=$n');
      }
    });

    test('few: 2–4, 22–24, 32–34, 102–104', () {
      for (final n in [2, 3, 4, 22, 23, 24, 32, 33, 34, 102, 103, 104]) {
        expect(pluralRu(n, 'файл', 'файла', 'файлов'), 'файла',
            reason: 'n=$n');
      }
    });

    test('many: 0, 5–20, 25, 100', () {
      for (final n in [0, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17,
                       18, 19, 20, 25, 100, 1000]) {
        expect(pluralRu(n, 'файл', 'файла', 'файлов'), 'файлов',
            reason: 'n=$n');
      }
    });

    test('11–14 — всегда many, даже с mod10 1–4', () {
      for (final n in [11, 12, 13, 14]) {
        expect(pluralRu(n, 'файл', 'файла', 'файлов'), 'файлов',
            reason: 'n=$n');
      }
    });

    test('отрицательные — по модулю', () {
      expect(pluralRu(-1, 'файл', 'файла', 'файлов'), 'файл');
      expect(pluralRu(-3, 'файл', 'файла', 'файлов'), 'файла');
      expect(pluralRu(-5, 'файл', 'файла', 'файлов'), 'файлов');
    });
  });
}