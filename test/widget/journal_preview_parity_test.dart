import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/tree_font_sizes.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/theme/app_themes.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/widgets/settings_screen.dart';
import 'package:drblackfit/widgets/workout_table.dart';

/// Паритет типографики мини-журнала настроек (`TreeFontPreview` внутри
/// `SettingsScreen`) и реального журнала (`WorkoutTable`).
///
/// Сравниваются **построенные** `RichText`: эффективные
/// `fontSize/fontWeight/fontStyle/height/letterSpacing/wordSpacing/fontFamily/
/// fontFamilyFallback`, `TextScaler`, отмасштабированный размер и высота
/// строки. Превью и журнал монтируются последовательно: сначала собираются
/// стили превью, затем дерево заменяется журналом — старые `RichText` не
/// переиспользуются.
///
/// Правила `08-testing.md`: store/tempDir — в `setUp`, реальный I/O
/// (`initializeDateFormatting`) — в `setUpAll`; `persistChanges = false`.
void main() {
  late Directory tempDir;
  late AppDataStore store;

  /// Роли, которые обязаны совпасть между превью и журналом.
  const roles = <String>[
    'year',
    'month',
    'day',
    'daySubtitle',
    'groupTitle',
    'meta',
    'name',
    'category',
    'details',
    'boldWeight',
    'record',
  ];

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  String today() => DateFormat('yyyy-MM-dd').format(DateTime.now());

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    DataManager.persistChanges = false;
    tempDir = await Directory.systemTemp.createTemp(
      'drblackfit_font_parity_',
    );
    DataManager.directoryProvider = () async => tempDir;
    store = await AppDataStore.createForTesting();

    // Два дефолтных «Жим штанги лёжа» (категория «Грудь») на сегодня:
    // группа из 2 записей, у второй (20 кг) — 🏆 рекорд тонажа.
    await store.patchSettings(const SettingsPatch());
    await store.markDoubleTapSeen();
    await store.markLongPressSeen();
    final bench = store.exercises.firstWhere(
      (e) => e.name == 'Жим штанги лёжа',
    );
    final date = today();
    await store.addWorkout(
      WorkoutEntry(
        id: 0,
        date: date,
        exerciseId: bench.id,
        sets: 1,
        reps: 10,
        weight: 10.0,
        isExec: true,
      ),
    );
    await store.addWorkout(
      WorkoutEntry(
        id: 0,
        date: date,
        exerciseId: bench.id,
        sets: 1,
        reps: 10,
        weight: 20.0,
        isExec: true,
      ),
    );
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// Не-дефолтные размеры — в store **до** первого `pumpWidget` (без I/O).
  Future<void> seedSizes(TreeFontSizes sizes) async {
    await store.patchSettings(SettingsPatch(treeFontSizes: sizes));
  }

  // ==================== Хелперы эффективного стиля ====================

  /// `RichText`, построенный `Text`/`Text.rich` по finder'у `Text`.
  RichText richTextOf(WidgetTester tester, Finder textFinder) =>
      tester.widget<RichText>(
        find.descendant(of: textFinder, matching: find.byType(RichText)),
      );

  /// `RichText` с ключом непосредственно на нём (для сырых `RichText`).
  RichText richTextByKey(WidgetTester tester, Key key) =>
      tester.widget<RichText>(find.byKey(key));

  /// Эффективный стиль спана, чей текст содержит [needle]: сливает стили
  /// всех предков `TextSpan`.
  TextStyle effectiveStyleFor(RichText rt, String needle) {
    TextStyle? result;
    void walk(InlineSpan span, TextStyle inherited) {
      if (result != null || span is! TextSpan) return;
      final merged = inherited.merge(span.style);
      if ((span.text ?? '').contains(needle)) {
        result = merged;
        return;
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        walk(child, merged);
      }
    }

    walk(rt.text, const TextStyle());
    if (result == null) {
      throw StateError(
        'TextSpan с needle "$needle" не найден в "${rt.text.toPlainText()}"',
      );
    }
    return result!;
  }

  /// Эффективный стиль первого спана, удовлетворяющего [test].
  TextStyle effectiveStyleWhere(
    RichText rt,
    bool Function(TextSpan span, TextStyle merged) test,
    String description,
  ) {
    TextStyle? result;
    void walk(InlineSpan span, TextStyle inherited) {
      if (result != null || span is! TextSpan) return;
      final merged = inherited.merge(span.style);
      if (test(span, merged)) {
        result = merged;
        return;
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        walk(child, merged);
      }
    }

    walk(rt.text, const TextStyle());
    if (result == null) {
      throw StateError(
        'Не найден span: $description в "${rt.text.toPlainText()}"',
      );
    }
    return result!;
  }

  // ==================== Harness ====================

  /// `MediaQueryData.copyWith` не выставляет letterSpacingOverride,
  /// поэтому собираем копию конструктором, сохраняя остальные поля.
  MediaQueryData withSystemOverrides(
    MediaQueryData media, {
    bool boldText = false,
    double? letterSpacingOverride,
  }) {
    if (!boldText && letterSpacingOverride == null) return media;
    return MediaQueryData(
      size: media.size,
      devicePixelRatio: media.devicePixelRatio,
      textScaler: media.textScaler,
      platformBrightness: media.platformBrightness,
      padding: media.padding,
      viewPadding: media.viewPadding,
      viewInsets: media.viewInsets,
      systemGestureInsets: media.systemGestureInsets,
      alwaysUse24HourFormat: media.alwaysUse24HourFormat,
      highContrast: media.highContrast,
      onOffSwitchLabels: media.onOffSwitchLabels,
      disableAnimations: media.disableAnimations,
      reduceMotion: media.reduceMotion,
      invertColors: media.invertColors,
      accessibleNavigation: media.accessibleNavigation,
      boldText: boldText || media.boldText,
      supportsAnnounce: media.supportsAnnounce,
      navigationMode: media.navigationMode,
      gestureSettings: media.gestureSettings,
      displayFeatures: media.displayFeatures,
      supportsShowingSystemContextMenu: media.supportsShowingSystemContextMenu,
      lineHeightScaleFactorOverride: media.lineHeightScaleFactorOverride,
      letterSpacingOverride:
          letterSpacingOverride ?? media.letterSpacingOverride,
      wordSpacingOverride: media.wordSpacingOverride,
      paragraphSpacingOverride: media.paragraphSpacingOverride,
      displayCornerRadii: media.displayCornerRadii,
    );
  }

  Future<void> pumpWithMedia(
    WidgetTester tester, {
    required TreeFontSizes sizes,
    required bool dark,
    required Widget home,
    TextScaler? textScaler,
    bool boldText = false,
    double? letterSpacingOverride,
  }) async {
    final controller = RestTimerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppDataStore>.value(value: store),
          ChangeNotifierProvider<RestTimerController>.value(value: controller),
        ],
        child: MaterialApp(
          theme: dark
              ? buildDarkTheme(fontSizes: sizes)
              : buildLightTheme(fontSizes: sizes),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [kAppLocale],
          home: Builder(
            builder: (context) {
              var data = MediaQuery.of(context);
              if (textScaler != null) {
                data = data.copyWith(textScaler: textScaler);
              }
              data = withSystemOverrides(
                data,
                boldText: boldText,
                letterSpacingOverride: letterSpacingOverride,
              );
              return MediaQuery(data: data, child: home);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpPreview(
    WidgetTester tester, {
    required TreeFontSizes sizes,
    bool dark = false,
    TextScaler? textScaler,
    bool boldText = false,
    double? letterSpacingOverride,
  }) async {
    await pumpWithMedia(
      tester,
      sizes: sizes,
      dark: dark,
      home: const SettingsScreen(),
      textScaler: textScaler,
      boldText: boldText,
      letterSpacingOverride: letterSpacingOverride,
    );
    // Секция превью ниже первого экрана; экран настроек скроллится.
    await tester.ensureVisible(
      find.byKey(const Key('fontPreviewEntryTitle')),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpJournal(
    WidgetTester tester, {
    required TreeFontSizes sizes,
    bool dark = false,
    TextScaler? textScaler,
    bool boldText = false,
    double? letterSpacingOverride,
  }) async {
    await pumpWithMedia(
      tester,
      sizes: sizes,
      dark: dark,
      home: const Scaffold(body: WorkoutTable()),
      textScaler: textScaler,
      boldText: boldText,
      letterSpacingOverride: letterSpacingOverride,
    );
  }

  /// Раскрывает группу двух записей. Журнал сам раскрывает сегодняшние
  /// год/месяц/день; вручную раскрывается только группа.
  Future<void> expandGroup(WidgetTester tester) async {
    final bench = store.exercises.firstWhere(
      (e) => e.name == 'Жим штанги лёжа',
    );
    final header = find.byKey(
      ValueKey('workoutGroup|${today()}|${bench.id}'),
    );
    // Ленивый список: группа может быть ниже вьюпорта (32 px/scaler 2.0).
    await tester.scrollUntilVisible(
      header,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(header);
    await tester.pumpAndSettle();

    // Карточка рекорда (с 🏆) — общая для данных/жирного веса/акцента.
    final recordCard = find.byWidgetPredicate(
      (w) =>
          w is RichText &&
          w.text.toPlainText().contains('1ПМ') &&
          w.text.toPlainText().contains('🏆'),
    );
    await tester.scrollUntilVisible(
      recordCard.first,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  // ==================== Сбор стилей ====================

  Map<String, _Rendered> capturePreview(WidgetTester tester) {
    _Rendered textKey(String key, String needle) {
      final rt = richTextOf(tester, find.byKey(Key(key)));
      return _Rendered(effectiveStyleFor(rt, needle), rt.textScaler);
    }

    final detailsRt = richTextByKey(
      tester,
      const Key('fontPreviewEntryDetails'),
    );
    return {
      'year': textKey('fontPreviewYear', '2026'),
      'month': textKey('fontPreviewMonth', 'ЯНВАРЬ'),
      'day': textKey('fontPreviewDay', '15 января 2026'),
      'daySubtitle': textKey('fontPreviewDaySubtitle', '✅ Выполнено'),
      'groupTitle': textKey('fontPreviewGroupTitle', 'Жим штанги лёжа'),
      'meta': textKey('fontPreviewEntryMeta', '✅ Выполнено'),
      'name': textKey('fontPreviewEntryTitle', 'Жим штанги лёжа'),
      'category': textKey('fontPreviewEntryTitle', 'Грудь'),
      'details': _Rendered(
        effectiveStyleFor(detailsRt, '1ПМ'),
        detailsRt.textScaler,
      ),
      'boldWeight': _Rendered(
        effectiveStyleWhere(
          detailsRt,
          (span, merged) =>
              merged.fontWeight == FontWeight.bold &&
              (span.text ?? '').contains('кг'),
          'жирный «80 кг»',
        ),
        detailsRt.textScaler,
      ),
      'record': _Rendered(
        effectiveStyleFor(detailsRt, '🏆'),
        detailsRt.textScaler,
      ),
    };
  }

  Map<String, _Rendered> captureJournal(WidgetTester tester) {
    final now = DateTime.now();
    final date = today();
    final bench = store.exercises.firstWhere(
      (e) => e.name == 'Жим штанги лёжа',
    );
    final monthUpper = DateFormat('MMMM', 'ru').format(now).toUpperCase();
    final dayText = DateFormat('dd MMMM yyyy, EEEE', 'ru').format(now);

    _Rendered textOf(Finder finder, String needle) {
      final rt = richTextOf(tester, finder);
      return _Rendered(effectiveStyleFor(rt, needle), rt.textScaler);
    }

    final cardTitle = find.textContaining('Жим штанги лёжа — ').first;
    final detailsRt = tester.widget<RichText>(
      find
          .byWidgetPredicate(
            (w) =>
                w is RichText &&
                w.text.toPlainText().contains('1ПМ') &&
                w.text.toPlainText().contains('🏆'),
          )
          .first,
    );

    return {
      'year': textOf(find.text(now.year.toString()), now.year.toString()),
      'month': textOf(find.textContaining(monthUpper), monthUpper),
      'day': textOf(find.text(dayText), dayText),
      'daySubtitle': textOf(
        find.byKey(ValueKey('workoutDaySummary|$date')),
        '✅ Выполнено',
      ),
      'groupTitle': textOf(
        find.text('Жим штанги лёжа · 2 записи'),
        'Жим штанги лёжа',
      ),
      'meta': textOf(
        find.byKey(ValueKey('workoutGroupSummary|$date|${bench.id}')),
        '✅ Выполнено',
      ),
      'name': textOf(cardTitle, 'Жим штанги лёжа'),
      'category': textOf(cardTitle, 'Грудь'),
      'details': _Rendered(
        effectiveStyleFor(detailsRt, '1ПМ'),
        detailsRt.textScaler,
      ),
      'boldWeight': _Rendered(
        effectiveStyleWhere(
          detailsRt,
          (span, merged) =>
              merged.fontWeight == FontWeight.bold &&
              (span.text ?? '').contains('кг'),
          'жирный вес',
        ),
        detailsRt.textScaler,
      ),
      'record': _Rendered(
        effectiveStyleFor(detailsRt, '🏆'),
        detailsRt.textScaler,
      ),
    };
  }

  // ==================== Сравнение ====================

  void expectSameTypography(
    _Rendered preview,
    _Rendered journal,
    String role,
  ) {
    final a = preview.style;
    final b = journal.style;
    expect(a.fontSize, isNotNull, reason: '$role.fontSize не null');
    expect(b.fontSize, isNotNull, reason: '$role.fontSize не null');

    expect(a.fontSize, b.fontSize, reason: '$role.fontSize');
    expect(a.fontWeight, b.fontWeight, reason: '$role.fontWeight');
    expect(a.fontStyle, b.fontStyle, reason: '$role.fontStyle');
    expect(a.height, b.height, reason: '$role.height');
    expect(a.letterSpacing, b.letterSpacing, reason: '$role.letterSpacing');
    expect(a.wordSpacing, b.wordSpacing, reason: '$role.wordSpacing');
    expect(a.fontFamily, b.fontFamily, reason: '$role.fontFamily');
    expect(
      a.fontFamilyFallback,
      b.fontFamilyFallback,
      reason: '$role.fontFamilyFallback',
    );

    // Масштабирование и фактически отрисованные размеры/высота строки.
    expect(preview.scaler, journal.scaler, reason: '$role.textScaler');
    final aRendered = preview.scaler.scale(a.fontSize!);
    final bRendered = journal.scaler.scale(b.fontSize!);
    expect(aRendered, bRendered, reason: '$role.renderedSize');
    final aHeight = aRendered * (a.height ?? 1.0);
    final bHeight = bRendered * (b.height ?? 1.0);
    expect(aHeight, bHeight, reason: '$role.renderedHeight');
  }

  Future<
    ({Map<String, _Rendered> preview, Map<String, _Rendered> journal})
  >
  runParity(
    WidgetTester tester, {
    required TreeFontSizes sizes,
    bool dark = false,
    TextScaler? textScaler,
    bool boldText = false,
    double? letterSpacingOverride,
  }) async {
    await seedSizes(sizes);

    // 1. Превью: собираем стили до перемонтирования.
    await pumpPreview(
      tester,
      sizes: sizes,
      dark: dark,
      textScaler: textScaler,
      boldText: boldText,
      letterSpacingOverride: letterSpacingOverride,
    );
    final preview = capturePreview(tester);
    expect(tester.takeException(), isNull, reason: 'превью: overflow/ошибка');

    // 2. Журнал: отдельное дерево; превью уже размонтировано.
    await pumpJournal(
      tester,
      sizes: sizes,
      dark: dark,
      textScaler: textScaler,
      boldText: boldText,
      letterSpacingOverride: letterSpacingOverride,
    );
    await expandGroup(tester);
    final journal = captureJournal(tester);
    expect(tester.takeException(), isNull, reason: 'журнал: overflow/ошибка');

    expect(journal.keys.toSet(), preview.keys.toSet(), reason: 'набор ролей');
    for (final role in roles) {
      expectSameTypography(preview[role]!, journal[role]!, role);
    }
    return (preview: preview, journal: journal);
  }

  // ==================== Обязательные кейсы ====================

  testWidgets(
    'кастомные размеры 24/22/20/26/18 — все роли совпадают (светлая тема)',
    (tester) async {
      const sizes = TreeFontSizes(
        year: 24,
        month: 22,
        day: 20,
        entryTitle: 26,
        entryDetails: 18,
      );
      final result = await runParity(tester, sizes: sizes);

      for (final side in [result.preview, result.journal]) {
        expect(side['year']!.style.fontSize, 24);
        expect(side['month']!.style.fontSize, 22);
        expect(side['day']!.style.fontSize, 20);
        expect(side['daySubtitle']!.style.fontSize, 19);
        expect(side['groupTitle']!.style.fontSize, 26);
        expect(side['groupTitle']!.style.fontWeight, FontWeight.w600);
        expect(side['meta']!.style.fontSize, 16);
        expect(side['name']!.style.fontSize, 26);
        expect(side['name']!.style.fontWeight, FontWeight.bold);
        expect(side['category']!.style.fontSize, 26);
        expect(side['category']!.style.fontWeight, FontWeight.normal);
        expect(side['details']!.style.fontSize, 18);
        expect(side['boldWeight']!.style.fontWeight, FontWeight.bold);
        expect(side['record']!.style.fontSize, 20);
      }
      // Без override MediaQuery отдаёт SystemTextScaler(no scaling), а не
      // TextScaler.linear(1.0): проверяем поведение, а не тип реализации.
      expect(result.preview['year']!.scaler.scale(24), 24);
    },
  );

  testWidgets(
    'эталонный кейз: entryTitle=26, entryDetails=14 — категория 26 в превью и журнале',
    (tester) async {
      const sizes = TreeFontSizes(
        year: 16,
        month: 14,
        day: 12,
        entryTitle: 26,
        entryDetails: 14,
      );
      final result = await runParity(tester, sizes: sizes);

      // На старом коде превью показывало категорию 12 (entryMeta) и имя w400;
      // тест обязан падать на таком расхождении, поэтому проверяем обе
      // стороны и общий паритет (runParity).
      for (final side in [result.preview, result.journal]) {
        expect(side['name']!.style.fontSize, 26);
        expect(side['name']!.style.fontWeight, FontWeight.bold);
        expect(
          side['category']!.style.fontSize,
          26,
          reason: 'категория = entryTitle (26), а не entryMeta (12)',
        );
        expect(side['category']!.style.fontWeight, FontWeight.normal);
        expect(side['groupTitle']!.style.fontSize, 26);
        expect(side['groupTitle']!.style.fontWeight, FontWeight.w600);
        expect(side['details']!.style.fontSize, 14);
        expect(side['record']!.style.fontSize, 16);
        expect(side['meta']!.style.fontSize, 12);
        expect(side['daySubtitle']!.style.fontSize, 11);
      }
    },
  );

  testWidgets('тёмная тема — те же типографические свойства', (tester) async {
    const sizes = TreeFontSizes(
      year: 24,
      month: 22,
      day: 20,
      entryTitle: 26,
      entryDetails: 18,
    );
    final result = await runParity(tester, sizes: sizes, dark: true);

    final onSurface = buildDarkTheme(fontSizes: sizes).colorScheme.onSurface;
    expect(onSurface, isNot(Colors.black));

    for (final side in [result.preview, result.journal]) {
      for (final role in ['year', 'name', 'details']) {
        final color = side[role]!.style.color;
        expect(color, isNotNull, reason: '$role.color не null');
        expect(color, isNot(Colors.black), reason: '$role не чёрный');
        expect(color, onSurface, reason: '$role.color == onSurface');
      }
    }
    // Цвета соответствующих строк совпадают между экранами.
    expect(result.preview['year']!.style.color, result.journal['year']!.style.color);
    expect(result.preview['name']!.style.color, result.journal['name']!.style.color);
    expect(
      result.preview['details']!.style.color,
      result.journal['details']!.style.color,
    );
  });

  testWidgets(
    'textScaler 2.0 — scale и RichText.textScaler совпадают',
    (tester) async {
      const sizes = TreeFontSizes(
        year: 24,
        month: 22,
        day: 20,
        entryTitle: 26,
        entryDetails: 18,
      );
      const scaler = TextScaler.linear(2.0);
      final result = await runParity(
        tester,
        sizes: sizes,
        textScaler: scaler,
      );

      for (final side in [result.preview, result.journal]) {
        for (final role in roles) {
          expect(
            side[role]!.scaler,
            scaler,
            reason: '$role.textScaler',
          );
        }
        for (final role in ['details', 'boldWeight', 'record']) {
          final style = side[role]!.style;
          expect(
            side[role]!.scaler.scale(style.fontSize!),
            style.fontSize! * 2,
            reason: '$role.renderedSize',
          );
        }
      }
      // Сырой RichText карточки получает MediaQuery.textScalerOf(context).
      expect(result.journal['details']!.scaler, scaler);
    },
  );

  testWidgets(
    'границы 10/32 — производные и клампы совпадают',
    (tester) async {
      const sizes = TreeFontSizes(
        year: 32,
        month: 32,
        day: 32,
        entryTitle: 10,
        entryDetails: 32,
      );
      final result = await runParity(tester, sizes: sizes);

      for (final side in [result.preview, result.journal]) {
        expect(side['year']!.style.fontSize, 32);
        expect(side['month']!.style.fontSize, 32);
        expect(side['day']!.style.fontSize, 32);
        expect(side['daySubtitle']!.style.fontSize, 31);
        expect(side['groupTitle']!.style.fontSize, 10);
        expect(side['name']!.style.fontSize, 10);
        expect(side['category']!.style.fontSize, 10);
        expect(side['details']!.style.fontSize, 32);
        expect(side['meta']!.style.fontSize, 30);
        expect(side['record']!.style.fontSize, 34);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'дефолты 16/14/12/16/14 — все роли совпадают',
    (tester) async {
      const sizes = TreeFontSizes(
        year: 16,
        month: 14,
        day: 12,
        entryTitle: 16,
        entryDetails: 14,
      );
      final result = await runParity(tester, sizes: sizes);

      for (final side in [result.preview, result.journal]) {
        expect(side['year']!.style.fontSize, 16);
        expect(side['month']!.style.fontSize, 14);
        expect(side['day']!.style.fontSize, 12);
        expect(side['daySubtitle']!.style.fontSize, 11);
        expect(side['groupTitle']!.style.fontSize, 16);
        expect(side['meta']!.style.fontSize, 12);
        expect(side['name']!.style.fontSize, 16);
        expect(side['name']!.style.fontWeight, FontWeight.bold);
        // Категория в превью теперь 16 (entryTitle), а не 12 (entryMeta).
        expect(side['category']!.style.fontSize, 16);
        expect(side['category']!.style.fontWeight, FontWeight.normal);
        expect(side['details']!.style.fontSize, 14);
        expect(side['record']!.style.fontSize, 16);
      }
    },
  );

  testWidgets(
    'системные Text-переопределения (boldText, letterSpacing) не расходятся',
    (tester) async {
      const sizes = TreeFontSizes(
        year: 24,
        month: 22,
        day: 20,
        entryTitle: 26,
        entryDetails: 18,
      );
      final result = await runParity(
        tester,
        sizes: sizes,
        boldText: true,
        letterSpacingOverride: 2.5,
      );

      for (final side in [result.preview, result.journal]) {
        // Text/Text.rich-строки получили bold и letterSpacing override в
        // обоих местах.
        for (final role in ['year', 'day', 'groupTitle', 'meta', 'daySubtitle']) {
          expect(
            side[role]!.style.fontWeight,
            FontWeight.bold,
            reason: '$role под boldText',
          );
        }
        for (final role in ['year', 'groupTitle', 'meta', 'daySubtitle']) {
          expect(
            side[role]!.style.letterSpacing,
            2.5,
            reason: '$role под letterSpacingOverride',
          );
        }
        // Категория остаётся w400: внутренний span перекрывает boldText так
        // же, как в журнале. Имя — bold.
        expect(side['category']!.style.fontWeight, FontWeight.normal);
        expect(side['name']!.style.fontWeight, FontWeight.bold);

        // Данные — сырой RichText: Text-эвристики к ним не применяются;
        // жирным остаётся только вес «80 кг».
        expect(side['details']!.style.fontWeight, FontWeight.w400);
        expect(side['details']!.style.letterSpacing, isNot(2.5));
        expect(side['boldWeight']!.style.fontWeight, FontWeight.bold);
      }
    },
  );
}

/// Отрисованный стиль: эффективный [TextStyle] спана и `TextScaler`
/// построенного `RichText`.
class _Rendered {
  const _Rendered(this.style, this.scaler);

  final TextStyle style;
  final TextScaler scaler;
}
