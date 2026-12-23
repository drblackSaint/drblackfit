import 'package:material_ui/material_ui.dart';

import '../data/tree_font_sizes.dart';

/// Размеры шрифтов деревьев как расширение темы.
///
/// По образцу [AppColors]: живёт в `ThemeData.extensions`, доступен из
/// любого виджета через [AppTypography.of] и имеет безопасный fallback на
/// [standard], поэтому тесты с голым `ThemeData` не падают.
///
/// Геттеры возвращают `double`: `TextStyle.fontSize` — `double?`, и
/// `.toDouble()` на каждом call site был бы шумом. Формулы производных
/// размеров — только в [TreeFontSizes], здесь они лишь реэкспортируются.
@immutable
class AppTypography extends ThemeExtension<AppTypography> {
  final TreeFontSizes sizes;

  const AppTypography(this.sizes);

  static const AppTypography standard = AppTypography(TreeFontSizes.standard);

  /// Заголовок группы верхнего уровня (год/категория).
  double get year => sizes.year.toDouble();

  /// Второй уровень (месяц / название дня).
  double get month => sizes.month.toDouble();

  /// Третий уровень (день).
  double get day => sizes.day.toDouble();

  /// Заголовок листа дерева.
  double get entryTitle => sizes.entryTitle.toDouble();

  /// Строка данных листа.
  double get entryDetails => sizes.entryDetails.toDouble();

  /// Подпись дня (`day − 1`).
  double get daySubtitle => sizes.daySubtitle.toDouble();

  /// Служебная подпись (`entryDetails − 2`).
  double get entryMeta => sizes.entryMeta.toDouble();

  /// Акцент в данных (`entryDetails + 2`).
  double get entryEmphasis => sizes.entryEmphasis.toDouble();

  /// Название упражнения внутри тренировочного дня (`entryTitle − 2`).
  double get trainingDayExerciseTitle => sizes.trainingDayExerciseTitle.toDouble();

  /// Размеры из текущей темы; без расширения — [standard].
  static AppTypography of(BuildContext context) =>
      Theme.of(context).extension<AppTypography>() ?? standard;

  @override
  AppTypography copyWith({TreeFontSizes? sizes}) =>
      AppTypography(sizes ?? this.sizes);

  @override
  AppTypography lerp(ThemeExtension<AppTypography>? other, double t) {
    if (other is! AppTypography) return this;
    final a = sizes, b = other.sizes;
    int lerpInt(int x, int y) => (x + (y - x) * t).round();
    return AppTypography(TreeFontSizes(
      year: lerpInt(a.year, b.year),
      month: lerpInt(a.month, b.month),
      day: lerpInt(a.day, b.day),
      entryTitle: lerpInt(a.entryTitle, b.entryTitle),
      entryDetails: lerpInt(a.entryDetails, b.entryDetails),
    ));
  }

  @override
  bool operator ==(Object other) =>
      other is AppTypography && other.sizes == sizes;

  @override
  int get hashCode => sizes.hashCode;

  @override
  String toString() => 'AppTypography($sizes)';
}
