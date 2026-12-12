import 'package:flutter/foundation.dart';

import 'export_format.dart';
import 'sheet_entity.dart';
import '../zip_guard.dart';
import '../zip_signature.dart';

/// Определяет формат файла обмена по имени/расширению и magic bytes.
///
/// Используется **UI-слоем** один раз после выбора файла, чтобы
/// показать пользователю распознанный формат. Дальше `bytes` и
/// `format` передаются в `previewImport` / `applyImport` — повторно
/// `detectFormat` не вызывается (per plan §3.6, устраняет
/// неоднозначность M1/M2).
///
/// Приоритет:
///  1. Расширение `.xlsx` → [ExportFormat.xlsx]; `.zip` → [ExportFormat.zipCsv].
///     Расширение считается «намерением пользователя» и имеет
///     приоритет над magic bytes.
///  2. Иначе — по magic bytes:
///     - `PK` + валидная ZIP-сигнатура → ZIP; внутри ищем
///       `[Content_Types].xml` (признак OOXML/XLSX). Есть → xlsx;
///       нет → zipCsv.
///  3. Не ZIP → [SheetParseException] «Неизвестный формат файла».
///
/// Case-insensitive к расширению (`.XLSX`, `.ZIP` тоже работают).
///
/// Бросает [SheetParseException] с понятным сообщением, если формат
/// не распознан. Все прочие исключения (битый ZIP при попытке
/// распознать XLSX) ловятся и трактуются как «не XLSX».
ExportFormat detectFormat(String path, List<int> bytes) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.xlsx')) return ExportFormat.xlsx;
  if (lower.endsWith('.zip')) return ExportFormat.zipCsv;

  if (hasValidZipSignature(bytes)) {
    return _looksLikeXlsx(bytes) ? ExportFormat.xlsx : ExportFormat.zipCsv;
  }

  throw SheetParseException('Неизвестный формат файла');
}

/// Признак OOXML: в корне ZIP есть `[Content_Types].xml`.
///
/// Это обязательный файл любого OOXML-документа (xlsx/docx/pptx) и
/// отсутствует в обычных ZIP с CSV-секциями. Проверки одного этого
/// файла достаточно — так делают `file_type`, `mime`, `file` (Unix)
/// и другие определители типов.
///
/// Любое исключение при декодировании → `false` (не XLSX). Это
/// безопасно: `detectFormat` вызывается только после
/// `_hasValidZipSignature`, и мы уже знаем, что перед нами
/// валидный по сигнатуре ZIP.
bool _looksLikeXlsx(List<int> bytes) {
  try {
    final archive = ZipGuard.decode(bytes, limits: ArchiveLimits.exchange);
    for (final file in archive) {
      if (file.name == '[Content_Types].xml') return true;
    }
    return false;
  } catch (e, st) {
    debugPrint('detectFormat: decode failed: $e\n$st');
    return false;
  }
}
