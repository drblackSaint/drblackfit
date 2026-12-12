import 'sheet_payload.dart';

/// Абстракция записи [SheetPayload] в байты файла обмена.
///
/// Реализации (PR1/PR2):
///  * `ZipCsvWriter` — ZIP-архив, по CSV-файлу на секцию;
///  * `XlsxWriter` — XLSX, по листу на секцию.
///
/// Реализация **не** валидирует содержимое — это делает `SheetEntity<T>`
/// при формировании payload. Writer только сериализует.
///
/// Бросает [SheetParseException] при невозможности сериализовать
/// (например, невалидная дата — но это должно отлавливаться раньше,
/// на уровне `toRow`).
abstract interface class PayloadWriter {
  /// Сериализует [payload] в байты. Возвращает полный файл — ZIP или XLSX.
  Future<List<int>> write(SheetPayload payload);
}