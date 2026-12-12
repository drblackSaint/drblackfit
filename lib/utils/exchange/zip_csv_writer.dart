import 'dart:convert';

import 'package:archive/archive.dart';

import 'csv_helpers.dart';
import 'payload_writer.dart';
import 'sheet_entity.dart';
import 'sheet_payload.dart';

/// Пишет [SheetPayload] в ZIP-архив, по одному CSV-файлу на секцию.
///
/// Контракт файла:
///  * имя файла: `<sectionName>.csv`;
///  * разделитель `;`, конец строки `\r\n`;
///  * кодировка UTF-8 **с BOM** (`EF BB BF`) в начале каждого файла —
///    чтобы русский Excel распознавал кодировку без диалога;
///  * заголовки — первая строка; порядок колонок — порядок вставки
///    в `Map<String, String>`, который возвращает `SheetEntity.toRow`
///    (Dart `Map` — `LinkedHashMap`, порядок сохраняется);
///  * пустая секция (0 строк) → файл, содержащий только BOM.
///
/// Writer не валидирует бизнес-правила — это `SheetEntity.validateRow`.
/// Но проверяет структурную целостность payload: все строки в секции
/// должны иметь одинаковый набор ключей (иначе CSV получится
/// «рваным» и round-trip сломается).
class ZipCsvWriter implements PayloadWriter {
  @override
  Future<List<int>> write(SheetPayload payload) async {
    final archive = Archive();
    for (final sectionName in payload.sectionNames) {
      final rows = payload.sections[sectionName]!;
      final csvBytes = _encodeSection(sectionName, rows);
      archive.addFile(
        ArchiveFile('$sectionName.csv', csvBytes.length, csvBytes),
      );
    }
    return ZipEncoder().encode(archive);
  }

  List<int> _encodeSection(
    String sectionName,
    List<Map<String, String>> rows,
  ) {
    final buffer = StringBuffer();

    if (rows.isNotEmpty) {
      final headers = rows.first.keys.toList();
      // Defensive: разные строки с разным набором ключей — баг
      // SheetEntity.toRow (PR3) или ручного тестового payload.
      // Пишем как SheetParseException, чтобы не собирать битый CSV.
      for (var i = 1; i < rows.length; i++) {
        final row = rows[i];
        final sameSet = row.length == headers.length &&
            headers.every(row.containsKey);
        if (!sameSet) {
          throw SheetParseException(
            'Section "$sectionName": row ${i + 1} has columns '
            '${row.keys.toList()}, expected $headers',
          );
        }
      }

      buffer.write(csvJoinLine(headers));
      buffer.write('\r\n');
      for (final row in rows) {
        final values = headers.map((h) => row[h] ?? '').toList();
        buffer.write(csvJoinLine(values));
        buffer.write('\r\n');
      }
    }

    final body = utf8.encode(buffer.toString());
    return <int>[0xEF, 0xBB, 0xBF, ...body];
  }
}