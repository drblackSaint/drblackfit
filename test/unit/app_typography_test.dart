import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/tree_font_sizes.dart';
import 'package:drblackfit/theme/app_colors.dart';
import 'package:drblackfit/theme/app_themes.dart';
import 'package:drblackfit/theme/app_typography.dart';

/// Unit-тесты `ThemeExtension` размеров шрифтов деревьев.
///
/// Геттеры — `double`, поэтому их можно передавать в `TextStyle.fontSize`
/// без `.toDouble()`; `lerp` обязан корректно работать, потому что
/// `MaterialApp` анимирует смену темы через `AnimatedTheme`.
void main() {
  group('AppTypography.standard', () {
    const typo = AppTypography.standard;

    test('пользовательские геттеры — double', () {
      expect(typo.year, 16.0);
      expect(typo.month, 14.0);
      expect(typo.day, 12.0);
      expect(typo.entryTitle, 16.0);
      expect(typo.entryDetails, 14.0);
      expect(typo.year, isA<double>());
      expect(typo.entryDetails, isA<double>());
    });

    test('производные геттеры — double', () {
      expect(typo.daySubtitle, 11.0);
      expect(typo.entryMeta, 12.0);
      expect(typo.entryEmphasis, 16.0);
      expect(typo.trainingDayExerciseTitle, 14.0);
      expect(typo.trainingDayExerciseTitle, isA<double>());
      expect(
        const AppTypography(TreeFontSizes(entryTitle: 26))
            .trainingDayExerciseTitle,
        24.0,
      );
    });

    test('sizes — это TreeFontSizes.standard', () {
      expect(typo.sizes, TreeFontSizes.standard);
    });
  });

  group('of(context)', () {
    testWidgets('без расширения в теме → standard (fallback)', (tester) async {
      late AppTypography typo;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(),
          home: Builder(builder: (context) {
            typo = AppTypography.of(context);
            return const SizedBox.shrink();
          }),
        ),
      );
      expect(typo, AppTypography.standard);
    });

    testWidgets('с расширением в теме → размеры из темы', (tester) async {
      const sizes = TreeFontSizes(year: 24, day: 20);
      late AppTypography typo;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(fontSizes: sizes),
          home: Builder(builder: (context) {
            typo = AppTypography.of(context);
            return const SizedBox.shrink();
          }),
        ),
      );
      expect(typo.sizes, sizes);
      expect(typo.year, 24.0);
      expect(typo.day, 20.0);
    });

    testWidgets('тёмная тема тоже несёт AppTypography', (tester) async {
      const sizes = TreeFontSizes(month: 22);
      late AppTypography typo;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(fontSizes: sizes),
          home: Builder(builder: (context) {
            typo = AppTypography.of(context);
            return const SizedBox.shrink();
          }),
        ),
      );
      expect(typo.sizes, sizes);
    });
  });

  group('темы', () {
    test('buildLightTheme без аргументов даёт стандартные размеры', () {
      final theme = buildLightTheme();
      expect(theme.extension<AppTypography>()?.sizes,
          TreeFontSizes.standard);
      // AppColors не потерян: расширения не взаимозаменяемы.
      expect(theme.extension<AppColors>(), isNotNull);
    });

    test('buildDarkTheme без аргументов даёт стандартные размеры', () {
      final theme = buildDarkTheme();
      expect(theme.extension<AppTypography>()?.sizes,
          TreeFontSizes.standard);
      expect(theme.extension<AppColors>(), isNotNull);
    });

    test('fontSizes прокидывается в обе темы', () {
      const sizes = TreeFontSizes(year: 30, entryTitle: 28);
      expect(buildLightTheme(fontSizes: sizes).extension<AppTypography>(), 
          AppTypography(sizes));
      expect(buildDarkTheme(fontSizes: sizes).extension<AppTypography>(),
          AppTypography(sizes));
    });
  });

  group('copyWith', () {
    const typo = AppTypography.standard;

    test('без аргументов сохраняет sizes', () {
      expect(typo.copyWith(), typo);
    });

    test('с новыми sizes заменяет их', () {
      const sizes = TreeFontSizes(day: 30);
      expect(typo.copyWith(sizes: sizes).sizes, sizes);
    });
  });

  group('lerp', () {
    const a = AppTypography(TreeFontSizes(year: 16, month: 16, day: 16));
    const b = AppTypography(TreeFontSizes(year: 18, month: 18, day: 18));

    test('lerp(null, 0.5) → this', () {
      expect(a.lerp(null, 0.5), a);
    });

    test('lerp(other, 0.0) → исходный', () {
      expect(a.lerp(b, 0.0), a);
    });

    test('lerp(other, 1.0) → other', () {
      expect(a.lerp(b, 1.0), b);
    });

    test('середина 16/18 → 17 (round)', () {
      expect(a.lerp(b, 0.5).sizes.year, 17);
      expect(a.lerp(b, 0.5).sizes.month, 17);
      expect(a.lerp(b, 0.5).sizes.day, 17);
    });

    test('дробная середина округляется, а не усекается', () {
      const c = AppTypography(TreeFontSizes(year: 16));
      const d = AppTypography(TreeFontSizes(year: 19));
      // 16 + 3 * 0.75 = 18.25 → 18; 16 + 3 * 0.9 = 18.7 → 19
      expect(c.lerp(d, 0.75).sizes.year, 18);
      expect(c.lerp(d, 0.9).sizes.year, 19);
    });

    test('lerp сохраняет все пять полей', () {
      const c = AppTypography(TreeFontSizes(
        year: 16,
        month: 14,
        day: 12,
        entryTitle: 16,
        entryDetails: 14,
      ));
      const d = AppTypography(TreeFontSizes(
        year: 20,
        month: 18,
        day: 16,
        entryTitle: 20,
        entryDetails: 18,
      ));
      final mid = c.lerp(d, 0.5).sizes;
      expect(mid.year, 18);
      expect(mid.month, 16);
      expect(mid.day, 14);
      expect(mid.entryTitle, 18);
      expect(mid.entryDetails, 16);
    });
  });

  group('== / hashCode', () {
    test('равенство по sizes', () {
      const a = AppTypography(TreeFontSizes(year: 20));
      const b = AppTypography(TreeFontSizes(year: 20));
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('разные sizes → не равны', () {
      expect(
        const AppTypography(TreeFontSizes(year: 20)),
        isNot(const AppTypography(TreeFontSizes(year: 21))),
      );
    });
  });

  group('JournalTextStyles', () {
    const custom = TreeFontSizes(
      year: 24,
      month: 22,
      day: 20,
      entryTitle: 26,
      entryDetails: 18,
    );

    /// Строит [JournalTextStyles] на локализованной теме `MaterialApp`
    /// (`Theme.of`, а не `ThemeData().textTheme` — у последней нет геометрии
    /// и цвета M3).
    Future<({JournalTextStyles styles, TextTheme textTheme})> pumpStyles(
      WidgetTester tester, {
      TreeFontSizes sizes = custom,
    }) async {
      late JournalTextStyles styles;
      late TextTheme textTheme;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(fontSizes: sizes),
          home: Builder(
            builder: (context) {
              textTheme = Theme.of(context).textTheme;
              styles = JournalTextStyles(
                typo: AppTypography(sizes),
                textTheme: textTheme,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      return (styles: styles, textTheme: textTheme);
    }

    testWidgets('кастомные размеры: роли, веса и метрики из темы', (
      tester,
    ) async {
      final captured = await pumpStyles(tester);
      final s = captured.styles;
      final t = captured.textTheme;
      final bodyLarge = t.bodyLarge!;
      final bodyMedium = t.bodyMedium!;

      // Заголовки уровней — bodyLarge + размер + вес.
      expect(s.yearTitle.fontSize, 24);
      expect(s.yearTitle.fontWeight, FontWeight.bold);
      expect(s.yearTitle.height, bodyLarge.height);
      expect(s.yearTitle.letterSpacing, bodyLarge.letterSpacing);
      expect(s.yearTitle.fontFamily, bodyLarge.fontFamily);
      expect(s.yearTitle.color, bodyLarge.color);

      expect(s.monthTitle.fontSize, 22);
      expect(s.monthTitle.fontWeight, FontWeight.w600);
      expect(s.monthTitle.height, bodyLarge.height);
      expect(s.monthTitle.color, bodyLarge.color);

      expect(s.dayTitle.fontSize, 20);
      expect(s.dayTitle.fontWeight, FontWeight.w500);
      expect(s.dayTitle.letterSpacing, bodyLarge.letterSpacing);

      expect(s.groupTitle.fontSize, 26);
      expect(s.groupTitle.fontWeight, FontWeight.w600);
      expect(s.groupTitle.height, bodyLarge.height);
      expect(s.groupTitle.color, bodyLarge.color);

      expect(s.cardTitle.fontSize, 26);
      expect(s.cardTitle.fontWeight, FontWeight.normal);
      expect(s.cardTitle.height, bodyLarge.height);
      expect(s.cardTitle.color, bodyLarge.color);

      expect(s.cardTitleName.fontSize, 26);
      expect(s.cardTitleName.fontWeight, FontWeight.bold);
      expect(s.cardTitleName.color, bodyLarge.color);

      // Теловые строки — bodyMedium + размер; вес из bodyMedium (w400).
      expect(s.daySubtitle.fontSize, 19);
      expect(s.daySubtitle.fontWeight, bodyMedium.fontWeight);
      expect(s.daySubtitle.height, bodyMedium.height);
      expect(s.daySubtitle.letterSpacing, bodyMedium.letterSpacing);
      expect(s.daySubtitle.fontFamily, bodyMedium.fontFamily);
      expect(s.daySubtitle.color, bodyMedium.color);

      expect(s.entryDetails.fontSize, 18);
      expect(s.entryDetails.height, bodyMedium.height);
      expect(s.entryDetails.color, bodyMedium.color);

      expect(s.entryMeta.fontSize, 16);
      expect(s.entryMeta.height, bodyMedium.height);
      expect(s.entryMeta.color, bodyMedium.color);

      expect(s.entryEmphasis.fontSize, 20);
      expect(s.entryEmphasis.height, bodyMedium.height);
      expect(s.entryEmphasis.color, bodyMedium.color);

      // Локализованная M3-тема несёт геометрию и цвет: базы не пустые.
      expect(bodyLarge.height, isNotNull);
      expect(bodyMedium.height, isNotNull);
      expect(bodyLarge.color, isNotNull);
      expect(bodyMedium.color, isNotNull);
    });

    testWidgets('производные на границах 10/32', (tester) async {
      final captured = await pumpStyles(tester);
      final textTheme = captured.textTheme;

      JournalTextStyles of(TreeFontSizes sizes) =>
          JournalTextStyles(typo: AppTypography(sizes), textTheme: textTheme);

      final dayMax = of(const TreeFontSizes(day: 32));
      expect(dayMax.daySubtitle.fontSize, 31);

      final detailsMax = of(const TreeFontSizes(entryDetails: 32));
      expect(detailsMax.entryMeta.fontSize, 30);
      expect(detailsMax.entryEmphasis.fontSize, 34);

      final titleMin = of(const TreeFontSizes(entryTitle: 10));
      expect(titleMin.groupTitle.fontSize, 10);
      expect(titleMin.cardTitle.fontSize, 10);
      expect(titleMin.cardTitleName.fontSize, 10);
    });

    test('fallback на пустой TextTheme: размеры/веса есть, метрик нет', () {
      const styles = JournalTextStyles(
        typo: AppTypography.standard,
        textTheme: TextTheme(),
      );
      expect(styles.yearTitle.fontSize, 16);
      expect(styles.yearTitle.fontWeight, FontWeight.bold);
      expect(styles.yearTitle.height, isNull);
      expect(styles.monthTitle.fontSize, 14);
      expect(styles.monthTitle.fontWeight, FontWeight.w600);
      expect(styles.monthTitle.height, isNull);
      expect(styles.dayTitle.fontSize, 12);
      expect(styles.dayTitle.fontWeight, FontWeight.w500);
      expect(styles.groupTitle.fontSize, 16);
      expect(styles.groupTitle.fontWeight, FontWeight.w600);
      expect(styles.cardTitle.fontSize, 16);
      expect(styles.cardTitle.fontWeight, FontWeight.normal);
      expect(styles.cardTitleName.fontSize, 16);
      expect(styles.cardTitleName.fontWeight, FontWeight.bold);
      expect(styles.daySubtitle.fontSize, 11);
      expect(styles.daySubtitle.height, isNull);
      expect(styles.entryDetails.fontSize, 14);
      expect(styles.entryMeta.fontSize, 12);
      expect(styles.entryEmphasis.fontSize, 16);
    });
  });
}
