/// Безопасный диапазон числовых значений, общий для парсеров и
/// форматтеров (`lib/utils/exchange/csv_helpers.dart`,
/// `lib/utils/decimal_parse.dart`).
///
/// Одна константа на весь проект: CSV-импорт/экспорт и UI-парсер должны
/// отсекать одни и те же значения, иначе получается «импорт прошёл,
/// экспорт упал» (`csvFormatDouble` бросает `ArgumentError` при
/// `|value| >= 1e15`).
library;

/// Максимальное абсолютное значение, которое считается «безопасным»
/// числом.
///
/// `1e15` — предел `csvFormatDouble` (double точен до 2^53 ≈ 9e15, но
/// запас на форматирование/округление лучше оставить). Реальные веса,
/// объёмы, калории и длительности на много порядков меньше; для `id` и
/// `order` это ещё и защита от тихого насыщения `int` (maxInt =
/// 9223372036854775807 при `1e20`).
///
/// Значения `abs >= kMaxAbsNumericValue` и все non-finite (`Infinity`,
/// `NaN`) отклоняются парсерами как `SheetParseException`
/// (`csvParseDouble`/`csvParseInt`) или `null` (`tryParseDecimal`).
const double kMaxAbsNumericValue = 1e15;
