import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/label_sort.dart';
import 'package:drblackfit/widgets/progress_chart_screen.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;
  late Future<Directory> Function() originalDirectoryProvider;

  setUp(() async {
    originalDirectoryProvider = DataManager.directoryProvider;
    tempDir = await Directory.systemTemp.createTemp('progress_chart_test_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    DataManager.saveDataCallCount = 0;

    // ВАЖНО: createForTesting делает file I/O (DataManager.init →
    // File.readAsString). Внутри testWidgets (fake-async zone) такой
    // await никогда не завершится — реальный event loop его не видит.
    // setUp выполняется в реальной зоне, поэтому file I/O штатно
    // разрешается здесь.
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    DataManager.directoryProvider = originalDirectoryProvider;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget wrap(Widget child) {
    return ChangeNotifierProvider<AppDataStore>.value(
      value: store,
      child: MaterialApp(home: child),
    );
  }

  // `items` — поле DropdownButton, не DropdownButtonFormField.
  List<String> dropdownLabels(WidgetTester tester) {
    final dropdown = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    return dropdown.items!
        .map((i) => (i.child as Text).data!)
        .toList(growable: false);
  }

  /// `pumpAndSettle` зависает, пока `CircularProgressIndicator` крутится:
  /// его анимация бесконечна. Ждём исчезновения спиннера серией `pump`-ов.
  /// `_init` (2 await) + `setState(_isLoading = false)` разрешаются за
  /// 3–4 pump-а — запас 20 на будущее.
  Future<void> settleLoading(WidgetTester tester) async {
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
        return;
      }
    }
    fail('CircularProgressIndicator не исчез за 20 pump-ов: '
        '_isLoading не сбрасывается');
  }

  // ==================== Dropdown упражнений ====================

  testWidgets('«Все упражнения» — первый элемент dropdown', (tester) async {
    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);

    final labels = dropdownLabels(tester);
    expect(labels.first, 'Все упражнения');
  });

  testWidgets('упражнения в dropdown отсортированы по алфавиту',
      (tester) async {
    final cat = store.categories.first;
    // Данные добавляются в fake-async, но persistChanges = false →
    // file I/O нет, разрешается в микротаске.
    await store.addExercise(
      ExerciseEntry(id: 0, name: 'Яблоко', categoryId: cat.id),
    );
    await store.addExercise(
      ExerciseEntry(id: 0, name: 'Ёлка', categoryId: cat.id),
    );
    await store.addExercise(
      ExerciseEntry(id: 0, name: 'Абрикос', categoryId: cat.id),
    );

    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);

    final nonSentinel = dropdownLabels(tester)
        .where((s) => s != 'Все упражнения')
        .toList(growable: false);

    final a = nonSentinel.indexOf('Абрикос');
    final e = nonSentinel.indexOf('Ёлка');
    final y = nonSentinel.indexOf('Яблоко');
    expect(a, lessThan(e));
    expect(e, lessThan(y));

    final sorted = [...nonSentinel]..sort(compareByLabel);
    expect(nonSentinel, sorted);
  });

  testWidgets('кардио-упражнения не попадают в dropdown', (tester) async {
    await store.addCategory(
      CategoryEntry(id: 0, name: 'Кардио', cardio: 1),
    );
    final cardio = store.categories.firstWhere((c) => c.cardio == 1);
    await store.addExercise(
      ExerciseEntry(id: 0, name: 'Бег на дорожке', categoryId: cardio.id),
    );

    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);

    expect(dropdownLabels(tester), isNot(contains('Бег на дорожке')));
  });

  testWidgets('initialExerciseId — выбран при первом открытии',
      (tester) async {
    final exercise = store.exercises.first;

    await tester.pumpWidget(
      wrap(ProgressChartScreen(initialExerciseId: exercise.id)),
    );
    await settleLoading(tester);

    final dropdown = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(dropdown.value, exercise.name);
  });

  testWidgets('смена упражнения через dropdown обновляет value',
      (tester) async {
    final cat = store.categories.first;
    await store.addExercise(
      ExerciseEntry(id: 0, name: 'AAA', categoryId: cat.id),
    );
    await store.addExercise(
      ExerciseEntry(id: 0, name: 'BBB', categoryId: cat.id),
    );

    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle(); // меню открывается — спиннера нет
    await tester.tap(find.text('BBB').last);
    await settleLoading(tester); // onChanged → _isLoading = true снова

    final dropdown = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(dropdown.value, 'BBB');
  });

  // ==================== FilterChip ====================

  testWidgets('все 6 FilterChip присутствуют', (tester) async {
    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);

    expect(find.byType(FilterChip), findsNWidgets(6));
    for (final label in [
      'Вес',
      'Подходы',
      'Повторения',
      'Тоннаж',
      '1ПМ',
      '5ПМ',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('клик по «Подходы» сохраняет showSets в store',
      (tester) async {
    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);

    expect(store.settings?.showSets ?? false, isFalse);

    await tester.tap(find.text('Подходы'));
    await tester.pumpAndSettle();

    expect(store.settings!.showSets, isTrue);
  });

  testWidgets('настройки из store применяются к чипсам при открытии',
      (tester) async {
    await store.saveChartFilterState(
      showWeight: false,
      showSets: true,
      showReps: false,
      showTonnage: true,
      showOneRM: false,
      showFiveRM: false,
    );

    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);

    final chips =
        tester.widgetList<FilterChip>(find.byType(FilterChip)).toList();
    expect(chips[0].selected, isFalse); // Вес
    expect(chips[1].selected, isTrue);  // Подходы
    expect(chips[2].selected, isFalse); // Повторения
    expect(chips[3].selected, isTrue);  // Тоннаж
    expect(chips[4].selected, isFalse); // 1ПМ
    expect(chips[5].selected, isFalse); // 5ПМ
  });

  // ==================== График и легенда ====================

  testWidgets('пустой профиль → «Нет данных для отображения»',
      (tester) async {
    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);

    expect(find.text('Нет данных для отображения'), findsOneWidget);
    expect(find.text('Ср. вес/повтор (кг)'), findsNothing);
  });

  testWidgets('есть данные + showWeight=true → линия и лейбл в легенде',
      (tester) async {
    final exercise = store.exercises.first;
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-10-01',
      exerciseId: exercise.id,
      sets: 3,
      reps: 10,
      weight: 50,
      isExec: true,
      order: 1,
    ));

    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);

    expect(find.text('Ср. вес/повтор (кг)'), findsOneWidget);
    expect(find.text('Нет данных для отображения'), findsNothing);
  });

  testWidgets(
      '«Подходы»: «ср./упр.» для «Все», «всего» — для конкретного упражнения',
      (tester) async {
    // Явно добавляем упражнение с именем в начале кириллического алфавита.
    // store.exercises.first («Пулловер...») после сортировки уходит в
    // середину 22-элементного списка; в открытом DropdownButton (ListView,
    // виртуализированный) элемент за viewport не построен — find.text
    // его не находит.
    // См. 08-testing.md → «find.text(...).last на пунктах вне viewport».
    final cat = store.categories.first;
    final exerciseId = await store.addExercise(
      ExerciseEntry(id: 0, name: 'Ааа', categoryId: cat.id),
    );
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-10-01',
      exerciseId: exerciseId,
      sets: 3,
      reps: 10,
      weight: 50,
      isExec: true,
      order: 1,
    ));
    await store.saveChartFilterState(
      showWeight: false,
      showSets: true,
      showReps: false,
      showTonnage: false,
      showOneRM: false,
      showFiveRM: false,
    );

    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);
    expect(find.text('Ср. подходов/упр.'), findsOneWidget);
    expect(find.text('Подходы (всего)'), findsNothing);

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ааа').last);
    await settleLoading(tester);

    expect(find.text('Подходы (всего)'), findsOneWidget);
    expect(find.text('Ср. подходов/упр.'), findsNothing);
  });

  testWidgets('невыполненные записи не учитываются в графике',
      (tester) async {
    final exercise = store.exercises.first;
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-10-01',
      exerciseId: exercise.id,
      sets: 3,
      reps: 10,
      weight: 50,
      isExec: false,
      order: 1,
    ));

    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);

    expect(find.text('Нет данных для отображения'), findsOneWidget);
  });
}