import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/widgets/pr_dashboard_screen.dart';
import 'package:drblackfit/widgets/progress_chart_screen.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;
  late Future<Directory> Function() originalDirectoryProvider;

  setUp(() async {
    originalDirectoryProvider = DataManager.directoryProvider;
    tempDir = await Directory.systemTemp.createTemp('pr_dashboard_test_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    DataManager.saveDataCallCount = 0;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    DataManager.directoryProvider = originalDirectoryProvider;
    DataManager.saveDataCallCount = 0;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget wrap(Widget child) => ChangeNotifierProvider<AppDataStore>.value(
    value: store,
    child: MaterialApp(home: child),
  );

  Future<void> pumpScreen(WidgetTester tester, {int? initialExerciseId}) async {
    await tester.pumpWidget(
      wrap(PrDashboardScreen(initialExerciseId: initialExerciseId)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> settleLoading(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        return;
      }
    }
    fail('CircularProgressIndicator не исчез');
  }

  Future<int> addStrengthExercise(String name) async => store.addExercise(
    ExerciseEntry(id: 0, name: name, categoryId: store.categories.first.id),
  );

  Future<int> addCardioExercise(String name) async {
    await store.addCategory(CategoryEntry(id: 0, name: 'Кардио', cardio: 1));
    final cardio = store.categories.firstWhere((c) => c.cardio == 1);
    return store.addExercise(
      ExerciseEntry(id: 0, name: name, categoryId: cardio.id),
    );
  }

  Future<void> addWorkout({
    required int exerciseId,
    String date = '2026-01-01',
    double weight = 100,
    int reps = 5,
    int sets = 3,
    bool isExec = true,
    int order = 0,
    int? profileId,
  }) async {
    await store.addWorkout(
      WorkoutEntry(
        id: 0,
        profileId: profileId ?? store.currentProfileId,
        date: date,
        exerciseId: exerciseId,
        sets: sets,
        reps: reps,
        weight: weight,
        isExec: isExec,
        order: order,
      ),
    );
  }

  Finder dropdown() => find.byKey(const Key('prExerciseFilter'));

  Future<void> selectExercise(WidgetTester tester, String name) async {
    await tester.tap(dropdown());
    await tester.pumpAndSettle();
    await tester.tap(find.text(name).last);
    await tester.pumpAndSettle();
  }

  testWidgets('пустой профиль: глобальное пустое состояние', (tester) async {
    await pumpScreen(tester);

    expect(find.text('Пока нет рекордов'), findsOneWidget);
    expect(
      find.textContaining('Отметьте тренировку выполненной'),
      findsOneWidget,
    );
  });

  testWidgets('одна запись: три карточки и история', (tester) async {
    final id = await addStrengthExercise('Жим');
    await addWorkout(exerciseId: id);

    await pumpScreen(tester);

    expect(
      find.text('1 упражнение · 3 рекорда · последний 01.01.2026'),
      findsOneWidget,
    );
    expect(find.text('112.51 кг'), findsWidgets);
    expect(find.text('100 кг × 5'), findsWidgets);
    expect(find.text('1500.0 кг'), findsWidgets);
    expect(find.byKey(const Key('prHistoryList')), findsOneWidget);
  });

  testWidgets('фильтр по упражнению меняет карточки и историю', (tester) async {
    final first = await addStrengthExercise('Жим');
    final second = await addStrengthExercise('Присед');
    await addWorkout(exerciseId: first, weight: 100);
    await addWorkout(exerciseId: second, weight: 200);

    await pumpScreen(tester);
    await selectExercise(tester, 'Жим');

    expect(find.textContaining('3 рекорда'), findsOneWidget);
    expect(find.text('100 кг × 5'), findsWidgets);
    expect(
      find.text('200 кг × 5'),
      findsNothing,
      reason: 'в истории выбранного упражнения только Жим',
    );
  });

  testWidgets('кардио и невыполненные записи не участвуют', (tester) async {
    final strength = await addStrengthExercise('Жим');
    final cardio = await addCardioExercise('Бег');
    await addWorkout(exerciseId: strength, isExec: false);
    await addWorkout(exerciseId: cardio, weight: 200);

    await pumpScreen(tester);

    expect(find.text('Пока нет рекордов'), findsOneWidget);
  });

  testWidgets('выбранное упражнение без рекордов: «—» и локальный EmptyState', (
    tester,
  ) async {
    final withRecords = await addStrengthExercise('Жим');
    final empty = await addStrengthExercise('Присед');
    await addWorkout(exerciseId: withRecords);

    await pumpScreen(tester, initialExerciseId: empty);

    expect(find.text('0 рекордов'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(3));
    // Секция «Динамика» сдвинула пустое состояние вниз — доводим до кадра.
    await tester.scrollUntilVisible(
      find.text('Пока нет рекордов'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Пока нет рекордов'), findsOneWidget);
    expect(find.textContaining('У этого упражнения'), findsOneWidget);
  });

  testWidgets('initialExerciseId на кардио/несуществующее → все', (
    tester,
  ) async {
    final strength = await addStrengthExercise('Жим');
    final cardio = await addCardioExercise('Бег');
    await addWorkout(exerciseId: strength);

    await pumpScreen(tester, initialExerciseId: cardio);
    expect(
      tester.widget<DropdownButtonFormField<int>>(dropdown()).initialValue,
      -1,
    );
    await pumpScreen(tester, initialExerciseId: 9999);
    expect(
      tester.widget<DropdownButtonFormField<int>>(dropdown()).initialValue,
      -1,
    );
  });

  testWidgets('история отсортирована по дате, свежие сверху', (tester) async {
    final id = await addStrengthExercise('Жим');
    await addWorkout(exerciseId: id, date: '2026-01-01', weight: 100, order: 1);
    await addWorkout(exerciseId: id, date: '2026-02-01', weight: 110, order: 1);

    await pumpScreen(tester);

    final rows = find.byKey(const Key('prHistoryList'));
    expect(rows, findsOneWidget);
    expect(find.text('01.02.2026 · +10.0 кг'), findsWidgets);
    // Плитки на всю ширину выше прежних строк, поэтому вторая карточка
    // может быть за пределами экрана — прокручиваем список.
    // Секция «Динамика» сдвинула историю вниз — прокручиваем список.
    await tester.drag(
      find.byType(Scrollable).first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    expect(find.text('01.01.2026 · первый'), findsWidgets);
  });

  testWidgets('смена профиля перечитывает записи', (tester) async {
    final id = await addStrengthExercise('Жим');
    await addWorkout(exerciseId: id, weight: 100);

    final second = await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
    await store.switchProfile(second);
    await addWorkout(exerciseId: id, weight: 120);

    await pumpScreen(tester);
    expect(find.text('120 кг × 5'), findsWidgets);

    await store.switchProfile(1);
    await tester.pumpAndSettle();
    expect(find.text('100 кг × 5'), findsWidgets);
  });

  testWidgets('выбор пользователя не сбрасывается после изменения журнала', (
    tester,
  ) async {
    final first = await addStrengthExercise('Жим');
    final second = await addStrengthExercise('Присед');
    await addWorkout(exerciseId: first);
    await addWorkout(exerciseId: second);

    await pumpScreen(tester);
    await selectExercise(tester, 'Жим');

    await addWorkout(exerciseId: first, date: '2026-02-01', weight: 105);
    await tester.pumpAndSettle();

    expect(
      tester.widget<DropdownButtonFormField<int>>(dropdown()).initialValue,
      first,
    );
  });

  testWidgets('удаление выбранного упражнения сбрасывает фильтр', (
    tester,
  ) async {
    final id = await addStrengthExercise('Жим');
    await addWorkout(exerciseId: id);

    await pumpScreen(tester, initialExerciseId: id);
    await store.deleteExercise(id);
    await tester.pumpAndSettle();

    expect(
      tester.widget<DropdownButtonFormField<int>>(dropdown()).initialValue,
      -1,
    );
  });

  testWidgets(
    'выполненные силовые без корректных метрик — отдельный EmptyState',
    (tester) async {
      final id = await addStrengthExercise('Жим');
      await addWorkout(exerciseId: id, weight: 0);

      await pumpScreen(tester);

      expect(find.text('Нет корректных силовых записей'), findsOneWidget);
    },
  );

  testWidgets('экран ничего не пишет в store', (tester) async {
    final id = await addStrengthExercise('Жим');
    await addWorkout(exerciseId: id);
    final beforeCount = store.workouts.length;
    final beforeVersion = store.workoutsVersion;

    await pumpScreen(tester);
    await selectExercise(tester, 'Жим');

    expect(store.workouts.length, beforeCount);
    expect(store.workoutsVersion, beforeVersion);
  });

  testWidgets('360 dp и textScaler 2.0 без overflow', (tester) async {
    final id = await addStrengthExercise('Очень длинное название упражнения');
    await addWorkout(exerciseId: id);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(
      wrap(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: const PrDashboardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('кнопка в прогрессе открывает Рекорды с выбранным упражнением', (
    tester,
  ) async {
    final id = await addStrengthExercise('Жим');
    await addWorkout(exerciseId: id);

    await tester.pumpWidget(wrap(ProgressChartScreen(initialExerciseId: id)));
    await settleLoading(tester);

    await tester.tap(find.byKey(const Key('progressRecordsButton')));
    await tester.pumpAndSettle();

    expect(find.byType(PrDashboardScreen), findsOneWidget);
    expect(
      tester.widget<DropdownButtonFormField<int>>(dropdown()).initialValue,
      id,
    );
  });
}
