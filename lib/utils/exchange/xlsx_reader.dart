import 'package:excel_plus/excel_plus.dart';
import 'package:flutter/foundation.dart';

import 'payload_reader.dart';
import 'sheet_entity.dart';
import 'sheet_payload.dart';
import '../zip_guard.dart';
import '../zip_signature.dart';

/// Читает [SheetPayload] из XLSX-файла, по одному листу на секцию.
///
/// Контракт файла — зеркален [XlsxWriter] (PR2):
///  * имя листа = `<sectionName>`;
///  * первая непустая строка — заголовки; порядок колонок — порядок
///    ячеек в этой строке;
///  * значения нормализуются в `String`
///    (`IntCellValue → "42"`, `DoubleCellValue → "52.5"`,
///    `BoolCellValue → "true"/"false"`, `DateCellValue → "yyyy-MM-dd"`);
///  * пустые строки (все ячейки пусты) пропускаются;
///  * пустые хвостовые ячейки отбрасываются; недостающие —
///    дополняются пустыми (`обязательность` проверяет
///    `SheetEntity.validateRow`, PR4).
///
/// Строгость:
///  * не-ZIP / битый ZIP / битый XLSX → [SheetParseException];
///  * XLSX без листов → [SheetParseException];
///  * дубликат / пустое имя колонки в заголовке →
///    [SheetParseException];
///  * в data-строке больше значений, чем заголовков →
///    [SheetParseException] с `rowNumber`.
///
/// Формулы: `excel_plus` не отдаёт кэшированное значение формулы —
/// только строку формулы. Per plan §4.10 (`кэш отсутствует`) читаем
/// как `''` (пустая строка).
///
/// Merged cells: XLSX-спецификация хранит значение только в верхней
/// левой ячейке диапазона — `sheet.rows` естественно отдаёт `null`
/// для остальных ячеек, что соответствует «значение только в
/// top-left, остальные пустые».
///
/// Reader не валидирует бизнес-правила — это `SheetEntity.validateRow`.
class XlsxReader implements PayloadReader {
  @override
  Future<SheetPayload> read(List<int> bytes) async {
    if (!hasValidZipSignature(bytes)) {
      throw SheetParseException(
        'Не удалось открыть XLSX: файл повреждён или имеет '
        'неподдерживаемый формат.',
      );
    }

    final Excel excel;
    try {
      ZipGuard.decode(bytes, limits: ArchiveLimits.exchange);
      excel = Excel.decodeBytes(bytes);
    } catch (e, st) {
      debugPrint('XlsxReader: decodeBytes failed: $e\n$st');
      throw SheetParseException('Не удалось открыть XLSX: $e');
    }

    if (excel.tables.isEmpty) {
      throw SheetParseException(
        'Не удалось открыть XLSX: файл не содержит ни одного листа.',
      );
    }

    final sections = <String, List<Map<String, String>>>{};
    for (final entry in excel.tables.entries) {
      sections[entry.key] = _readSheet(entry.key, entry.value);
    }
    return SheetPayload(sections: sections);
  }

  List<Map<String, String>> _readSheet(String sheetName, Sheet sheet) {
    final rows = sheet.rows;
    if (rows.isEmpty) return const [];

    int headerRowIdx = -1;
    for (var i = 0; i < rows.length; i++) {
      if (_rowHasAnyValue(rows[i])) {
        headerRowIdx = i;
        break;
      }
    }
    if (headerRowIdx == -1) return const [];

    final headers = <String>[];
    for (final data in rows[headerRowIdx]) {
      headers.add(_cellToString(data));
    }
    while (headers.isNotEmpty && headers.last.isEmpty) {
      headers.removeLast();
    }
    if (headers.isEmpty) return const [];

    final seen = <String>{};
    for (final h in headers) {
      if (h.isEmpty) {
        throw SheetParseException(
          'Секция "$sheetName": пустое имя колонки в заголовке.',
        );
      }
      if (!seen.add(h)) {
        throw SheetParseException(
          'Секция "$sheetName": дубликат колонки "$h" в заголовке.',
        );
      }
    }

    final dataRows = <Map<String, String>>[];
    for (var i = headerRowIdx + 1; i < rows.length; i++) {
      final row = rows[i];
      if (!_rowHasAnyValue(row)) continue;

      final values = <String>[];
      for (final data in row) {
        values.add(_cellToString(data));
      }
      while (values.isNotEmpty && values.last.isEmpty) {
        values.removeLast();
      }

      if (values.length > headers.length) {
        throw SheetParseException(
          'Секция "$sheetName": строка ${i + 1} содержит '
          '${values.length} колонок, ожидалось ${headers.length}.',
          rowNumber: i + 1,
        );
      }
      while (values.length < headers.length) {
        values.add('');
      }

      final map = <String, String>{};
      for (var j = 0; j < headers.length; j++) {
        map[headers[j]] = values[j];
      }
      dataRows.add(map);
    }

    return dataRows;
  }

  bool _rowHasAnyValue(List<Data?> row) {
    for (final data in row) {
      if (_cellToString(data).isNotEmpty) return true;
    }
    return false;
  }

  String _cellToString(Data? data) {
    if (data == null) return '';
    final cell = data.value;
    if (cell == null) return '';
    if (cell is TextCellValue) {
      return cell.value.text ?? '';
    }
    if (cell is IntCellValue) {
      return cell.value.toString();
    }
    if (cell is DoubleCellValue) {
      final v = cell.value;
      if (v.isNaN || v.isInfinite) return '';
      if (v == v.truncateToDouble()) return v.toInt().toString();
      return v.toString();
    }
    if (cell is BoolCellValue) {
      return cell.value ? 'true' : 'false';
    }
    if (cell is DateCellValue) {
      final y = cell.year;
      final m = cell.month;
      final d = cell.day;
      String two(int n) => n.toString().padLeft(2, '0');
      return '$y-${two(m)}-${two(d)}';
    }
    if (cell is FormulaCellValue) {
      // excel_plus не даёт доступ к кэшированному значению формулы.
      // Per plan §4.10 — пустая строка.
      return '';
    }
    return '';
  }
}
