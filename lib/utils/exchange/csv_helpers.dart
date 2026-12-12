import '../../utils/numeric_limits.dart';
import 'sheet_entity.dart';

/// Утилиты нормализации значений и структуры CSV.
///
/// Разделение ответственности:
///  * **парсеры** (`csvParseX`) принимают `String?` и возвращают
///    доменный тип (`double?`, `int?`, `bool?`, `String?` — ISO-дата).
///    Пустое / `null` → `null` (решение «дефолт vs required» — на
///    уровне `SheetEntity.fromRow`, PR3/PR4). Невалидное значение →
///    [SheetParseException].
///  * **форматтеры** (`csvFormatX`) принимают доменный тип и
///    возвращают строку для записи в CSV.
///  * **сериализация структуры**: [csvEscape] / [csvJoinLine] —
///    writer; [csvParseContent] — reader.
///
/// Кодировка (UTF-8 BOM) и снятие BOM — на уровне `ZipCsvWriter` /
/// `ZipCsvReader`, не здесь.

// ============ Структура CSV ============

/// Экранирует одно поле по RFC 4180:
/// поля с `;`, `"`, `\r`, `\n` оборачиваются в `"..."`,
/// внутренние `"` удваиваются.
String csvEscape(String value) {
  if (value.isEmpty) return '';
  final needsQuoting = value.contains(';') ||
      value.contains('"') ||
      value.contains('\r') ||
      value.contains('\n');
  if (!needsQuoting) return value;
  return '"${value.replaceAll('"', '""')}"';
}

/// Склеивает значения в одну CSV-строку (без `\r\n` в конце).
String csvJoinLine(List<String> values) =>
    values.map(csvEscape).join(';');

/// Парсит всё содержимое CSV-файла в список строк.
///
/// Разделитель — `;`. Конец строки — `\r\n` или `\n` **вне** кавычек.
/// Поля в кавычках могут содержать `\r\n`, `;`, `""`. Терпимо к
/// «голым» кавычкам посреди значения (считаются буквальными).
///
/// BOM **не** снимается — это ответственность `ZipCsvReader`
/// (снимает байты `EF BB BF` до декодирования UTF-8).
List<List<String>> csvParseContent(String content) {
  final rows = <List<String>>[];
  final currentRow = <String>[];
  final buffer = StringBuffer();
  bool inQuotes = false;
  int i = 0;

  void flushField() {
    currentRow.add(buffer.toString());
    buffer.clear();
  }

  void flushRow() {
    flushField();
    rows.add(List.unmodifiable(currentRow));
    currentRow.clear();
  }

  while (i < content.length) {
    final ch = content[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < content.length && content[i + 1] == '"') {
          buffer.write('"');
          i += 2;
        } else {
          inQuotes = false;
          i += 1;
        }
      } else {
        buffer.write(ch);
        i += 1;
      }
    } else {
      if (ch == '"' && buffer.isEmpty) {
        inQuotes = true;
        i += 1;
      } else if (ch == ';') {
        flushField();
        i += 1;
      } else if (ch == '\r' &&
          i + 1 < content.length &&
          content[i + 1] == '\n') {
        flushRow();
        i += 2;
      } else if (ch == '\n') {
        flushRow();
        i += 1;
      } else {
        buffer.write(ch);
        i += 1;
      }
    }
  }

  // Финальный flush, если файл не заканчивается на \r\n / \n.
  if (buffer.isNotEmpty || currentRow.isNotEmpty) {
    flushRow();
  }

  return rows;
}

// ============ double ============

/// `52.0 → "52"`, `52.5 → "52,5"`, `52.55 → "52,55"`.
/// Целые — без `.0`, дробные — с `,` (русский Excel).
/// NaN / Infinity / |value| >= [kMaxAbsNumericValue] → [ArgumentError]
/// (баг вызывающего). Порог — общая константа, чтобы парсер и форматтер
/// отсекали один и тот же диапазон.
String csvFormatDouble(double value) {
  if (value.isNaN || value.isInfinite) {
    throw ArgumentError('csvFormatDouble: non-finite value $value');
  }
  if (value.abs() >= kMaxAbsNumericValue) {
    throw ArgumentError('csvFormatDouble: value out of safe range: $value');
  }
  if (value == value.truncateToDouble()) {
    return value.toInt().toString();
  }
  return value.toString().replaceAll('.', ',');
}

/// Принимает `52,5` и `52.5`. Пусто / `null` → `null`.
/// Невалидное, non-finite (`1e999` → `Infinity`) или
/// `|value| >= kMaxAbsNumericValue` → [SheetParseException].
///
/// Non-finite проверяется **до** `toInt()` в `csvParseInt` и до
/// `jsonEncode` в `_saveData`: иначе `Infinity` проходил валидацию
/// (`v < 0` ложно) и ронял сохранение.
double? csvParseDouble(String? raw, {String? field}) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final parsed = double.tryParse(trimmed.replaceAll(',', '.'));
  if (parsed == null ||
      !parsed.isFinite ||
      parsed.abs() >= kMaxAbsNumericValue) {
    throw SheetParseException(
      '${field ?? 'value'}: cannot parse "$trimmed" as double',
    );
  }
  return parsed;
}

