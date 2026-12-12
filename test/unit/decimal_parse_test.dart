import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/decimal_parse.dart';

void main() {
  group('tryParseDecimal', () {
    test('запятая как десятичный разделитель', () {
      expect(tryParseDecimal('50,5'), 50.5);
      expect(tryParseDecimal('0,0'), 0.0);
      expect(tryParseDecimal(',5'), 0.5);
      expect(tryParseDecimal('50,'), 50.0);
    });

    test('точка как десятичный разделитель (совместимость)', () {
      expect(tryParseDecimal('50.5'), 50.5);
      expect(tryParseDecimal('0.0'), 0.0);
    });

    test('trim', () {
      expect(tryParseDecimal(' 50,5 '), 50.5);
      expect(tryParseDecimal('  50  '), 50.0);
    });

    test('пустая строка и null → null', () {
      expect(tryParseDecimal(null), isNull);
      expect(tryParseDecimal(''), isNull);
      expect(tryParseDecimal('   '), isNull);
      expect(tryParseDecimal(','), isNull);
      expect(tryParseDecimal('.'), isNull);
    });

    test('невалидный ввод → null', () {
      expect(tryParseDecimal('abc'), isNull);
      expect(tryParseDecimal('50,,5'), isNull);
      expect(tryParseDecimal('5.0.5'), isNull);
      expect(tryParseDecimal('50 5'), isNull);
    });

    test('отрицательные числа', () {
      expect(tryParseDecimal('-5,5'), -5.5);
      expect(tryParseDecimal('-5.5'), -5.5);
    });

    test('целые числа', () {
      expect(tryParseDecimal('50'), 50.0);
      expect(tryParseDecimal('0'), 0.0);
    });

    test('non-finite → null (Infinity/NaN/1e999)', () {
      expect(tryParseDecimal('Infinity'), isNull);
      expect(tryParseDecimal('-Infinity'), isNull);
      expect(tryParseDecimal('NaN'), isNull);
      expect(tryParseDecimal('1e999'), isNull);
    });

    test('safe range: 1e15 / 1e20 → null, 999999999999999 — число', () {
      expect(tryParseDecimal('1e15'), isNull);
      expect(tryParseDecimal('-1e15'), isNull);
      expect(tryParseDecimal('1e20'), isNull);
      expect(tryParseDecimal('999999999999999'), 999999999999999.0);
    });
  });
}