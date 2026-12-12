import 'package:material_ui/material_ui.dart';

/// Палитра семантических цветов приложения.
///
/// Material 3 ColorScheme покрывает базовые роли (surface, primary,
/// onSurface, error), но не покрывает специфичные для DrBlackFit маркеры:
/// «выполненная запись», «невыполненное кардио», «обучающая плашка»,
/// «выделенная карточка» и т.д. Они живут здесь.
///
/// Для светлой и тёмной темы — разные экземпляры (см. [AppColors.light]
/// и [AppColors.dark]). Виджеты берут цвета через [AppColors.of] и не
/// зависят от brightness.
///
/// При добавлении нового семантического цвета:
/// 1. Добавить поле в этот класс.
/// 2. Задать значения в [light] и [dark].
/// 3. Добавить в [copyWith] и [lerp].
/// 4. Использовать в виджете через `AppColors.of(context).xxx`.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  /// Градиент фона под всеми экранами.
  final LinearGradient scaffoldGradient;

  /// Запись журнала выполнена: фон, полоса слева, текст статуса.
  final Color successBg;
  final Color successBorder;
  final Color successText;

  /// Невыполненное кардио (тёплый бледный фон) и текст «частично
  /// выполнено» в заголовке дня.
  final Color warningBg;
  final Color warningText;

  /// Серая полоса слева у невыполненных записей.
  final Color neutralBorder;

  /// Фон выделенной карточки в списке / активного профиля.
  final Color selectedBg;

  /// Обучающая плашка в журнале.
  final Color tipsBg;
  final Color tipsBorder;
  final Color tipsText;
  final Color tipsIconColor;
  final Color tipsCloseColor;

  const AppColors({
    required this.scaffoldGradient,
    required this.successBg,
    required this.successBorder,
    required this.successText,
    required this.warningBg,
    required this.warningText,
    required this.neutralBorder,
    required this.selectedBg,
    required this.tipsBg,
    required this.tipsBorder,
    required this.tipsText,
    required this.tipsIconColor,
    required this.tipsCloseColor,
  });

  /// Возвращает палитру из текущей темы.
  ///
  /// Если тема не содержит [AppColors] (например, `MaterialApp` в тестах
  /// собран без `buildLightTheme` / `buildDarkTheme`) — возвращает
  /// светлую палитру как безопасный fallback, чтобы виджеты не падали.
  /// В проде `extensions` всегда задан явно, поэтому fallback не
  /// срабатывает.
  static AppColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppColors>() ??
        (theme.brightness == Brightness.dark
            ? AppColors.dark()
            : AppColors.light());
  }

  factory AppColors.light() {
    return const AppColors(
      scaffoldGradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.fromARGB(255, 225, 232, 243),
          Color.fromARGB(255, 204, 236, 220),
        ],
      ),
      // Контраст светлой темы посчитан по WCAG 2.1 против семи фонов,
      // на которых эти цвета реально появляются (warningBg/successBg,
      // оба края scaffoldGradient, surfaceContainerLow/High/Highest).
      // Нормы: 4.5:1 для текста, 3:1 для графики. Худшие точки:
      // successText 6.10, successBorder 3.98, warningText 4.95 —
      // все на surfaceContainerHighest. Пересчитывать при обновлении
      // Flutter (тона surfaceContainer* зависят от версии SDK).
      // См. `plans/spec/09-known-issues.md § Watchlist`.
      successBg: Color(0xFFE8F5E9),      // green.shade50
      successBorder: Color(0xFF2E7D32),  // green.shade800 — 3.98:1 (мин.)
      successText: Color(0xFF1B5E20),    // green.shade900 — 6.10:1 (мин.)
      warningBg: Color(0xFFFFF5F5),
      warningText: Color(0xFFA63D00),    // 4.95:1 (мин., фон #E0E4DB)
      neutralBorder: Color(0xFFBDBDBD),  // grey.shade400
      selectedBg: Color(0xFFE8F5E9),
      tipsBg: Color(0xFFECEFF1),         // blueGrey.shade50
      tipsBorder: Color(0xFFCFD8DC),     // blueGrey.shade100
      tipsText: Color(0xFF263238),       // blueGrey.shade900
      tipsIconColor: Color(0xFF546E7A),  // blueGrey.shade600
      tipsCloseColor: Color(0xFF455A64), // blueGrey.shade700
    );
  }

  factory AppColors.dark() {
    return const AppColors(
      scaffoldGradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF0F1518),
          Color(0xFF101D18),
        ],
      ),
      successBg: Color(0xFF163A1F),
      successBorder: Color(0xFF4CAF50),
      successText: Color(0xFF81C784),
      warningBg: Color(0xFF2E1E1D),
      warningText: Color(0xFFFFB74D),
      neutralBorder: Color(0xFF5A5A5A),
      selectedBg: Color(0xFF163A1F),
      tipsBg: Color(0xFF1D2429),
      tipsBorder: Color(0xFF2F3940),
      tipsText: Color(0xFFCFD8DC),
      tipsIconColor: Color(0xFF90A4AE),
      tipsCloseColor: Color(0xFFB0BEC5),
    );
  }

  @override
  AppColors copyWith({
    LinearGradient? scaffoldGradient,
    Color? successBg,
    Color? successBorder,
    Color? successText,
    Color? warningBg,
    Color? warningText,
    Color? neutralBorder,
    Color? selectedBg,
    Color? tipsBg,
    Color? tipsBorder,
    Color? tipsText,
    Color? tipsIconColor,
    Color? tipsCloseColor,
  }) {
    return AppColors(
      scaffoldGradient: scaffoldGradient ?? this.scaffoldGradient,
      successBg: successBg ?? this.successBg,
      successBorder: successBorder ?? this.successBorder,
      successText: successText ?? this.successText,
      warningBg: warningBg ?? this.warningBg,
      warningText: warningText ?? this.warningText,
      neutralBorder: neutralBorder ?? this.neutralBorder,
      selectedBg: selectedBg ?? this.selectedBg,
      tipsBg: tipsBg ?? this.tipsBg,
      tipsBorder: tipsBorder ?? this.tipsBorder,
      tipsText: tipsText ?? this.tipsText,
      tipsIconColor: tipsIconColor ?? this.tipsIconColor,
      tipsCloseColor: tipsCloseColor ?? this.tipsCloseColor,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      scaffoldGradient: LinearGradient.lerp(
        scaffoldGradient,
        other.scaffoldGradient,
        t,
      )!,
      successBg: Color.lerp(successBg, other.successBg, t)!,
      successBorder: Color.lerp(successBorder, other.successBorder, t)!,
      successText: Color.lerp(successText, other.successText, t)!,
      warningBg: Color.lerp(warningBg, other.warningBg, t)!,
      warningText: Color.lerp(warningText, other.warningText, t)!,
      neutralBorder: Color.lerp(neutralBorder, other.neutralBorder, t)!,
      selectedBg: Color.lerp(selectedBg, other.selectedBg, t)!,
      tipsBg: Color.lerp(tipsBg, other.tipsBg, t)!,
      tipsBorder: Color.lerp(tipsBorder, other.tipsBorder, t)!,
      tipsText: Color.lerp(tipsText, other.tipsText, t)!,
      tipsIconColor: Color.lerp(tipsIconColor, other.tipsIconColor, t)!,
      tipsCloseColor: Color.lerp(tipsCloseColor, other.tipsCloseColor, t)!,
    );
  }
}
