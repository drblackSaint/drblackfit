import 'package:excel_plus/excel_plus.dart';

import 'payload_writer.dart';
import 'sheet_entity.dart';
import 'sheet_payload.dart';

/// Пишет [SheetPayload] в XLSX-файл, по одному листу на секцию.
///
/// Контракт файла:
///  * имя листа = `<sectionName>`. Ограничения Excel (≤ 31 символа,
///    без `\ / ? * [ ] :`) наш `SheetRegistry` соблюдает — имена
///    секций фиксированы (`workouts`, `trainingdays`, …);
///  * первая строка — заголовки; порядок колонок — порядок вставки
///    в `Map<String, String>`, который возвращает `SheetEntity.toRow`
///    (Dart `Map` — `LinkedHashMap`);
///  * типы ячеек:
///    - `true`/`false` → `BoolCellValue` (нативно для Excel);
///    - целые (`int.tryParse`) → `IntCellValue` (число, не текст);
///    - дробные (после `, → .`) → `DoubleCellValue`;
///    - пустая строка → `TextCellValue('')`;
///    - всё прочее (даты `dd.MM.yyyy`, имена, комментарии) →
///      `TextCellValue`.
///
/// **Числа пишутся нативно (не текстом)** — иначе pivot-таблицы в
/// Excel не работают. Следствие: `csvFormatDouble(52.5)` (`'52,5'`)
/// при записи → `DoubleCellValue(52.5)`, при чтении → `'52.5'`.
/// Побайтного round-trip для дробных нет — семантический, через
/// `csvParseDouble` (`52,5` и `52.5` → `52.5`). Для целых и bool
/// round-trip побайтный (`IntCellValue.value == '52'`,
/// `BoolCellValue.value == 'true'`).
///
/// Пустая секция (0 строк) → лист без содержимого. Пустой payload
/// (0 секций) → XLSX с одним дефолтным листом `Sheet1`: формат
/// XLSX не допускает книги без листов.
///
/// Writer не валидирует бизнес-правила — это `SheetEntity.validateRow`.
/// Но проверяет структурную целостность payload: все строки в секции
/// должны иметь одинаковый набор ключей (иначе таблица получится
/// «рваной» и round-trip сломается).
class XlsxWriter implements PayloadWriter {
  @override
  Future<List<int>> write(SheetPayload payload) async {
    final excel = Excel.createExcel();

    for (final sectionName in payload.sectionNames) {
      final rows = payload.sections[sectionName]!;
      final sheet = excel[sectionName];

      if (rows.isEmpty) continue;

      final headers = rows.first.keys.toList();

      // Defensive: разные строки с разным набором ключей — баг
      // SheetEntity.toRow (PR3) или ручного тестового payload.
      for (var i = 1; i < rows.length; i++) {
        final row = rows[i];
        final sameSet =
            row.length == headers.length && headers.every(row.containsKey);
        if (!sameSet) {
          throw SheetParseException(
            'Section "$sectionName": row ${i + 1} has columns '
            '${row.keys.toList()}, expected $headers',
          );
        }
      }

      sheet.appendRow(
        headers.map<CellValue>((h) => TextCellValue(h)).toList(),
      );

      for (final row in rows) {
        final cells = <CellValue>[];
        for (final header in headers) {
          cells.add(_toCellValue(row[header] ?? ''));
        }
        sheet.appendRow(cells);
      }
    }

    // Удаляем автосозданные пустые листы (обычно `Sheet1`), которых
    // нет в payload. Делаем это **после** заполнения — `excel_plus`
    // при save() может «возвращать» дефолтный лист, если удалить его
    // до создания пользовательских (см. round-trip-тест на несколько
    // листов). Пустой payload не трогаем: XLSX не допускает книгу без
    // листов, и `Sheet1` остаётся как валидный дефолт.
    if (payload.sectionNames.isNotEmpty) {
      final sectionsToKeep = payload.sectionNames.toSet();
      final toRemove = <String>[];
      for (final name in excel.tables.keys.toList()) {
        if (sectionsToKeep.contains(name)) continue;
        final sheet = excel.tables[name];
        if (sheet != null && sheet.rows.isEmpty) {
          toRemove.add(name);
        }
      }
      for (final name in toRemove) {
        excel.delete(name);
      }
    }

    final bytes = excel.save();
    if (bytes == null) {
      throw SheetParseException('Не удалось собрать XLSX-файл');
    }
    return bytes;
  }

  /// Приводит строковое значение из payload к нативному типу Excel,
  /// если это безопасно. Логика приоритетов: bool → int → double →
  /// текст. Даты остаются текстом в `dd.MM.yyyy` (см. контракт класса).
  CellValue _toCellValue(String value) {
    if (value.isEmpty) return TextCellValue('');
    if (value == 'true') return BoolCellValue(true);
    if (value == 'false') return BoolCellValue(false);
    final intValue = int.tryParse(value);
    if (intValue != null) return IntCellValue(intValue);
    final doubleValue = double.tryParse(value.replaceAll(',', '.'));
    if (doubleValue != null) return DoubleCellValue(doubleValue);
    return TextCellValue(value);
  }
}