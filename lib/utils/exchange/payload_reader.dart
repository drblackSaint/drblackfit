import 'sheet_payload.dart';

/// Абстракция чтения [SheetPayload] из байтов файла обмена.
///
/// Реализации (PR1/PR2):
///  * `ZipCsvReader` — ZIP с CSV-секциями;
///  * `XlsxReader` — XLSX, по листу на секцию.
///
/// Контракт:
///  * Все значения возвращаются как `String` — нормализация (дата
///    → `yyyy-MM-dd`, число → `52.5`, bool → `true`/`false`, пустая
///    ячейка → `''`) выполняется в `SheetEntity<T>.fromRow` (PR3/PR4),
///    **не** в ридере.
///  * Отсутствующая опциональная секция — валидно, в payload её просто
///    не будет (`hasSection == false`).
///  * Обязательные секции (по `SheetRegistry`) проверяет `DataImporter`
///    (PR4), не ридер.
///
/// Бросает `SheetParseException` при любой ошибке чтения (битый ZIP,
/// не UTF-8, повреждённый XLSX и т.п.). Ссылка в doc-комментарии на
/// `SheetParseException` не разрешается как тип — импортировать
/// `sheet_entity.dart` ради doc-ссылки не нужно (иначе получим
/// зависимость `reader → sheet_entity`, которая тут не по делу).
abstract interface class PayloadReader {
  Future<SheetPayload> read(List<int> bytes);
}