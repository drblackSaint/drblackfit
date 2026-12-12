import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/exchange/csv_helpers.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';

void main() {
  group('csvEscape', () {
    test('пустое → пустая строка', () {
      expect(csvEscape(''), '');
    });
    test('простое → без кавычек', () {
      expect(csvEscape('abc'), 'abc');
      expect(csvEscape('52'), '52');
    });
    test('с ; → wrap', () {
      expect(csvEscape('a;b'), '"a;b"');
    });
    test('с " → wrap + удвоение', () {
      expect(csvEscape('a"b'), '"a""b"');
      expect(csvEscape('"'), '""""');
    });
    test('с \\n → wrap', () {
      expect(csvEscape('a\nb'), '"a\nb"');
    });
    test('с \\r → wrap', () {
      expect(csvEscape('a\rb'), '"a\rb"');
    });
    test('с \\r\\n внутри → wrap', () {
      expect(csvEscape('a\r\nb'), '"a\r\nb"');
    });
  });

  group('csvJoinLine', () {
    test('пустые значения', () {
      expect(csvJoinLine(['', '', '']), ';;');
    });
    test('микс', () {
      expect(csvJoinLine(['a', 'b;c', 'd"e']), 'a;"b;c";"d""e"');
    });
  });

  group('csvParseContent', () {
    test('пустой контент → []', () {
      expect(csvParseContent(''), isEmpty);
    });
    test('одна строка без \\r\\n', () {
      expect(csvParseContent('a;b;c'), [
        ['a', 'b', 'c'],
      ]);
    });
    test('одна строка с \\r\\n', () {
      expect(csvParseContent('a;b;c\r\n'), [
        ['a', 'b', 'c'],
      ]);
    });
    test('две строки', () {
      expect(csvParseContent('a;b\r\nc;d\r\n'), [
        ['a', 'b'],
        ['c', 'd'],
      ]);
    });
    test('только \\n как разделитель', () {
      expect(csvParseContent('a;b\nc;d\n'), [
        ['a', 'b'],
        ['c', 'd'],
      ]);
    });
    test('кавычки с \\r\\n внутри', () {
      expect(csvParseContent('a;"x\r\ny";b\r\n'), [
        ['a', 'x\r\ny', 'b'],
      ]);
    });
    test('кавычки с ; внутри', () {
      expect(csvParseContent('a;"x;y";b\r\n'), [
        ['a', 'x;y', 'b'],
      ]);
    });
    test('удвоенные кавычки внутри', () {
      expect(csvParseContent('a;"x""y"\r\n'), [
        ['a', 'x"y'],
      ]);
    });
    test('пустые поля между ;', () {
      expect(csvParseContent(';;\r\n'), [
        ['', '', ''],
      ]);
    });
    test('BOM в начале не снимается (это делает reader)', () {
      // На уровне csv_helpers BOM остаётся в первом поле:
      final content = '\uFEFFa;b\r\n';
      final rows = csvParseContent(content);
      expect(rows.first.first, startsWith('\uFEFF'));
    });
  });

  group('csvFormatDouble', () {
    test('целые без .0', () {
      expect(csvFormatDouble(52.0), '52');
      expect(csvFormatDouble(0.0), '0');
    });
    test('дробные с ,', () {
      expect(csvFormatDouble(52.5), '52,5');
      expect(csvFormatDouble(52.55), '52,55');
    });
    test('NaN/Infinity → ArgumentError', () {
      expect(() => csvFormatDouble(double.nan), throwsArgumentError);
      expect(() => csvFormatDouble(double.infinity), throwsArgumentError);
    });
    test('safe range: 1e15 отклоняется, 999999999999999 — нет', () {
      expect(() => csvFormatDouble(1e15), throwsArgumentError);
      expect(() => csvFormatDouble(-1e15), throwsArgumentError);
      expect(csvFormatDouble(999999999999999.0), '999999999999999');
    });
  });

  group('csvParseDouble', () {
    test('null → null', () {
      expect(csvParseDouble(null), isNull);
    });
    test('пусто → null', () {
      expect(csvParseDouble(''), isNull);
      expect(csvParseDouble('   '), isNull);
    });
    test('с ,', () {
      expect(csvParseDouble('52,5'), 52.5);
    });
    test('с .', () {
      expect(csvParseDouble('52.5'), 52.5);
    });
    test('целое', () {
      expect(csvParseDouble('52'), 52.0);
    });
    test('пробелы обрезаются', () {
      expect(csvParseDouble('  52,5 '), 52.5);
    });
    test('мусор → SheetParseException', () {
      expect(
        () => csvParseDouble('abc'),
        throwsA(isA<SheetParseException>()),
      );
    });
    test('non-finite (1e999 / Infinity / NaN) → SheetParseException',
        () {
      expect(
        () => csvParseDouble('1e999'),
        throwsA(isA<SheetParseException>()),
      );
      expect(
        () => csvParseDouble('Infinity'),
        throwsA(isA<SheetParseException>()),
      );
      expect(
        () => csvParseDouble('NaN'),
        throwsA(isA<SheetParseException>()),
      );
    });
    test('safe range: 1e20 / 1e15 отклоняются, 999999999999999 — нет',
        () {
      expect(
        () => csvParseDouble('1e20'),
        throwsA(isA<SheetParseException>()),
      );
      expect(
        () => csvParseDouble('1e15'),
        throwsA(isA<SheetParseException>()),
      );
      expect(
        () => csvParseDouble('-1e15'),
        throwsA(isA<SheetParseException>()),
      );
      expect(csvParseDouble('999999999999999'), 999999999999999.0);
    });
  });

  group('csvFormatInt', () {
    test('число', () {
      expect(csvFormatInt(0), '0');
      expect(csvFormatInt(42), '42');
      expect(csvFormatInt(-1), '-1');
    });
  });

  group('csvParseInt', () {
    test('null / пусто → null', () {
      expect(csvParseInt(null), isNull);
      expect(csvParseInt(''), isNull);
    });
    test('целое', () {
      expect(csvParseInt('42'), 42);
    });
    test('52.0 / 52,0 усекается', () {
      expect(csvParseInt('52.0'), 52);
      expect(csvParseInt('52,0'), 52);
    });
    test('52.5 / 52,5 → SheetParseException', () {
      expect(() => csvParseInt('52.5'), throwsA(isA<SheetParseException>()));
      expect(() => csvParseInt('52,5'), throwsA(isA<SheetParseException>()));
    });
    test('мусор → SheetParseException', () {
      expect(() => csvParseInt('abc'), throwsA(isA<SheetParseException>()));
    });
    test('int-ветка: maxInt / 1e15 → SheetParseException (без насыщения)',
        () {
      expect(
        () => csvParseInt('9223372036854775807'),
        throwsA(isA<SheetParseException>()),
      );
      expect(
        () => csvParseInt('1e15'),
        throwsA(isA<SheetParseException>()),
      );
      expect(
        () => csvParseInt('-1e15'),
        throwsA(isA<SheetParseException>()),
      );
      expect(csvParseInt('999999999999999'), 999999999999999);
    });
    test('double-ветка: 1e20 / 1e999 → SheetParseException', () {
      expect(() => csvParseInt('1e20'), throwsA(isA<SheetParseException>()));
      expect(() => csvParseInt('1e999'), throwsA(isA<SheetParseException>()));
      expect(
        () => csvParseInt('Infinity'),
        throwsA(isA<SheetParseException>()),
      );
    });
  });

  group('csvFormatBool', () {
    test('true / false', () {
      expect(csvFormatBool(true), 'true');
      expect(csvFormatBool(false), 'false');
    });
  });

  group('csvParseBool', () {
    test('null / пусто → null', () {
      expect(csvParseBool(null), isNull);
      expect(csvParseBool(''), isNull);
    });
    test('true / TRUE / 1', () {
      expect(csvParseBool('true'), isTrue);
      expect(csvParseBool('TRUE'), isTrue);
      expect(csvParseBool('True'), isTrue);
      expect(csvParseBool('1'), isTrue);
    });
    test('false / FALSE / 0', () {
      expect(csvParseBool('false'), isFalse);
      expect(csvParseBool('FALSE'), isFalse);
      expect(csvParseBool('False'), isFalse);
      expect(csvParseBool('0'), isFalse);
    });
    test('yes → SheetParseException', () {
      expect(() => csvParseBool('yes'), throwsA(isA<SheetParseException>()));
    });
  });

  group('csvFormatDate', () {
    test('ISO → dd.MM.yyyy', () {
      expect(csvFormatDate('2026-10-29'), '29.10.2026');
      expect(csvFormatDate('2026-01-05'), '05.01.2026');
    });
    test('мусор → SheetParseException', () {
      expect(
        () => csvFormatDate('garbage'),
        throwsA(isA<SheetParseException>()),
      );
    });
  });

  group('csvParseDate', () {
    test('null / пусто → null', () {
      expect(csvParseDate(null), isNull);
      expect(csvParseDate(''), isNull);
    });
    test('dd.MM.yyyy', () {
      expect(csvParseDate('29.10.2026'), '2026-10-29');
    });
    test('dd/MM/yyyy', () {
      expect(csvParseDate('29/10/2026'), '2026-10-29');
    });
    test('yyyy-MM-dd', () {
      expect(csvParseDate('2026-10-29'), '2026-10-29');
    });
    test('yyyy/MM/dd', () {
      expect(csvParseDate('2026/10/29'), '2026-10-29');
    });
    test('однозначные день/месяц допустимы', () {
      expect(csvParseDate('5.1.2026'), '2026-01-05');
    });
    test('невалидная дата (день 32) → SheetParseException', () {
      expect(
        () => csvParseDate('32.10.2026'),
        throwsA(isA<SheetParseException>()),
      );
    });
    test('мусор → SheetParseException', () {
      expect(
        () => csvParseDate('garbage'),
        throwsA(isA<SheetParseException>()),
      );
    });
  });
}