// ============ int ============

String csvFormatInt(int value) => value.toString();

/// Принимает `52`, `52.0`, `52,0` (усечение с нулевой дробной частью).
/// `52.5` / `52,5` / мусор → [SheetParseException].
/// Пусто / `null` → `null`.
///
/// Диапазон проверяется **в обеих ветках**: `int.tryParse` иначе
/// пропускает `9223372036854775807` (maxInt, а `_nextId = maxId + 1`
/// переполнился бы), а double-ветка — `1e20` (тихое насыщение maxInt) и
/// `1e999` (`Infinity` → `UnsupportedError` из `toInt()`, который
/// проходил мимо всех `on SheetParseException`).
int? csvParseInt(String? raw, {String? field}) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final asInt = int.tryParse(trimmed);
  if (asInt != null) {
    if (asInt >= kMaxAbsNumericValue || asInt <= -kMaxAbsNumericValue) {
      throw SheetParseException(
        '${field ?? 'value'}: int out of range: "$trimmed"',
      );
    }
    return asInt;
  }
  final asDouble = double.tryParse(trimmed.replaceAll(',', '.'));
  if (asDouble != null) {
    if (!asDouble.isFinite || asDouble.abs() >= kMaxAbsNumericValue) {
      throw SheetParseException(
        '${field ?? 'value'}: cannot parse "$trimmed" as int',
      );
    }
    if (asDouble.truncateToDouble() != asDouble) {
      throw SheetParseException(
        '${field ?? 'value'}: expected int, got "$trimmed"',
      );
    }
    final asInt2 = asDouble.toInt();
    if (asInt2.toDouble() != asDouble) {
      throw SheetParseException(
        '${field ?? 'value'}: int out of range: "$trimmed"',
      );
    }
    return asInt2;
  }
  throw SheetParseException(
    '${field ?? 'value'}: cannot parse "$trimmed" as int',
  );
}

// ============ bool ============

String csvFormatBool(bool value) => value ? 'true' : 'false';

/// `true/false/1/0/TRUE/FALSE/True/False` (case-insensitive).
/// Пусто / `null` → `null`. Иное → [SheetParseException].
bool? csvParseBool(String? raw, {String? field}) {
  if (raw == null) return null;
  final lowered = raw.trim().toLowerCase();
  if (lowered.isEmpty) return null;
  if (lowered == 'true' || lowered == '1') return true;
  if (lowered == 'false' || lowered == '0') return false;
  throw SheetParseException(
    '${field ?? 'value'}: expected bool, got "$raw"',
  );
}

// ============ date ============

/// `yyyy-MM-dd` (ISO, как в модели) → `dd.MM.yyyy` (для Excel).
/// Невалидная ISO-дата → [SheetParseException] (баг в `toRow`).
String csvFormatDate(String isoDate) {
  final dt = DateTime.tryParse(isoDate);
  if (dt == null) {
    throw SheetParseException('date: not a valid ISO date "$isoDate"');
  }
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(dt.day)}.${two(dt.month)}.${dt.year}';
}

/// Принимает `dd.MM.yyyy`, `dd/MM/yyyy`, `yyyy-MM-dd`, `yyyy/MM/dd`.
/// Возвращает ISO `yyyy-MM-dd`. Пусто / `null` → `null`.
/// Невалидное → [SheetParseException].
String? csvParseDate(String? raw, {String? field}) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  // dd.MM.yyyy / dd/MM/yyyy
  final dmy = RegExp(r'^(\d{1,2})[./](\d{1,2})[./](\d{4})$')
      .firstMatch(trimmed);
  if (dmy != null) {
    return _isoFromParts(
      y: int.parse(dmy.group(3)!),
      m: int.parse(dmy.group(2)!),
      d: int.parse(dmy.group(1)!),
      raw: trimmed,
      field: field,
    );
  }

  // yyyy-MM-dd / yyyy/MM/dd
  final ymd = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$')
      .firstMatch(trimmed);
  if (ymd != null) {
    return _isoFromParts(
      y: int.parse(ymd.group(1)!),
      m: int.parse(ymd.group(2)!),
      d: int.parse(ymd.group(3)!),
      raw: trimmed,
      field: field,
    );
  }

  throw SheetParseException(
    '${field ?? 'date'}: unsupported date format "$trimmed" '
    '(expected dd.MM.yyyy / dd/MM/yyyy / yyyy-MM-dd / yyyy/MM/dd)',
  );
}

String _isoFromParts({
  required int y,
  required int m,
  required int d,
  required String raw,
  String? field,
}) {
  final dt = DateTime(y, m, d);
  if (dt.year != y || dt.month != m || dt.day != d) {
    throw SheetParseException(
      '${field ?? 'date'}: invalid date "$raw"',
    );
  }
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
}