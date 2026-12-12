import 'package:excel_plus/excel_plus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/exchange/sheet_entity.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/xlsx_writer.dart';

void main() {
  late XlsxWriter writer;

  setUp(() {
    writer = XlsxWriter();
  });

  String? cellText(Data? data) {
    if (data == null) return null;
    final v = data.value;
    if (v is TextCellValue) return v.value.text ?? '';
    if (v is IntCellValue) return v.value.toString();
    if (v is DoubleCellValue) {
      final d = v.value;
      return d == d.truncateToDouble() ? d.toInt().toString() : d.toString();
    }
    if (v is BoolCellValue) return v.value ? 'true' : 'false';
    return null;
  }

  test('один лист: заголовки + данные', () async {
    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '1', 'name': 'Спина', 'cardio': 'false'},
        {'id': '2', 'name': 'Кардио', 'cardio': 'true'},
      ],
    });
    final bytes = await writer.write(payload);
    final excel = Excel.decodeBytes(bytes);
    expect(excel.tables.keys, contains('categories'));
    final sheet = excel.tables['categories']!;
    expect(sheet.rows.length, greaterThanOrEqualTo(3));
    expect(cellText(sheet.rows[0][0]), 'id');
    expect(cellText(sheet.rows[0][1]), 'name');
    expect(cellText(sheet.rows[0][2]), 'cardio');
    expect(cellText(sheet.rows[1][0]), '1');
    expect(cellText(sheet.rows[1][1]), 'Спина');
    expect(cellText(sheet.rows[1][2]), 'false');
    expect(cellText(sheet.rows[2][0]), '2');
    expect(cellText(sheet.rows[2][1]), 'Кардио');
    expect(cellText(sheet.rows[2][2]), 'true');
  });

  test('несколько листов', () async {
    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '1', 'name': 'A'},
      ],
      'exercises': [
        {'id': '10', 'name': 'Жим', 'category_id': '1'},
      ],
    });
    final bytes = await writer.write(payload);
    final excel = Excel.decodeBytes(bytes);
    expect(excel.tables.keys.toSet(), {'categories', 'exercises'});
  });

  test('bool → BoolCellValue', () async {
    final payload = SheetPayload(sections: {
      'x': [
        {'flag': 'true'},
        {'flag': 'false'},
      ],
    });
    final bytes = await writer.write(payload);
    final excel = Excel.decodeBytes(bytes);
    final sheet = excel.tables['x']!;
    expect(sheet.rows[1][0]!.value, isA<BoolCellValue>());
    expect(sheet.rows[2][0]!.value, isA<BoolCellValue>());
  });

  test('int → IntCellValue', () async {
    final payload = SheetPayload(sections: {
      'x': [
        {'id': '1'},
        {'id': '42'},
      ],
    });
    final bytes = await writer.write(payload);
    final excel = Excel.decodeBytes(bytes);
    final sheet = excel.tables['x']!;
    expect(sheet.rows[1][0]!.value, isA<IntCellValue>());
    expect(sheet.rows[2][0]!.value, isA<IntCellValue>());
  });

  test('double (с точкой и с запятой) → DoubleCellValue', () async {
    final payload = SheetPayload(sections: {
      'x': [
        {'weight': '52.5'},
        {'weight': '52,5'},
      ],
    });
    final bytes = await writer.write(payload);
    final excel = Excel.decodeBytes(bytes);
    final sheet = excel.tables['x']!;
    expect(sheet.rows[1][0]!.value, isA<DoubleCellValue>());
    expect(sheet.rows[2][0]!.value, isA<DoubleCellValue>());
  });

  test('текст → TextCellValue', () async {
    final payload = SheetPayload(sections: {
      'x': [
        {'name': 'Жим штанги лёжа'},
      ],
    });
    final bytes = await writer.write(payload);
    final excel = Excel.decodeBytes(bytes);
    final sheet = excel.tables['x']!;
    expect(sheet.rows[1][0]!.value, isA<TextCellValue>());
  });

  test('кириллица сохраняется', () async {
    final payload = SheetPayload(sections: {
      'exercises': [
        {'id': '1', 'name': 'Жим штанги лёжа'},
      ],
    });
    final bytes = await writer.write(payload);
    final excel = Excel.decodeBytes(bytes);
    final sheet = excel.tables['exercises']!;
    expect(cellText(sheet.rows[1][1]), 'Жим штанги лёжа');
  });

  test('пустая секция → лист без строк', () async {
    final payload = SheetPayload(sections: {'categories': []});
    final bytes = await writer.write(payload);
    final excel = Excel.decodeBytes(bytes);
    expect(excel.tables.keys, contains('categories'));
    expect(excel.tables['categories']!.rows, isEmpty);
  });

  test('пустой payload → один дефолтный Sheet1', () async {
    final payload = SheetPayload();
    final bytes = await writer.write(payload);
    final excel = Excel.decodeBytes(bytes);
    expect(excel.tables.keys, contains('Sheet1'));
    expect(excel.tables['Sheet1']!.rows, isEmpty);
  });

  test('строки с разным набором колонок → SheetParseException', () async {
    final payload = SheetPayload(sections: {
      'x': [
        {'id': '1', 'name': 'A'},
        {'id': '2', 'cardio': 'true'},
      ],
    });
    expect(
      () => writer.write(payload),
      throwsA(isA<SheetParseException>()),
    );
  });

  test('порядок колонок = порядок ключей в первой строке', () async {
    final payload = SheetPayload(sections: {
      'x': [
        {'c': '3', 'a': '1', 'b': '2'},
      ],
    });
    final bytes = await writer.write(payload);
    final excel = Excel.decodeBytes(bytes);
    final sheet = excel.tables['x']!;
    expect(cellText(sheet.rows[0][0]), 'c');
    expect(cellText(sheet.rows[0][1]), 'a');
    expect(cellText(sheet.rows[0][2]), 'b');
  });

  test('дата dd.MM.yyyy пишется как текст (не DateCellValue)', () async {
    final payload = SheetPayload(sections: {
      'workouts': [
        {'id': '1', 'date': '29.10.2026'},
      ],
    });
    final bytes = await writer.write(payload);
    final excel = Excel.decodeBytes(bytes);
    final sheet = excel.tables['workouts']!;
    expect(sheet.rows[1][1]!.value, isA<TextCellValue>());
    expect(cellText(sheet.rows[1][1]), '29.10.2026');
  });
}