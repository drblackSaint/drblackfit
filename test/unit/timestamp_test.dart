import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/utils/timestamp.dart';

void main() {
  group('formatTimestamp', () {
    test('padding до 2 цифр', () {
      final d = DateTime(2026, 1, 5, 9, 3, 7);
      expect(formatTimestamp(d), '2026-01-05T09-03-07');
    });

    test('двузначные поля без изменений', () {
      final d = DateTime(2026, 10, 20, 14, 35, 59);
      expect(formatTimestamp(d), '2026-10-20T14-35-59');
    });

    test('полночь и полдень', () {
      expect(formatTimestamp(DateTime(2026, 1, 1, 0, 0, 0)),
          '2026-01-01T00-00-00');
      expect(formatTimestamp(DateTime(2026, 1, 1, 12, 0, 0)),
          '2026-01-01T12-00-00');
    });

    test('лексикографический порядок = хронологический (в пределах года)',
        () {
      final a = formatTimestamp(DateTime(2026, 1, 5, 9, 3, 7));
      final b = formatTimestamp(DateTime(2026, 10, 20, 14, 35, 59));
      final c = formatTimestamp(DateTime(2026, 1, 5, 10, 0, 0));
      expect(a.compareTo(b) < 0, isTrue);
      expect(a.compareTo(c) < 0, isTrue);
      expect(c.compareTo(b) < 0, isTrue);
    });

    test('лексикографический порядок = хронологический (на стыке лет)', () {
      final a = formatTimestamp(DateTime(2025, 12, 31, 23, 59, 59));
      final b = formatTimestamp(DateTime(2026, 1, 1, 0, 0, 0));
      expect(a.compareTo(b) < 0, isTrue);
    });
  });
}