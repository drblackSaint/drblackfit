/// Формат файла обмена. Выбирается пользователем в диалоге экспорта,
/// автоопределяется при импорте через `detectFormat` (PR2).
enum ExportFormat {
  /// ZIP-архив с CSV-секциями (`;`, UTF-8 BOM, `\r\n`).
  zipCsv,

  /// Один XLSX-файл, по листу на секцию.
  xlsx,
}

extension ExportFormatMime on ExportFormat {
  String get mimeType => switch (this) {
        ExportFormat.xlsx =>
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        ExportFormat.zipCsv => 'application/zip',
      };
}