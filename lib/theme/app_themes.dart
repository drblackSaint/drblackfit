import 'package:material_ui/material_ui.dart';

import '../data/tree_font_sizes.dart';
import 'app_colors.dart';
import 'app_typography.dart';

/// Собирает светлую и тёмную темы приложения.
///
/// Базовая палитра — из `ColorScheme.fromSeed(seedColor: Colors.green)`
/// с разными brightness. Сверху навешиваются расширения темы:
/// [AppColors] (семантические цвета) и [AppTypography] (размеры шрифтов
/// деревьев). Дефолтный параметр [fontSizes] сохраняет все существующие
/// вызовы без аргументов рабочими.
ThemeData buildLightTheme({TreeFontSizes fontSizes = TreeFontSizes.standard}) {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: Colors.green,
    brightness: Brightness.light,
  );
  return _baseTheme(colorScheme).copyWith(
    extensions: [AppColors.light(), AppTypography(fontSizes)],
  );
}

ThemeData buildDarkTheme({TreeFontSizes fontSizes = TreeFontSizes.standard}) {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: Colors.green,
    brightness: Brightness.dark,
  );
  return _baseTheme(colorScheme).copyWith(
    extensions: [AppColors.dark(), AppTypography(fontSizes)],
  );
}

ThemeData _baseTheme(ColorScheme colorScheme) {
  return ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: Colors.transparent,
  );
}
