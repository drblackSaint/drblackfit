import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/day_category_entry.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/measurement_category_entry.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/widgets/category_table.dart';
import 'package:drblackfit/widgets/day_category_table.dart';
import 'package:drblackfit/widgets/exercise_table.dart';
import 'package:drblackfit/widgets/measurement_category_table.dart';
import 'package:drblackfit/widgets/measurement_table.dart';
import 'package:drblackfit/widgets/profile_table.dart';
import 'package:drblackfit/widgets/training_day_table.dart';
import 'package:drblackfit/widgets/workout_table.dart';

/// Живучесть выбора: выбранная запись исчезла из-под экрана (каскад,
/// удаление из соседнего экрана, restore/import, смена профиля).
///
/// Контракт: `tester.takeException()` == null, кнопки, зависящие от выбора,
/// не отрисованы, store соответствует сценарию (sanity мутации — иначе
/// тест проверял бы no-op).
///
/// Группы соответствуют § 5.2 плана
/// `plans/needImpl/id-lookup-and-selection-safety.md`:
///  1. журнал: смена профиля;
///  2. журнал: удаление записи;
///  3. журнал: каскад упражнения;
///  4. измерения: каскад категории;
///  5. дни: смена профиля;
///  6. упражнения: удаление выбранного;
///  7. справочники-категории (3 под-кейса);
///  8. профили: удаление активного;
///  9. журнал: гонка таймера одиночного тапа (9.1 — sanity, 9.2 — регресс).
void main() {
  late Directory tempDir;
  late Future<Directory> Function() originalDirectoryProvider;
  late AppDataStore store;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    originalDirectoryProvider = DataManager.directoryProvider;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_selection_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    DataManager.directoryProvider = originalDirectoryProvider;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  // ==================== Harness ====================

  String todayIso() => DateFormat('yyyy-MM-dd').format(DateTime.now());

  /// Монтирует экран с `AppDataStore` + `RestTimerController` (последний
  /// нужен журналу). Тема — по умолчанию: тест не проверяет шрифты.
  Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
    final controller = RestTimerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppDataStore>.value(value: store),
          ChangeNotifierProvider<RestTimerController>.value(value: controller),
        ],
        child: MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [kAppLocale],
          home: Scaffold(body: screen),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Гасит обе подсказки журнала: tips-баннер — нулевой элемент
  /// `ListView`, карточка уезжает вниз и без `ensureVisible` не находится.
  Future<void> hideWorkoutTips() async {
    await store.patchSettings(SettingsPatch());
    await store.markDoubleTapSeen();
    await store.markLongPressSeen();
  }

  Future<WorkoutEntry> seedWorkoutToday({int? exerciseId}) async {
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: todayIso(),
      exerciseId: exerciseId ?? store.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 50.0,
      isExec: false,
    ));
    return store.workouts.reduce((a, b) => a.id > b.id ? a : b);
  }

  /// Одиночный тап по карточке журнала: ручная детекция двойного тапа
  /// фиксирует выделение через [kCardSingleTapDelayMs] — ждём с запасом.
  Future<void> tapWorkoutCard(WidgetTester tester, String exerciseName) async {
    final finder = find.textContaining(exerciseName);
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pump(
      const Duration(milliseconds: kCardSingleTapDelayMs + 50),
    );
    await tester.pumpAndSettle();
  }

  Future<void> switchToNewProfile() async {
    await store.addProfile(ProfileEntry(id: 0, name: 'Профиль B'));
    await store.switchProfile(store.profiles.last.id);
  }

  // ==================== 1–3. Журнал ====================

  group('журнал', () {
    testWidgets('1. смена профиля сбрасывает выбор', (tester) async {
      await hideWorkoutTips();
      await seedWorkoutToday();
      final exerciseName = store.exercises.first.name;

      await pumpScreen(tester, const WorkoutTable());
      await tapWorkoutCard(tester, exerciseName);
      expect(find.text('Изменить'), findsOneWidget,
          reason: 'sanity: выделение довело до кнопок');

      await switchToNewProfile();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(store.workouts, isEmpty,
          reason: 'sanity: журнал нового профиля пуст');
      expect(find.text('Изменить'), findsNothing);
      expect(find.text('Удалить'), findsNothing);
      expect(find.text('Новый день'), findsNothing);
    });

    testWidgets('2. удаление записи из соседнего места сбрасывает выбор',
        (tester) async {
      await hideWorkoutTips();
      final exA = store.exercises[0];
      final exB = store.exercises[1];
      final first = await seedWorkoutToday(exerciseId: exA.id);
      final second = await seedWorkoutToday(exerciseId: exB.id);

      await pumpScreen(tester, const WorkoutTable());
      await tapWorkoutCard(tester, exA.name);
      await tapWorkoutCard(tester, exB.name);
      expect(find.text('Перенести'), findsOneWidget,
          reason: 'sanity: выделено две записи');
      expect(find.text('Новый день'), findsOneWidget);

      // Частичный прунинг: одна из двух выделенных записей исчезла —
      // кнопка становится «Изменить» (одна запись).
      await store.deleteWorkout(first.id);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(store.workouts, hasLength(1), reason: 'sanity: удалена одна');
      expect(find.text('Изменить'), findsOneWidget);
      expect(find.text('Перенести'), findsNothing);

      // Полный прунинг: не осталось ни одной записи.
      await store.deleteWorkout(second.id);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(store.workouts, isEmpty, reason: 'sanity: мутация прошла');
      expect(find.text('Изменить'), findsNothing);
      expect(find.text('Удалить'), findsNothing);
      expect(find.text('Новый день'), findsNothing);
    });

    testWidgets('3. каскад упражнения сбрасывает выбор в журнале',
        (tester) async {
      await hideWorkoutTips();
      final exercise = store.exercises.first;
      await seedWorkoutToday(exerciseId: exercise.id);

      await pumpScreen(tester, const WorkoutTable());
      await tapWorkoutCard(tester, exercise.name);
      expect(find.text('Изменить'), findsOneWidget, reason: 'sanity');

      await store.deleteExercise(exercise.id);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(store.exercises.any((e) => e.id == exercise.id), isFalse,
          reason: 'sanity: упражнение удалено');
      expect(store.workouts, isEmpty,
          reason: 'sanity: каскад удалил записи журнала');
      expect(find.text('Изменить'), findsNothing);
      expect(find.text('Удалить'), findsNothing);
      expect(find.text('Новый день'), findsNothing);
    });
  });

  // ==================== 4. Измерения ====================

  testWidgets('4. каскад категории измерений сбрасывает выбор',
      (tester) async {
    final category = store.measurementCategories.first;
    await store.addMeasurement(MeasurementEntry(
      id: 0,
      categoryId: category.id,
      value: 80.0,
      date: todayIso(),
    ));

    await pumpScreen(tester, const MeasurementTable());

    final card = find.text(category.name);
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text('Изменить'), findsOneWidget, reason: 'sanity');

    await store.deleteMeasurementCategory(category.id);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.measurements, isEmpty,
        reason: 'sanity: каскад удалил измерение');
    expect(find.text('Изменить'), findsNothing);
  });

  // ==================== 5. Тренировочные дни ====================

  testWidgets('5. смена профиля сбрасывает выбор дня', (tester) async {
    await store.addTrainingDay(TrainingDayEntry(
      id: 0,
      name: 'День A',
      exercises: [
        PlannedExercise(
          id: 0,
          exerciseId: store.exercises.first.id,
          sets: 3,
          reps: 10,
          weight: 50.0,
          position: 1,
        ),
      ],
    ));

    await pumpScreen(tester, const TrainingDayTable());
    await tester.tap(find.textContaining('Без категории'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('День A'));
    await tester.pumpAndSettle();
    expect(find.text('Изменить день'), findsOneWidget, reason: 'sanity');

    await switchToNewProfile();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.trainingDays, isEmpty,
        reason: 'sanity: у профиля B нет дней');
    expect(find.text('Изменить день'), findsNothing);
    expect(find.text('Удалить день'), findsNothing);
  });

  // ==================== 6. Упражнения ====================

  testWidgets('6. удаление выбранного упражнения сбрасывает выбор',
      (tester) async {
    final categoryId = await store.addCategory(
      CategoryEntry(id: 0, name: 'Тест-категория'),
    );
    final exerciseId = await store.addExercise(ExerciseEntry(
      id: 0,
      name: 'Тест-упражнение',
      categoryId: categoryId,
    ));

    await pumpScreen(tester, const ExerciseTable());
    await tester.scrollUntilVisible(
      find.text('Тест-категория (1)'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Тест-категория (1)'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Тест-упражнение'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Тест-упражнение'));
    await tester.pumpAndSettle();
    expect(find.text('Изменить'), findsOneWidget, reason: 'sanity');

    await store.deleteExercise(exerciseId);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.exercises.any((e) => e.id == exerciseId), isFalse,
        reason: 'sanity: упражнение удалено');
    expect(find.text('Изменить'), findsNothing);
    expect(find.text('Удалить'), findsNothing);
  });

  // ==================== 7. Справочники-категории ====================

  group('7. категории справочников', () {
    testWidgets('7a. категории упражнений', (tester) async {
      final categoryId = await store.addCategory(
        CategoryEntry(id: 0, name: 'Кат-A'),
      );

      await pumpScreen(tester, const CategoryTable());
      await tester.scrollUntilVisible(
        find.text('Кат-A'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Кат-A'));
      await tester.pumpAndSettle();
      expect(find.text('Изменить'), findsOneWidget, reason: 'sanity');

      await store.deleteCategory(categoryId);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(store.categories.any((c) => c.id == categoryId), isFalse,
          reason: 'sanity: категория удалена');
      expect(find.text('Изменить'), findsNothing);
      expect(find.text('Удалить'), findsNothing);
    });

    testWidgets('7b. категории дней', (tester) async {
      final categoryId = await store.addDayCategory(
        DayCategoryEntry(id: 0, name: 'Кат-D'),
      );

      await pumpScreen(tester, const DayCategoryTable());
      await tester.tap(find.text('Кат-D'));
      await tester.pumpAndSettle();
      expect(find.text('Изменить'), findsOneWidget, reason: 'sanity');

      await store.deleteDayCategory(categoryId);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(store.dayCategories.any((c) => c.id == categoryId), isFalse,
          reason: 'sanity: категория удалена');
      expect(find.text('Изменить'), findsNothing);
      expect(find.text('Удалить'), findsNothing);
    });

    testWidgets('7c. категории измерений', (tester) async {
      final categoryId = await store.addMeasurementCategory(
        MeasurementCategoryEntry(id: 0, name: 'Кат-M'),
      );

      await pumpScreen(tester, const MeasurementCategoryTable());
      // 15 дефолтных категорий + наша: `ListView.builder` строит только
      // видимые строки, поэтому до «Кат-M» нужно доскроллить.
      await tester.scrollUntilVisible(
        find.text('Кат-M'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Кат-M'));
      await tester.pumpAndSettle();
      expect(find.text('Изменить'), findsOneWidget, reason: 'sanity');

      await store.deleteMeasurementCategory(categoryId);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        store.measurementCategories.any((c) => c.id == categoryId),
        isFalse,
        reason: 'sanity: категория удалена',
      );
      expect(find.text('Изменить'), findsNothing);
      expect(find.text('Удалить'), findsNothing);
    });
  });

  // ==================== 8. Профили ====================

  testWidgets('8. удаление активного профиля сбрасывает выбор',
      (tester) async {
    await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
    final activeId = store.currentProfileId;

    await pumpScreen(tester, const ProfileTable());
    // Тап по активному профилю выделяет его (тап по неактивному —
    // переключает, см. `profile_table_test.dart`).
    await tester.tap(find.text('Основной'));
    await tester.pumpAndSettle();
    expect(find.text('Изменить'), findsOneWidget, reason: 'sanity');

    await store.deleteProfile(activeId);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.profiles, hasLength(1),
        reason: 'sanity: остался один профиль');
    expect(store.currentProfileId, isNot(activeId),
        reason: 'sanity: активным стал другой профиль');
    // «Удалить» после удаления скрыта и без прунинга (canDelete == false),
    // поэтому инвариант — только про «Изменить».
    expect(find.text('Изменить'), findsNothing);
  });

  // ==================== 9. Гонка таймера одиночного тапа ====================

  group('9. гонка таймера одиночного тапа (300 мс)', () {
    testWidgets('9.1 sanity: без удаления таймер доводит выделение до кнопок',
        (tester) async {
      await hideWorkoutTips();
      await seedWorkoutToday();
      final exerciseName = store.exercises.first.name;

      await pumpScreen(tester, const WorkoutTable());
      await tapWorkoutCard(tester, exerciseName);

      expect(find.text('Изменить'), findsOneWidget);
      expect(find.text('Удалить'), findsOneWidget);
    });

    testWidgets(
        '9.2 удаление до срабатывания таймера не восстанавливает выделение',
        (tester) async {
      await hideWorkoutTips();
      final workout = await seedWorkoutToday();
      final exerciseName = store.exercises.first.name;

      await pumpScreen(tester, const WorkoutTable());
      final finder = find.textContaining(exerciseName);
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();

      // Паузы из harness здесь нет: таймер ещё тикает.
      await tester.tap(finder);
      await store.deleteWorkout(workout.id);
      await tester.pump(
        const Duration(milliseconds: kCardSingleTapDelayMs + 50),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(store.workouts, isEmpty, reason: 'sanity: мутация прошла');
      expect(find.text('Изменить'), findsNothing);
      expect(find.text('Удалить'), findsNothing);
      expect(find.text('Новый день'), findsNothing);
    });
  });
}
