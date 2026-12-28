import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/tree_font_sizes.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/theme/app_themes.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/widgets/exercise_table.dart';
import 'package:drblackfit/widgets/measurement_table.dart';
import 'package:drblackfit/widgets/training_day_table.dart';
import 'package:drblackfit/widgets/workout_table.dart';

/// Применение пользовательских размеров шрифта к четырём деревьям:
/// журнал, измерения, справочник упражнений, тренировочные дни.
///
/// Пять групп плана § 6.2:
///  1. кастомные размеры (24/22/20/26/18) — все роли деревьев;
///  2. дефолты и две осознанные дельты § 2.4 (обязательная фиксация);
///  3. fallback: тема без `AppTypography` — дефолтные размеры, без падений;
///  4. smoke 32 px + длинное название — нет overflow;
///  5. smoke `textScaler 2.0` — карточный `RichText` масштабируется.
///
/// Seed — **сегодня**: журнал и измерения авто-раскрывают только текущий
/// день (`_expandToDate(DateTime.now())`), seed на январь оказался бы
/// свёрнутым и не нашёлся бы finder'ами.
void main() {
  late Directory tempDir;
  late AppDataStore store;

  /// Сохранённые размеры для группы 1.
  const custom = TreeFontSizes(
    year: 24,
    month: 22,
    day: 20,
    entryTitle: 26,
    entryDetails: 18,
  );

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  // ==================== Seed ====================

  String today() => DateFormat('yyyy-MM-dd').format(DateTime.now());

  /// Своя категория + дефолтное упражнение в ней; две записи сегодня
  /// (тоннаж 100 и 200 — у второй `isRecord`, то есть 🏆); измерение
  /// сегодня; тренировочный день с двумя упражнениями.
  ///
  /// Упражнение переезжает из «Груди» в «Тест-категорию», чтобы в
  /// справочнике мета `'Тест-категория'` встречалась ровно один раз
  /// (заголовок категории — `'Тест-категория (N)'`, точное совпадение его
  /// не ловит; «Грудь» с тремя упражнениями дала бы три меты).
  Future<void> seedStore() async {
    final categoryId = await store.addCategory(
      CategoryEntry(id: 0, name: 'Тест-категория'),
    );
    final bench =
        store.exercises.firstWhere((e) => e.name == 'Жим штанги лёжа');
    await store.updateExercise(
      bench.id,
      bench.copyWith(categoryId: categoryId),
    );

    // Советы в журнале не нужны: баннер сдвигает содержимое.
    await store.patchSettings(SettingsPatch());
    await store.markDoubleTapSeen();
    await store.markLongPressSeen();

    final date = today();
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: date,
      exerciseId: bench.id,
      sets: 1,
      reps: 10,
      weight: 10.0, // тоннаж 100
      isExec: true,
    ));
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: date,
      exerciseId: bench.id,
      sets: 1,
      reps: 10,
      weight: 20.0, // тоннаж 200 → максимум по упражнению → 🏆
      isExec: true,
    ));

    final weightCategory = store.measurementCategories
        .firstWhere((c) => c.name == 'Вес, общий');
    await store.addMeasurement(MeasurementEntry(
      id: 0,
      categoryId: weightCategory.id,
      value: 77.7,
      date: today(),
    ));

    final squat = store.exercises
        .firstWhere(
          (e) => e.name == 'Жим ногами (горизонтальная платформа, блок)',
        );
    await store.addTrainingDay(TrainingDayEntry(
      id: 0,
      name: 'Тест-день',
      exercises: [
        PlannedExercise(
          id: 0,
          exerciseId: bench.id,
          sets: 3,
          reps: 10,
          weight: 50.0,
          position: 1,
        ),
        PlannedExercise(
          id: 0,
          exerciseId: squat.id,
          sets: 4,
          reps: 8,
          weight: 60.0,
          position: 2,
        ),
      ],
    ));
  }

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    DataManager.persistChanges = false;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_tree_fonts_');
    DataManager.directoryProvider = () async => tempDir;
    store = await AppDataStore.createForTesting();
    await seedStore();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  // ==================== Harness ====================

  /// Монтирует дерево.
  ///
  /// `Scaffold` обязателен: `ListTile` требует `Material`-предка.
  /// `RestTimerController` нужен `WorkoutTable`. Тема — как в `main.dart`:
  /// `buildLightTheme(fontSizes:)`; `bareTheme: true` даёт `ThemeData()`
  /// без `AppTypography` (проверка fallback).
  Future<void> pumpTree(
    WidgetTester tester,
    Widget tree, {
    TreeFontSizes? sizes,
    bool bareTheme = false,
    TextScaler? textScaler,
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
          theme: bareTheme
              ? ThemeData()
              : (sizes == null
                  ? buildLightTheme()
                  : buildLightTheme(fontSizes: sizes)),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [kAppLocale],
          home: Builder(
            builder: (context) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: textScaler == null
                    ? media
                    : media.copyWith(textScaler: textScaler),
                child: Scaffold(body: tree),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // ==================== Finder-хелперы ====================

  double fontSizeOf(WidgetTester tester, Finder finder) {
    final text = tester.widget<Text>(finder);
    return text.style?.fontSize ??
        (text.textSpan! as TextSpan).style!.fontSize!;
  }

  /// `fontSize` первого спана `Text.rich` (подпись дня в журнале).
  ///
  /// Корневой `style` `Text.rich` несёт `daySubtitle`, а спан — только цвет,
  /// поэтому размер берётся слиянием стиля корня и стиля первого спана.
  double firstSpanFontSize(WidgetTester tester, Finder finder) {
    final text = tester.widget<Text>(finder);
    final span = text.textSpan! as TextSpan;
    final merged = (text.style ?? const TextStyle()).merge(
      span.children!.first.style,
    );
    return merged.fontSize!;
  }

  /// Карточные данные — сырой `RichText` (его не матчит `find.text`).
  Finder cardRichText(String contains) => find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText().contains(contains),
      );

  /// `RichText`, построенный `Text`/`Text.rich` по finder'у `Text`.
  RichText richTextOf(WidgetTester tester, Finder textFinder) =>
      tester.widget<RichText>(
        find.descendant(of: textFinder, matching: find.byType(RichText)),
      );

  /// Эффективный стиль спана, чей текст содержит [needle]: сливает стили
  /// всех предков `TextSpan` (так видит текст движок).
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

  /// Раскрывает журнальную группу двух записей «Жим штанги лёжа».
  Future<void> expandJournalGroup(WidgetTester tester) async {
    final date = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final bench =
        store.exercises.firstWhere((e) => e.name == 'Жим штанги лёжа');
    final header = find.byKey(ValueKey('workoutGroup|$date|${bench.id}'));
    if (header.evaluate().isEmpty) return;
    final collapsedIcon = find.descendant(
      of: header,
      matching: find.byIcon(Icons.expand_more),
    );
    if (collapsedIcon.evaluate().isNotEmpty) {
      await tester.tap(header);
      await tester.pumpAndSettle();
    }
  }

  /// Раскрывает категорию справочника.
  Future<void> openExerciseCategory(WidgetTester tester, String title) async {
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
  }

  /// Раскрывает категорию и день в тренировочных днях.
  Future<void> openDay(WidgetTester tester) async {
    await tester.tap(find.textContaining('Без категории'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Тест-день'));
    await tester.pumpAndSettle();
  }

  // ==================== Группа 1: кастомные размеры ====================

  group('кастомные размеры 24/22/20/26/18', () {
    testWidgets('журнал: год/месяц/день/подпись/заголовок/данные/🏆',
        (tester) async {
      await pumpTree(tester, const WorkoutTable(), sizes: custom);
      await expandJournalGroup(tester);
      final now = DateTime.now();

      expect(
        fontSizeOf(tester, find.text(now.year.toString())),
        24,
        reason: 'год',
      );
      expect(
        fontSizeOf(
          tester,
          find.textContaining(
            DateFormat('MMMM', 'ru').format(now).toUpperCase(),
          ),
        ),
        22,
        reason: 'месяц',
      );
      expect(
        fontSizeOf(
          tester,
          find.text(DateFormat('dd MMMM yyyy, EEEE', 'ru').format(now)),
        ),
        20,
        reason: 'день',
      );

      // Подпись дня: `day − 1`.
      expect(
        firstSpanFontSize(tester, find.textContaining('Тоннаж')),
        19,
        reason: 'подпись дня',
      );

      // Записей две → finder находит два `Text`.
      expect(
        fontSizeOf(tester, find.textContaining('Жим штанги лёжа — ').first),
        26,
        reason: 'заголовок карточки',
      );

      // Заголовок группы упражнений — тоже `entryTitle`.
      expect(
        fontSizeOf(tester, find.text('Жим штанги лёжа · 2 записи')),
        26,
        reason: 'заголовок группы',
      );

      // Данные карточки: корневой стиль `entryDetails`.
      expect(
        tester.widget<RichText>(cardRichText('1ПМ').first).text.style!.fontSize,
        18,
        reason: 'данные карточки',
      );

      // 🏆 — акцент `entryDetails + 2`.
      final record = tester.widget<RichText>(cardRichText('🏆').first);
      TextSpan? recordSpan;
      record.text.visitChildren((span) {
        if (span is TextSpan && (span.text ?? '').contains('🏆')) {
          recordSpan = span;
          return false;
        }
        return true;
      });
      expect(recordSpan!.style!.fontSize, 20, reason: '🏆 = 18 + 2');
    });

    testWidgets('измерения: год/месяц/день/заголовок/данные', (tester) async {
      await pumpTree(tester, const MeasurementTable(), sizes: custom);
      final now = DateTime.now();

      expect(fontSizeOf(tester, find.text(now.year.toString())), 24);
      expect(
        fontSizeOf(
          tester,
          find.textContaining(
            DateFormat('MMMM', 'ru').format(now).toUpperCase(),
          ),
        ),
        22,
      );
      expect(
        fontSizeOf(
          tester,
          find.text(DateFormat('dd MMMM yyyy', 'ru').format(now)),
        ),
        20,
        reason: 'день измерений',
      );
      expect(fontSizeOf(tester, find.text('Вес, общий')), 26,
          reason: 'заголовок карточки');
      expect(
        tester.widget<RichText>(cardRichText('77.7').first).text.style!.fontSize,
        18,
        reason: 'данные карточки',
      );
    });

    testWidgets('упражнения: категория/название/мета', (tester) async {
      await pumpTree(tester, const ExerciseTable(), sizes: custom);
      await openExerciseCategory(tester, 'Тест-категория (1)');

      expect(
        fontSizeOf(tester, find.text('Тест-категория (1)')),
        24,
        reason: 'категория (year)',
      );
      expect(
        fontSizeOf(tester, find.text('Жим штанги лёжа')),
        26,
        reason: 'название упражнения (entryTitle)',
      );
      expect(
        fontSizeOf(tester, find.text('Тест-категория')),
        16,
        reason: 'мета = entryDetails − 2 = 16',
      );
    });

    testWidgets('дни: категория/название/«N упражнений»/упражнение/данные',
        (tester) async {
      await pumpTree(tester, const TrainingDayTable(), sizes: custom);
      await openDay(tester);

      expect(
        fontSizeOf(tester, find.text('Без категории (1)')),
        24,
        reason: 'категория (year)',
      );
      expect(
        fontSizeOf(tester, find.text('Тест-день')),
        22,
        reason: 'название дня = второй уровень (month)',
      );
      expect(
        fontSizeOf(tester, find.text('2 упражнений')),
        18,
        reason: '«N упражнений» (entryDetails)',
      );
      expect(
        fontSizeOf(tester, find.text('Жим штанги лёжа')),
        24,
        reason: 'упражнение в дне (entryTitle − 2)',
      );
      expect(
        fontSizeOf(tester, find.textContaining('вес: 50.0')),
        18,
        reason: 'данные упражнения (entryDetails)',
      );
    });
  });

  // ==================== Журнал: базовые метрики и начертания ====================

  group('журнал: базовые метрики и начертания', () {
    void expectBase(TextStyle style, TextStyle base, String role) {
      expect(style.height, base.height, reason: '$role.height');
      expect(
        style.letterSpacing,
        base.letterSpacing,
        reason: '$role.letterSpacing',
      );
      expect(style.wordSpacing, base.wordSpacing, reason: '$role.wordSpacing');
      expect(style.fontFamily, base.fontFamily, reason: '$role.fontFamily');
      expect(
        style.fontFamilyFallback,
        base.fontFamilyFallback,
        reason: '$role.fontFamilyFallback',
      );
    }

    testWidgets('год/месяц/день/подпись/группа/мета: база и веса', (
      tester,
    ) async {
      await pumpTree(tester, const WorkoutTable(), sizes: custom);
      await expandJournalGroup(tester);
      final now = DateTime.now();
      final context = tester.element(find.byType(WorkoutTable));
      final textTheme = Theme.of(context).textTheme;
      final bodyLarge = textTheme.bodyLarge!;
      final bodyMedium = textTheme.bodyMedium!;
      final monthUpper = DateFormat('MMMM', 'ru').format(now).toUpperCase();
      final dayText = DateFormat('dd MMMM yyyy, EEEE', 'ru').format(now);

      // Заголовки уровней: bodyLarge + размер + вес.
      final year = effectiveStyleFor(
        richTextOf(tester, find.text(now.year.toString())),
        now.year.toString(),
      );
      expect(year.fontSize, 24, reason: 'год');
      expect(year.fontWeight, FontWeight.bold);
      expectBase(year, bodyLarge, 'год');

      final month = effectiveStyleFor(
        richTextOf(tester, find.textContaining(monthUpper)),
        monthUpper,
      );
      expect(month.fontSize, 22, reason: 'месяц');
      expect(month.fontWeight, FontWeight.w600);
      expectBase(month, bodyLarge, 'месяц');

      final day = effectiveStyleFor(
        richTextOf(tester, find.text(dayText)),
        dayText,
      );
      expect(day.fontSize, 20, reason: 'день');
      expect(day.fontWeight, FontWeight.w500);
      expectBase(day, bodyLarge, 'день');

      // Подпись дня: корневой style Text.rich + bodyMedium-база.
      final daySubtitle = effectiveStyleFor(
        richTextOf(tester, find.textContaining('Тоннаж')),
        '✅ Выполнено',
      );
      expect(daySubtitle.fontSize, 19, reason: 'подпись дня = day − 1');
      expect(daySubtitle.fontWeight, bodyMedium.fontWeight);
      expectBase(daySubtitle, bodyMedium, 'подпись дня');

      // Заголовок группы упражнений: bodyLarge, entryTitle, w600.
      final groupTitle = effectiveStyleFor(
        richTextOf(tester, find.text('Жим штанги лёжа · 2 записи')),
        'Жим штанги лёжа',
      );
      expect(groupTitle.fontSize, 26);
      expect(groupTitle.fontWeight, FontWeight.w600);
      expectBase(groupTitle, bodyLarge, 'заголовок группы');

      // Сводка группы: bodyMedium, entryMeta, w400.
      final bench =
          store.exercises.firstWhere((e) => e.name == 'Жим штанги лёжа');
      final summary = effectiveStyleFor(
        richTextOf(
          tester,
          find.byKey(
            ValueKey('workoutGroupSummary|${today()}|${bench.id}'),
          ),
        ),
        '✅ Выполнено',
      );
      expect(summary.fontSize, 16, reason: 'мета = entryDetails − 2');
      expect(summary.fontWeight, bodyMedium.fontWeight);
      expectBase(summary, bodyMedium, 'сводка группы');
    });

    testWidgets('карточка: имя bold, категория entryTitle/w400, данные и 🏆', (
      tester,
    ) async {
      await pumpTree(tester, const WorkoutTable(), sizes: custom);
      await expandJournalGroup(tester);
      final context = tester.element(find.byType(WorkoutTable));
      final textTheme = Theme.of(context).textTheme;
      final bodyLarge = textTheme.bodyLarge!;
      final bodyMedium = textTheme.bodyMedium!;

      final titleFinder = find.textContaining('Жим штанги лёжа — ').first;
      final titleRt = richTextOf(tester, titleFinder);
      final titleText = tester.widget<Text>(titleFinder);
      final rootSpan = titleText.textSpan! as TextSpan;

      // Корень заголовка: entryTitle, w400, база bodyLarge.
      expect(rootSpan.style!.fontSize, 26, reason: 'корень: entryTitle');
      expect(rootSpan.style!.fontWeight, FontWeight.normal);
      expectBase(rootSpan.style!, bodyLarge, 'корень заголовка');

      // Имя: bold, тот же entryTitle; категория: entryTitle обычным.
      final name = effectiveStyleFor(titleRt, 'Жим штанги лёжа');
      expect(name.fontSize, 26);
      expect(name.fontWeight, FontWeight.bold);
      expectBase(name, bodyLarge, 'имя');

      final category = effectiveStyleFor(titleRt, 'Тест-категория');
      expect(category.fontSize, 26, reason: 'категория = entryTitle, не meta');
      expect(category.fontWeight, FontWeight.normal);
      expectBase(category, bodyLarge, 'категория');

      // Данные: база bodyMedium, entryDetails.
      final detailsRt = tester.widget<RichText>(cardRichText('1ПМ').first);
      final details = detailsRt.text.style!;
      expect(details.fontSize, 18);
      expect(details.fontWeight, bodyMedium.fontWeight);
      expectBase(details, bodyMedium, 'данные');

      // 🏆: entryDetails + 2, база bodyMedium.
      final recordRt = cardRichText('🏆').first;
      final record = effectiveStyleFor(
        tester.widget<RichText>(recordRt),
        '🏆',
      );
      expect(record.fontSize, 20, reason: '🏆 = entryDetails + 2');
      expect(record.fontWeight, bodyMedium.fontWeight);
      expectBase(record, bodyMedium, '🏆');

      // Жирный вес «80 кг»: bold поверх entryDetails.
      final bold = effectiveStyleWhere(
        tester.widget<RichText>(recordRt),
        (span, merged) =>
            merged.fontWeight == FontWeight.bold &&
            (span.text ?? '').contains('кг'),
        'жирный вес',
      );
      expect(bold.fontSize, 18);
      expect(bold.fontWeight, FontWeight.bold);
      expectBase(bold, bodyMedium, 'жирный вес');
    });

    testWidgets(
      'выбранная карточка: primary у корня/имени, снятие — onSurface',
      (tester) async {
        await pumpTree(tester, const WorkoutTable(), sizes: custom);
        await expandJournalGroup(tester);

        final context = tester.element(find.byType(WorkoutTable));
        final colorScheme = Theme.of(context).colorScheme;
        final titleFinder = find.textContaining('Жим штанги лёжа — ').first;

        TextStyle nameStyle() => effectiveStyleFor(
          richTextOf(tester, titleFinder),
          'Жим штанги лёжа',
        );
        TextStyle categoryStyle() => effectiveStyleFor(
          richTextOf(tester, titleFinder),
          'Тест-категория',
        );

        // Невыбранная: корень (категория наследует его) и имя — onSurface.
        expect(categoryStyle().color, colorScheme.onSurface);
        expect(nameStyle().color, colorScheme.onSurface);

        // Одиночный тап: выделение фиксируется через kCardSingleTapDelayMs.
        await tester.ensureVisible(titleFinder);
        await tester.pumpAndSettle();
        await tester.tap(titleFinder);
        await tester.pump(
          const Duration(milliseconds: kCardSingleTapDelayMs + 20),
        );
        await tester.pumpAndSettle();

        // Выбранная: primary и у корня заголовка, и у имени.
        expect(categoryStyle().color, colorScheme.primary);
        expect(nameStyle().color, colorScheme.primary);
        expect(nameStyle().fontWeight, FontWeight.bold);
        expect(categoryStyle().fontWeight, FontWeight.normal);
        // Цвет задаётся корню, span имени несёт только fontWeight —
        // иначе он перекрыл бы primary выбранного ListTile.
        expect(nameStyle().color, isNot(colorScheme.onSurface));

        // Повторный одиночный тап снимает выделение → снова onSurface.
        await tester.ensureVisible(titleFinder);
        await tester.pumpAndSettle();
        await tester.tap(titleFinder);
        await tester.pump(
          const Duration(milliseconds: kCardSingleTapDelayMs + 20),
        );
        await tester.pumpAndSettle();

        expect(categoryStyle().color, colorScheme.onSurface);
        expect(nameStyle().color, colorScheme.onSurface);
      },
    );
  });

  // ==================== Группа 2: дефолты и дельты § 2.4 ====================

  group('дефолты и дельты § 2.4', () {
    testWidgets('журнал при дефолтах — как раньше: 16/14/12/11/16/14/16',
        (tester) async {
      await pumpTree(tester, const WorkoutTable());
      await expandJournalGroup(tester);
      final now = DateTime.now();

      expect(fontSizeOf(tester, find.text(now.year.toString())), 16);
      expect(
        fontSizeOf(
          tester,
          find.textContaining(
            DateFormat('MMMM', 'ru').format(now).toUpperCase(),
          ),
        ),
        14,
      );
      expect(
        fontSizeOf(
          tester,
          find.text(DateFormat('dd MMMM yyyy, EEEE', 'ru').format(now)),
        ),
        12,
      );
      expect(firstSpanFontSize(tester, find.textContaining('Тоннаж')), 11);
      expect(
        fontSizeOf(tester, find.textContaining('Жим штанги лёжа — ').first),
        16,
      );
      expect(
        tester.widget<RichText>(cardRichText('1ПМ').first).text.style!.fontSize,
        14,
      );
      final record = tester.widget<RichText>(cardRichText('🏆').first);
      TextSpan? recordSpan;
      record.text.visitChildren((span) {
        if (span is TextSpan && (span.text ?? '').contains('🏆')) {
          recordSpan = span;
          return false;
        }
        return true;
      });
      expect(recordSpan!.style!.fontSize, 16, reason: '🏆 = 14 + 2');
    });

    testWidgets('измерения при дефолтах — 16/14/12/16/14', (tester) async {
      await pumpTree(tester, const MeasurementTable());
      final now = DateTime.now();

      expect(fontSizeOf(tester, find.text(now.year.toString())), 16);
      expect(
        fontSizeOf(
          tester,
          find.textContaining(
            DateFormat('MMMM', 'ru').format(now).toUpperCase(),
          ),
        ),
        14,
      );
      expect(
        fontSizeOf(
          tester,
          find.text(DateFormat('dd MMMM yyyy', 'ru').format(now)),
        ),
        12,
      );
      expect(fontSizeOf(tester, find.text('Вес, общий')), 16);
      expect(
        tester.widget<RichText>(cardRichText('77.7').first).text.style!.fontSize,
        14,
      );
    });

    testWidgets('упражнения: название 16 (было 14), мета 12, категория 16',
        (tester) async {
      await pumpTree(tester, const ExerciseTable());
      await openExerciseCategory(tester, 'Тест-категория (1)');

      expect(
        fontSizeOf(tester, find.text('Тест-категория (1)')),
        16,
        reason: 'категория — без изменений',
      );
      expect(
        fontSizeOf(tester, find.text('Жим штанги лёжа')),
        16,
        reason: 'дельта § 2.4: упражнение 14 → 16 (как заголовок журнала)',
      );
      expect(
        fontSizeOf(tester, find.text('Тест-категория')),
        12,
        reason: 'мета — без изменений',
      );
    });

    testWidgets('дни: название дня 14 и упражнение в дне 14',
        (tester) async {
      await pumpTree(tester, const TrainingDayTable());
      await openDay(tester);

      expect(fontSizeOf(tester, find.text('Без категории (1)')), 16);
      expect(
        fontSizeOf(tester, find.text('Тест-день')),
        14,
        reason: 'дельта § 2.4: название дня 16 → 14 (второй уровень)',
      );
      expect(
        tester.widget<Text>(find.text('Тест-день')).style!.fontWeight,
        FontWeight.bold,
        reason: 'bold дня сохранён',
      );
      expect(fontSizeOf(tester, find.text('2 упражнений')), 14);
      expect(
        fontSizeOf(tester, find.text('Жим штанги лёжа')),
        14,
        reason: 'дельта: упражнение в дне entryTitle 16 → 14',
      );
      expect(fontSizeOf(tester, find.textContaining('вес: 50.0')), 14);
    });
  });

  // ==================== Группа 3: fallback без AppTypography ====================

  group('fallback: тема без AppTypography', () {
    testWidgets('журнал рисует дефолтные размеры, без падений',
        (tester) async {
      await pumpTree(tester, const WorkoutTable(), bareTheme: true);
      final now = DateTime.now();

      expect(tester.takeException(), isNull);
      expect(fontSizeOf(tester, find.text(now.year.toString())), 16);
      expect(
        fontSizeOf(
          tester,
          find.text(DateFormat('dd MMMM yyyy, EEEE', 'ru').format(now)),
        ),
        12,
      );
      expect(firstSpanFontSize(tester, find.textContaining('Тоннаж')), 11);
    });

    testWidgets('дни рисуют дефолтные размеры, без падений', (tester) async {
      await pumpTree(tester, const TrainingDayTable(), bareTheme: true);
      await openDay(tester);

      expect(tester.takeException(), isNull);
      expect(fontSizeOf(tester, find.text('Без категории (1)')), 16);
      expect(fontSizeOf(tester, find.text('Тест-день')), 14);
      expect(fontSizeOf(tester, find.text('Жим штанги лёжа')), 14);
    });
  });

  // ==================== Группа 4: smoke 32 px ====================

  group('smoke 32 px + длинное название', () {
    const max = TreeFontSizes(
      year: 32,
      month: 32,
      day: 32,
      entryTitle: 32,
      entryDetails: 32,
    );

    setUp(() async {
      // Длинное название — чтобы карточки и строки реально переносились.
      final categoryId = store.categories
          .firstWhere((c) => c.name == 'Тест-категория')
          .id;
      await store.addExercise(
        ExerciseEntry(
          id: 0,
          name: 'Очень длинное название упражнения для проверки переноса '
              'текста на максимальном размере шрифта',
          categoryId: categoryId,
        ),
      );
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: today(),
        exerciseId: store.exercises.last.id,
        sets: 3,
        reps: 12,
        weight: 42.5,
        isExec: true,
      ));
    });

    void useNarrowView(WidgetTester tester) {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }

    testWidgets('журнал', (tester) async {
      useNarrowView(tester);
      await pumpTree(tester, const WorkoutTable(), sizes: max);
      expect(tester.takeException(), isNull);
    });

    testWidgets('измерения', (tester) async {
      useNarrowView(tester);
      await pumpTree(tester, const MeasurementTable(), sizes: max);
      expect(tester.takeException(), isNull);
    });

    testWidgets('упражнения', (tester) async {
      useNarrowView(tester);
      await pumpTree(tester, const ExerciseTable(), sizes: max);
      await openExerciseCategory(tester, 'Тест-категория (2)');
      expect(tester.takeException(), isNull);
    });

    testWidgets('дни', (tester) async {
      useNarrowView(tester);
      await pumpTree(tester, const TrainingDayTable(), sizes: max);
      await openDay(tester);
      expect(tester.takeException(), isNull);
    });
  });

  // ==================== Группа 5: smoke textScaler ====================

  group('smoke textScaler 2.0', () {
    const sizes = TreeFontSizes(day: 20);

    testWidgets('данные карточки журнала масштабируются системой',
        (tester) async {
      await pumpTree(
        tester,
        const WorkoutTable(),
        sizes: sizes,
        textScaler: TextScaler.linear(2.0),
      );
      await expandJournalGroup(tester);

      final card = tester.widget<RichText>(cardRichText('1ПМ').first);
      expect(
        card.textScaler,
        isNot(TextScaler.noScaling),
        reason: 'RichText карточки обязан получить textScaler из MediaQuery',
      );
      expect(card.textScaler, TextScaler.linear(2.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('данные карточки измерений масштабируются системой',
        (tester) async {
      await pumpTree(
        tester,
        const MeasurementTable(),
        sizes: sizes,
        textScaler: TextScaler.linear(2.0),
      );

      final card = tester.widget<RichText>(cardRichText('77.7').first);
      expect(card.textScaler, TextScaler.linear(2.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('«День 20» при системном масштабе 2.0 — без overflow',
        (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await pumpTree(
        tester,
        const WorkoutTable(),
        sizes: sizes,
        textScaler: TextScaler.linear(2.0),
      );

      final now = DateTime.now();
      expect(
        fontSizeOf(
          tester,
          find.text(DateFormat('dd MMMM yyyy, EEEE', 'ru').format(now)),
        ),
        20,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
