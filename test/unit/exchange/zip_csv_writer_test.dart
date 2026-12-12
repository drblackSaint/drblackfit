import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/exchange/sheet_entity.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/zip_csv_writer.dart';

void main() {
  late ZipCsvWriter writer;

  setUp(() {
    writer = ZipCsvWriter();
  });

  /// Распаковывает ZIP, возвращает `имя → содержимое (String)`.
  Map<String, String> decodeZip(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final result = <String, String>{};
    for (final file in archive) {
      if (file.isFile) {
        final content = file.content as List<int>;
        // Снимаем BOM, декодируем.
        final payload = content.length >= 3 &&
                content[0] == 0xEF &&
                content[1] == 0xBB &&
                content[2] == 0xBF
            ? content.sublist(3)
            : content;
        result[file.name] = utf8.decode(payload);
      }
    }
    return result;
  }

  test('одна секция: заголовки + 2 строки, разделитель ;, \\r\\n', () async {
    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '1', 'name': 'Спина', 'cardio': 'false'},
        {'id': '2', 'name': 'Кардио', 'cardio': 'true'},
      ],
    });

    final bytes = await writer.write(payload);
    final files = decodeZip(bytes);

    expect(files.keys, ['categories.csv']);
    expect(
      files['categories.csv'],
      'id;name;cardio\r\n'
      '1;Спина;false\r\n'
      '2;Кардио;true\r\n',
    );
  });

  test('несколько секций — отдельные файлы', () async {
    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '1', 'name': 'A'},
      ],
      'exercises': [
        {'id': '10', 'name': 'Жим', 'category_id': '1'},
      ],
    });

    final files = decodeZip(await writer.write(payload));
    expect(files.keys.toSet(), {'categories.csv', 'exercises.csv'});
    expect(files['categories.csv'], 'id;name\r\n1;A\r\n');
    expect(files['exercises.csv'], 'id;name;category_id\r\n10;Жим;1\r\n');
  });

  test('BOM в каждом CSV', () async {
    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '1', 'name': 'A'},
      ],
    });
    final bytes = await writer.write(payload);
    final archive = ZipDecoder().decodeBytes(bytes);
    final file = archive.files.first;
    final content = file.content as List<int>;
    expect(content.length >= 3, isTrue);
    expect(content[0], 0xEF);
    expect(content[1], 0xBB);
    expect(content[2], 0xBF);
  });

  test('экранирование ; " \\n в значениях', () async {
    final payload = SheetPayload(sections: {
      'workouts': [
        {
          'id': '1',
          'comment': 'a;b "c"\nnew line',
        },
      ],
    });
    final files = decodeZip(await writer.write(payload));
    expect(files['workouts.csv'], 'id;comment\r\n1;"a;b ""c""\nnew line"\r\n');
  });

  test('кириллица', () async {
    final payload = SheetPayload(sections: {
      'exercises': [
        {'id': '1', 'name': 'Жим штанги лёжа'},
      ],
    });
    final files = decodeZip(await writer.write(payload));
    expect(files['exercises.csv'], contains('Жим штанги лёжа'));
  });

  test('пустая секция → только BOM', () async {
    final payload = SheetPayload(sections: {'categories': []});
    final bytes = await writer.write(payload);
    final archive = ZipDecoder().decodeBytes(bytes);
    final file = archive.files.first;
    final content = file.content as List<int>;
    expect(content, [0xEF, 0xBB, 0xBF]);
    expect(file.name, 'categories.csv');
  });

  test('пустой payload (0 секций) → валидный пустой ZIP', () async {
    final payload = SheetPayload();
    final bytes = await writer.write(payload);
    final archive = ZipDecoder().decodeBytes(bytes);
    expect(archive.files, isEmpty);
  });

  test('строки с разным набором колонок → SheetParseException', () async {
    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '1', 'name': 'A'},
        {'id': '2', 'cardio': 'true'}, // другой набор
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
    final files = decodeZip(await writer.write(payload));
    expect(files['x.csv'], 'c;a;b\r\n3;1;2\r\n');
  });

  test('много строк', () async {
    final payload = SheetPayload(sections: {
      'workouts': [
        for (var i = 1; i <= 5; i++)
          {'id': '$i', 'date': '2026-10-0$i', 'weight': '${50 + i},5'},
      ],
    });
    final files = decodeZip(await writer.write(payload));
    final lines = files['workouts.csv']!.split('\r\n');
    // заголовок + 5 строк + trailing ""
    expect(lines.length, 7);
    expect(lines[0], 'id;date;weight');
    expect(lines[1], '1;2026-10-01;51,5');
  });
}