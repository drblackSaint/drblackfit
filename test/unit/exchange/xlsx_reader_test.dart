import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:excel_plus/excel_plus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/exchange/sheet_entity.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/xlsx_reader.dart';
import 'package:drblackfit/utils/exchange/xlsx_writer.dart';

void main() {
  late XlsxReader reader;
  late XlsxWriter writer;

  setUp(() {
    reader = XlsxReader();
    writer = XlsxWriter();
  });

  group('сигнатура / формат', () {
    test('не-ZIP → SheetParseException', () async {
      expect(
        () => reader.read([1, 2, 3, 4]),
        throwsA(isA<SheetParseException>()),
      );
    });

    test('пустой список → SheetParseException', () async {
      expect(
        () => reader.read([]),
        throwsA(isA<SheetParseException>()),
      );
    });

    test('валидный ZIP без XLSX-структуры → SheetParseException', () async {
      final archive = Archive();
      final body = utf8.encode('hello');
      archive.addFile(ArchiveFile('readme.txt', body.length, body));
      final bytes = ZipEncoder().encode(archive);
      expect(
        () => reader.read(bytes),
        throwsA(isA<SheetParseException>()),
      );
    });
  });

  group('чтение данных', () {
    test('round-trip: простые данные', () async {
      final payload = SheetPayload(sections: {
        'categories': [
          {'id': '1', 'name': 'Спина', 'cardio': 'false'},
          {'id': '2', 'name': 'Кардио', 'cardio': 'true'},
        ],
      });
      final bytes = await writer.write(payload);
      final restored = await reader.read(bytes);
      expect(restored['categories'], payload['categories']);
    });

    test('round-trip: несколько листов', () async {
      final payload = SheetPayload(sections: {
        'categories': [
          {'id': '1', 'name': 'A'},
        ],
        'exercises': [
          {'id': '10', 'name': 'Жим', 'category_id': '1'},
        ],
      });
      final bytes = await writer.write(payload);
      final restored = await reader.read(bytes);
      expect(
        restored.sectionNames.toSet(),
        {'categories', 'exercises'},
      );
    });

    test('round-trip: кириллица', () async {
      final payload = SheetPayload(sections: {
        'exercises': [
          {'id': '1', 'name': 'Жим штанги лёжа'},
        ],
      });
      final bytes = await writer.write(payload);
      final restored = await reader.read(bytes);
      expect(restored['exercises']!.first['name'], 'Жим штанги лёжа');
    });

    test('round-trip: текстовая дата dd.MM.yyyy остаётся', () async {
      final payload = SheetPayload(sections: {
        'workouts': [
          {'id': '1', 'date': '29.10.2026'},
        ],
      });
      final bytes = await writer.write(payload);
      final restored = await reader.read(bytes);
      expect(restored['workouts']!.first['date'], '29.10.2026');
    });

    test('double: "52,5" → "52.5" после round-trip (семантика)', () async {
      final payload = SheetPayload(sections: {
        'x': [
          {'weight': '52,5'},
        ],
      });
      final bytes = await writer.write(payload);
      final restored = await reader.read(bytes);
      final v = restored['x']!.first['weight']!;
      expect(double.parse(v), 52.5);
    });

    test('DateCellValue (реальная дата в Excel) → yyyy-MM-dd', () async {
      final excel = Excel.createExcel();
      final sheet = excel['workouts'];
      sheet.appendRow([TextCellValue('id'), TextCellValue('date')]);
      sheet.appendRow([
        IntCellValue(1),
        DateCellValue(year: 2026, month: 10, day: 29),
      ]);
      final def = excel.getDefaultSheet();
      if (def != null) excel.delete(def);
      final bytes = excel.save()!;

      final payload = await reader.read(bytes);
      expect(payload['workouts']!.first['date'], '2026-10-29');
    });

    test('пустые строки в середине пропускаются', () async {
      final excel = Excel.createExcel();
      final sheet = excel['x'];
      sheet.appendRow([TextCellValue('id'), TextCellValue('name')]);
      sheet.appendRow([IntCellValue(1), TextCellValue('A')]);
      sheet.appendRow([]);
      sheet.appendRow([IntCellValue(2), TextCellValue('B')]);
      final def = excel.getDefaultSheet();
      if (def != null) excel.delete(def);
      final bytes = excel.save()!;

      final payload = await reader.read(bytes);
      expect(payload['x'], [
        {'id': '1', 'name': 'A'},
        {'id': '2', 'name': 'B'},
      ]);
    });

    test('формула → пустая строка (кэш недоступен)', () async {
      final excel = Excel.createExcel();
      final sheet = excel['x'];
      sheet.appendRow([TextCellValue('id'), TextCellValue('value')]);
      sheet.appendRow([IntCellValue(1), FormulaCellValue('1+2')]);
      final def = excel.getDefaultSheet();
      if (def != null) excel.delete(def);
      final bytes = excel.save()!;

      final payload = await reader.read(bytes);
      expect(payload['x']!.first['value'], '');
    });

    test('round-trip: пустой payload → Sheet1', () async {
      final bytes = await writer.write(SheetPayload());
      final payload = await reader.read(bytes);
      expect(payload.sectionNames, contains('Sheet1'));
      expect(payload['Sheet1'], isEmpty);
    });

    test('round-trip: пустая секция', () async {
      final bytes = await writer.write(
        SheetPayload(sections: {'categories': []}),
      );
      final payload = await reader.read(bytes);
      expect(payload['categories'], isEmpty);
    });
  });

  group('ошибки структуры', () {
    test('дубликат колонки → SheetParseException', () async {
      final excel = Excel.createExcel();
      final sheet = excel['x'];
      sheet.appendRow([
        TextCellValue('id'),
        TextCellValue('name'),
        TextCellValue('name'),
      ]);
      sheet.appendRow([
        IntCellValue(1),
        TextCellValue('A'),
        TextCellValue('B'),
      ]);
      final def = excel.getDefaultSheet();
      if (def != null) excel.delete(def);
      final bytes = excel.save()!;

      expect(
        () => reader.read(bytes),
        throwsA(
          isA<SheetParseException>().having(
            (e) => e.message,
            'message',
            contains('дубликат колонки'),
          ),
        ),
      );
    });

    test('пустое имя колонки → SheetParseException', () async {
      final excel = Excel.createExcel();
      final sheet = excel['x'];
      sheet.appendRow([
        TextCellValue('id'),
        TextCellValue(''),
        TextCellValue('name'),
      ]);
      sheet.appendRow([
        IntCellValue(1),
        TextCellValue('A'),
        TextCellValue('B'),
      ]);
      final def = excel.getDefaultSheet();
      if (def != null) excel.delete(def);
      final bytes = excel.save()!;

      expect(
        () => reader.read(bytes),
        throwsA(
          isA<SheetParseException>().having(
            (e) => e.message,
            'message',
            contains('пустое имя колонки'),
          ),
        ),
      );
    });

    test('в data-строке больше значений, чем заголовков', () async {
      final excel = Excel.createExcel();
      final sheet = excel['x'];
      sheet.appendRow([TextCellValue('id'), TextCellValue('name')]);
      sheet.appendRow([
        IntCellValue(1),
        TextCellValue('A'),
        TextCellValue('extra'),
      ]);
      final def = excel.getDefaultSheet();
      if (def != null) excel.delete(def);
      final bytes = excel.save()!;

      expect(
        () => reader.read(bytes),
        throwsA(isA<SheetParseException>()),
      );
    });
  });
}