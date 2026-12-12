// lib/utils/pr_format.dart
import 'package:intl/intl.dart';

import 'pr_records.dart';

/// Значение рекорда в том же виде, что в карточках и истории:
/// 1ПМ — 2 знака, подход — `вес × повторы`, тоннаж — 1 знак.
String formatPrValue(PrMetric metric, PrRecord record) => switch (metric) {
  PrMetric.oneRm => '${record.value.toStringAsFixed(2)} кг',
  PrMetric.weight => '${formatPrWeight(record.weight)} кг × ${record.reps}',
  PrMetric.tonnage => '${record.value.toStringAsFixed(1)} кг',
};

/// Вес без лишнего нуля: 100, а не 100.0.
String formatPrWeight(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);

/// Дата `dd.MM.yyyy`; непарсимая строка возвращается как есть.
String formatPrDate(String isoDate) {
  final date = DateTime.tryParse(isoDate);
  if (date == null) return isoDate;
  return DateFormat('dd.MM.yyyy').format(date);
}
