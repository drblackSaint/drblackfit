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

  /// `fontSize` у конкретного спана `Text.rich` (подпись дня в журнале).
  double firstSpanFontSize(WidgetTester tester, Finder finder) {
    final span = tester.widget<Text>(finder).textSpan! as TextSpan;
    return span.children!.first.style!.fontSize!;
  }

  /// Карточные данные — сырой `RichText` (его не матчит `find.text`).
  Finder cardRichText(String contains) => find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText().contains(contains),
      );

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
