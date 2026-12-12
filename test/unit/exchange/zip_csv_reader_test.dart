import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/exchange/sheet_entity.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/zip_csv_reader.dart';
import 'package:drblackfit/utils/exchange/zip_csv_writer.dart';

void main() {
  late ZipCsvReader reader;
  late ZipCsvWriter writer;

  setUp(() {
    reader = ZipCsvReader();
    writer = ZipCsvWriter();
  });

  /// Упаковывает набор файлов в ZIP. `name → байты`.
  List<int> buildZip(Map<String, List<int>> files) {
    final archive = Archive();
    for (final e in files.entries) {
      archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
    }
    return ZipEncoder().encode(archive);
  }

  /// Упаковывает CSV-содержимое с BOM и `\r\n` в ZIP.
  List<int> buildCsvZip(Map<String, String> files) {
    final archive = Archive();
    for (final e in files.entries) {
      final body = utf8.encode(e.value);
      final withBom = <int>[0xEF, 0xBB, 0xBF, ...body];
      archive.addFile(
        ArchiveFile(e.key, withBom.length, withBom),
      );
    }
    return ZipEncoder().encode(archive);
  }

  group('magic bytes', () {
    test('не-ZIP → SheetParseException', () async {
      expect(
        () => reader.read([1, 2, 3, 4]),
        throwsA(isA<SheetParseException>()),
      );
    });

    test('PK-сигнатура, мусор в 3–4 байте → SheetParseException',
        () async {
      expect(
        () => reader.read([0x50, 0x4B, 0xFF, 0xFF]),
        throwsA(isA<SheetParseException>()),
      );
    });

    test('пустой список → SheetParseException', () async {
      expect(
        () => reader.read([]),
        throwsA(isA<SheetParseException>()),
      );
    });

    test('PK-сигнатура, но мусор дальше → SheetParseException', () async {
      expect(
        () => reader.read([0x50, 0x4B, 0xFF, 0xFF, 0xFF]),
        throwsA(isA<SheetParseException>()),
      );
    });
  });

  group('чтение CSV', () {
    test('одна секция: заголовки + 2 строки', () async {
      final zip = buildCsvZip({
        'categories.csv': 'id;name;cardio\r\n'
            '1;Спина;false\r\n'
            '2;Кардио;true\r\n',
      });
      final payload = await reader.read(zip);
      expect(payload.sectionNames, ['categories']);
      final rows = payload['categories']!;
      expect(rows, hasLength(2));
      expect(rows[0], {'id': '1', 'name': 'Спина', 'cardio': 'false'});
      expect(rows[1], {'id': '2', 'name': 'Кардио', 'cardio': 'true'});
    });

    test('несколько секций', () async {
      final zip = buildCsvZip({
        'categories.csv': 'id;name\r\n1;A\r\n',
        'exercises.csv': 'id;name;category_id\r\n10;Жим;1\r\n',
      });
      final payload = await reader.read(zip);
      expect(
        payload.sectionNames.toSet(),
        {'categories', 'exercises'},
      );
    });

    test('без BOM — тоже валидно', () async {
      final body = utf8.encode('id;name\r\n1;A\r\n');
      final zip = buildZip({'categories.csv': body});
      final payload = await reader.read(zip);
      expect(payload['categories'], [
        {'id': '1', 'name': 'A'},
      ]);
    });

    test('пустая секция (только BOM) → [] строк', () async {
      final zip = buildCsvZip({'categories.csv': ''});
      final payload = await reader.read(zip);
      expect(payload['categories'], isEmpty);
    });

    test('только \\r\\n без заголовков → [] строк', () async {
      final body = utf8.encode('\r\n');
      final zip = buildZip({'categories.csv': body});
      final payload = await reader.read(zip);
      expect(payload['categories'], isEmpty);
    });

    test('пустые строки в середине / конце игнорируются', () async {
      final zip = buildCsvZip({
        'categories.csv': 'id;name\r\n'
            '1;A\r\n'
            '\r\n'
            ';;\r\n'
            '2;B\r\n'
            '\r\n',
      });
      final payload = await reader.read(zip);
      expect(payload['categories'], [
        {'id': '1', 'name': 'A'},
        {'id': '2', 'name': 'B'},
      ]);
    });

    test('экранирование ; " \\n сохраняется', () async {
      final zip = buildCsvZip({
        'workouts.csv': 'id;comment\r\n'
            '1;"a;b ""c""\nnew line"\r\n',
      });
      final payload = await reader.read(zip);
      expect(payload['workouts']!.first['comment'], 'a;b "c"\nnew line');
    });

    test('CRLF внутри кавычек не рвёт строку', () async {
      final zip = buildCsvZip({
        'workouts.csv': 'id;comment\r\n'
            '1;"line1\r\nline2"\r\n',
      });
      final payload = await reader.read(zip);
      expect(payload['workouts']!.first['comment'], 'line1\r\nline2');
    });

    test('значения с пробелами не обрезаются', () async {
      final zip = buildCsvZip({
        'x.csv': 'id;name\r\n1;  spaced  \r\n',
      });
      final payload = await reader.read(zip);
      expect(payload['x']!.first['name'], '  spaced  ');
    });
  });

  group('ошибки структуры', () {
    test('CP1251 (не UTF-8) → SheetParseException', () async {
      // "Привет" в CP1251: CF F0 E8 E2 E5 F2 — невалидная UTF-8
      // последовательность (CF — ведущий 2-байтного, F0 — ведущий
      // 4-байтного, F0 не является continuation-байтом для CF).
      final cp1251 = <int>[0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2];
      final withBom = <int>[0xEF, 0xBB, 0xBF, ...cp1251];
      final zip = buildZip({'categories.csv': withBom});
      await expectLater(
        () => reader.read(zip),
        throwsA(
          isA<SheetParseException>().having(
            (e) => e.message,
            'message',
            contains('не в кодировке UTF-8'),
          ),
        ),
      );
    });

    test('битый UTF-8 без BOM → SheetParseException', () async {
      final zip = buildZip({
        'x.csv': <int>[0xFF, 0xFE, 0xFD],
      });
      expect(
        () => reader.read(zip),
        throwsA(isA<SheetParseException>()),
      );
    });

    test('разное число колонок → SheetParseException с rowNumber', () async {
      final zip = buildCsvZip({
        'x.csv': 'id;name;cardio\r\n'
            '1;A;true\r\n'
            '2;B\r\n', // 2 колонки вместо 3
      });
      await expectLater(
        () => reader.read(zip),
        throwsA(
          isA<SheetParseException>().having(
            (e) => e.rowNumber,
            'rowNumber',
            3, // заголовок = 1, первая data = 2, вторая data = 3
          ),
        ),
      );
    });

    test('дубликат колонки в заголовке → SheetParseException', () async {
      final zip = buildCsvZip({
        'x.csv': 'id;name;name\r\n1;A;B\r\n',
      });
      expect(
        () => reader.read(zip),
        throwsA(
          isA<SheetParseException>().having(
            (e) => e.message,
            'message',
            contains('дубликат колонки'),
          ),
        ),
      );
    });

    test('пустое имя колонки в заголовке → SheetParseException', () async {
      final zip = buildCsvZip({
        'x.csv': 'id;;name\r\n1;A;B\r\n',
      });
      expect(
        () => reader.read(zip),
        throwsA(
          isA<SheetParseException>().having(
            (e) => e.message,
            'message',
            contains('пустое имя колонки'),
          ),
        ),
      );
    });
  });

  group('не-CSV содержимое архива игнорируется', () {
    test('txt в корне', () async {
      final zip = buildZip({
        'readme.txt': utf8.encode('hello'),
      });
      final payload = await reader.read(zip);
      expect(payload.sectionNames, isEmpty);
    });

    test('вложенная папка с .csv', () async {
      final zip = buildZip({
        'sub/categories.csv': utf8.encode('id\r\n1\r\n'),
      });
      final payload = await reader.read(zip);
      expect(payload.sectionNames, isEmpty);
    });

    test('картинка в корне рядом с CSV', () async {
      final zip = buildZip({
        'icon.png': <int>[0x89, 0x50, 0x4E, 0x47],
        'categories.csv': [
          0xEF, 0xBB, 0xBF,
          ...utf8.encode('id;name\r\n1;A\r\n'),
        ],
      });
      final payload = await reader.read(zip);
      expect(payload.sectionNames, ['categories']);
    });
  });

  group('round-trip writer → reader', () {
    test('кириллица, экранирование, несколько секций', () async {
      final original = SheetPayload(sections: {
        'categories': [
          {'id': '1', 'name': 'Спина', 'cardio': 'false'},
          {'id': '2', 'name': 'Кардио', 'cardio': 'true'},
        ],
        'exercises': [
          {'id': '10', 'name': 'Жим штанги лёжа', 'category_id': '1'},
        ],
        'workouts': [
          {
            'id': '100',
            'date': '29.10.2026',
            'weight': '52,5',
            'comment': 'a;b "c"\nnew line',
          },
        ],
      });

      final zip = await writer.write(original);
      final restored = await reader.read(zip);

      expect(
        restored.sectionNames.toSet(),
        original.sectionNames.toSet(),
      );
      for (final name in original.sectionNames) {
        expect(restored[name], original[name], reason: 'section $name');
      }
    });

    test('пустой payload', () async {
      final zip = await writer.write(SheetPayload());
      final payload = await reader.read(zip);
      expect(payload.sectionNames, isEmpty);
    });

    test('пустая секция', () async {
      final zip = await writer.write(
        SheetPayload(sections: {'categories': []}),
      );
      final payload = await reader.read(zip);
      expect(payload.sectionNames, ['categories']);
      expect(payload['categories'], isEmpty);
    });

    test('многострочные значения и trailing newline', () async {
      final original = SheetPayload(sections: {
        'x': [
          {'id': '1', 'text': 'line1\nline2\nline3'},
          {'id': '2', 'text': 'with "quotes" and ; semicolons'},
        ],
      });
      final zip = await writer.write(original);
      final restored = await reader.read(zip);
      expect(restored['x'], original['x']);
    });
  });
}