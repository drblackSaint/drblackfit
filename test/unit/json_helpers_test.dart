import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/json_helpers.dart';

void main() {
  group('asIntOr', () {
    test('null → fallback', () {
      expect(asIntOr(null, 42), 42);
    });

    test('int → int', () {
      expect(asIntOr(3, 0), 3);
      expect(asIntOr(-5, 0), -5);
    });

    test('double с нулевой дробной частью → int', () {
      expect(asIntOr(3.0, 0), 3);
      expect(asIntOr(-5.0, 0), -5);
    });

    test('double с дробной частью → throw', () {
      expect(() => asIntOr(3.7, 0), throwsFormatException);
      expect(() => asIntOr(-0.5, 0), throwsFormatException);
    });

    test('числовая строка → int', () {
      expect(asIntOr('3', 0), 3);
      expect(asIntOr('-5', 0), -5);
      expect(asIntOr(' 3 ', 0), 3);
    });

    test('числовая строка с .0 → int', () {
      expect(asIntOr('3.0', 0), 3);
    });

    test('числовая строка с дробной частью → throw', () {
      expect(() => asIntOr('3.5', 0), throwsFormatException);
    });

    test('нечисловая строка → throw с именем поля', () {
      expect(
        () => asIntOr('abc', 0, field: 'sets'),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('sets'))),
      );
    });

    test('bool → throw', () {
      expect(() => asIntOr(true, 0), throwsFormatException);
    });

    test('пустая строка → throw', () {
      expect(() => asIntOr('', 0), throwsFormatException);
    });
  });

  group('asDoubleOr', () {
    test('null → fallback', () {
      expect(asDoubleOr(null, 42.5), 42.5);
    });

    test('int → double', () {
      expect(asDoubleOr(3, 0.0), 3.0);
    });

    test('double → double', () {
      expect(asDoubleOr(3.5, 0.0), 3.5);
    });

    test('числовая строка → double', () {
      expect(asDoubleOr('3', 0.0), 3.0);
      expect(asDoubleOr('3.5', 0.0), 3.5);
      expect(asDoubleOr(' 3.5 ', 0.0), 3.5);
    });

    test('нечисловая строка → throw', () {
      expect(() => asDoubleOr('abc', 0.0), throwsFormatException);
    });

    test('bool → throw', () {
      expect(() => asDoubleOr(true, 0.0), throwsFormatException);
    });
  });

  group('asStringOr', () {
    test('null → fallback', () {
      expect(asStringOr(null, 'default'), 'default');
    });

    test('String → String', () {
      expect(asStringOr('hello', 'default'), 'hello');
      expect(asStringOr('', 'default'), '');
    });

    test('int → throw', () {
      expect(() => asStringOr(123, ''), throwsFormatException);
    });

    test('bool → throw', () {
      expect(() => asStringOr(true, ''), throwsFormatException);
    });
  });

  group('asStringOrNull', () {
    test('null → null', () {
      expect(asStringOrNull(null), isNull);
    });

    test('String → String', () {
      expect(asStringOrNull('hello'), 'hello');
    });

    test('int → throw', () {
      expect(() => asStringOrNull(123), throwsFormatException);
    });
  });

  group('asBoolOr', () {
    test('null → fallback', () {
      expect(asBoolOr(null, true), isTrue);
      expect(asBoolOr(null, false), isFalse);
    });

    test('bool → bool', () {
      expect(asBoolOr(true, false), isTrue);
      expect(asBoolOr(false, true), isFalse);
    });

    test('int → throw', () {
      expect(() => asBoolOr(1, false), throwsFormatException);
    });

    test('string → throw', () {
      expect(() => asBoolOr('true', false), throwsFormatException);
    });
  });

  group('asIntOrNull / asDoubleOrNull', () {
    test('null → null', () {
      expect(asIntOrNull(null), isNull);
      expect(asDoubleOrNull(null), isNull);
    });

    test('валидное значение → значение', () {
      expect(asIntOrNull(3), 3);
      expect(asDoubleOrNull(3.5), 3.5);
    });

    test('невалидное значение → throw', () {
      expect(() => asIntOrNull('abc'), throwsFormatException);
      expect(() => asDoubleOrNull('abc'), throwsFormatException);
    });
  });

  group('requireInt', () {
    test('null → throw с "required"', () {
      expect(
        () => requireInt(null, field: 'sets'),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('sets'))),
      );
    });

    test('валидное значение → int', () {
      expect(requireInt(3, field: 'sets'), 3);
      expect(requireInt('3', field: 'sets'), 3);
    });

    test('мусор → throw', () {
      expect(
        () => requireInt('abc', field: 'sets'),
        throwsFormatException,
      );
    });
  });

  group('requireDouble', () {
    test('null → throw', () {
      expect(
        () => requireDouble(null, field: 'weight'),
        throwsFormatException,
      );
    });

    test('валидное значение → double', () {
      expect(requireDouble(50, field: 'weight'), 50.0);
      expect(requireDouble('50.5', field: 'weight'), 50.5);
    });
  });

  group('requireString', () {
    test('null → throw', () {
      expect(
        () => requireString(null, field: 'name'),
        throwsFormatException,
      );
    });

    test('пустая строка — валидна', () {
      expect(requireString('', field: 'name'), '');
    });

    test('int → throw', () {
      expect(
        () => requireString(123, field: 'name'),
        throwsFormatException,
      );
    });
  });

  group('requireDateString', () {
    test('валидная дата → та же строка', () {
      expect(requireDateString('2026-09-19'), '2026-09-19');
      expect(requireDateString('2026-01-01'), '2026-01-01');
    });

    test('null → throw', () {
      expect(
        () => requireDateString(null),
        throwsFormatException,
      );
    });

    test('не строка → throw', () {
      expect(
        () => requireDateString(123),
        throwsFormatException,
      );
    });

    test('неверный формат → throw', () {
      expect(() => requireDateString('2026/09/19'), throwsFormatException);
      expect(() => requireDateString('19-09-2026'), throwsFormatException);
      expect(() => requireDateString('garbage'), throwsFormatException);
      expect(() => requireDateString(''), throwsFormatException);
    });
  });
}