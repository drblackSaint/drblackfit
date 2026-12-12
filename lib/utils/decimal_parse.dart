/// Разбор пользовательского ввода числа.
///
/// `double.tryParse` не понимает запятую как десятичный разделитель.
/// На мобильных клавиатурах с русской локалью десятичный разделитель —
/// запятая, и `TextInputType.numberWithOptions(decimal: true)` показывает
/// именно её. Пользователь физически не может ввести точку.
///
/// Не использовать для десериализации JSON: там запятая невалидна,
/// это делает `json_helpers.dart` (`asDoubleOr`).
///
/// Используется везде, где текст приходит из `TextEditingController`:
/// - `training_day_dialog.dart` (_AddExerciseDialog, _EditExerciseDialog)
/// - `workout_entry_dialog.dart` (_save)
/// - `settings_screen.dart` (height, weight)
/// - `measurement_dialog.dart` (validator)
/// - `measurement_category_dialog.dart` (validator)
/// - `number_field_with_buttons.dart` (_currentValue)
///
/// См. `09-known-issues.md § By design` (числа в UI — всегда с точкой).
library;

import 'numeric_limits.dart';

/// Trim + замена запятой на точку + `double.tryParse`.
///
/// - `null` / пустая строка → `null`.
/// - `"50,5"` → `50.5`.
/// - `" 50.5 "` → `50.5`.
/// - `"50,,5"`, `"5.0.5"`, `"abc"` → `null`.
/// - `"NaN"`, `"Infinity"`, `"1e999"` → `null` (non-finite не число
///   для UI: иначе `jsonEncode(Infinity)` падал бы в `_saveData`, а
///   память расходилась бы с диском).
/// - `|value| >= kMaxAbsNumericValue` (1e15) → `null` (симметрично
///   `csvFormatDouble`/`csvParseDouble`; вызывающий валидатор покажет
///   «не число», а не сохранит значение, которое не сериализуется).
///
/// Вызывающему **не** нужно проверять `isFinite` дополнительно — это
/// делается здесь.
double? tryParseDecimal(String? text) {
  if (text == null) return null;
  final normalized = text.trim().replaceAll(',', '.');
  if (normalized.isEmpty) return null;
  final parsed = double.tryParse(normalized);
  if (parsed == null ||
      !parsed.isFinite ||
      parsed.abs() >= kMaxAbsNumericValue) {
    return null;
  }
  return parsed;
}