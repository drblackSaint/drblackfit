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

/// Типографические стили ролей журнала — единственный источник для
/// [WorkoutTable] (`lib/widgets/workout_table.dart`) и
/// [TreeFontPreview] (`lib/widgets/tree_font_preview.dart`).
///
/// Размеры берутся только из [typo] ([AppTypography] → [TreeFontSizes]);
/// метрики, начертание и семейство — из базовых стилей [textTheme]:
/// [bodyLarge] для заголовков уровней/групп/карточки, [bodyMedium] для
/// подписи дня, данных, меты и акцента.
@immutable
class JournalTextStyles {
  const JournalTextStyles({required this.typo, required this.textTheme});

  /// Размеры ролей (`AppTypography` → `TreeFontSizes`).
  final AppTypography typo;

  /// Базовые текстовые стили темы (должны быть локализованными:
  /// `Theme.of(context).textTheme`).
  final TextTheme textTheme;

  /// Заголовки уровней: `bodyLarge` + размер + вес.
  TextStyle _title(double size, FontWeight weight) =>
      (textTheme.bodyLarge ?? const TextStyle())
          .copyWith(fontSize: size, fontWeight: weight);

  /// Теловые строки: `bodyMedium` + размер.
  TextStyle _body(double size) =>
      (textTheme.bodyMedium ?? const TextStyle()).copyWith(fontSize: size);

  /// Заголовок года: `bodyLarge`, `year`, bold.
  TextStyle get yearTitle => _title(typo.year, FontWeight.bold);

  /// Заголовок месяца: `bodyLarge`, `month`, w600.
  TextStyle get monthTitle => _title(typo.month, FontWeight.w600);

  /// Заголовок дня: `bodyLarge`, `day`, w500.
  TextStyle get dayTitle => _title(typo.day, FontWeight.w500);

  /// Заголовок группы упражнений: `bodyLarge`, `entryTitle`, w600.
  TextStyle get groupTitle => _title(typo.entryTitle, FontWeight.w600);

  /// Корень заголовка карточки (в т.ч. суффикс категории):
  /// `bodyLarge`, `entryTitle`, w400.
  TextStyle get cardTitle => _title(typo.entryTitle, FontWeight.normal);

  /// Полное начертание имени упражнения (`cardTitle` + bold).
  TextStyle get cardTitleName => cardTitle.copyWith(fontWeight: FontWeight.bold);

  /// Подпись дня: `bodyMedium`, `daySubtitle`.
  TextStyle get daySubtitle => _body(typo.daySubtitle);

  /// Строка данных карточки / комментарий: `bodyMedium`, `entryDetails`.
  TextStyle get entryDetails => _body(typo.entryDetails);

  /// Мета-сводка группы: `bodyMedium`, `entryMeta`.
  TextStyle get entryMeta => _body(typo.entryMeta);

  /// 🏆 акцент inline в данных: `bodyMedium`, `entryEmphasis`.
  TextStyle get entryEmphasis => _body(typo.entryEmphasis);
}
