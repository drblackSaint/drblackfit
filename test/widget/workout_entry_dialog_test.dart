import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/dialogs/workout_entry_dialog.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

/// Тесты для `WorkoutEntryDialog` — самого сложного диалога в проекте.
///
/// Спека называет его «единственное исключение из контракта диалогов»
/// (возвращает `WorkoutEntryDialogResult?`, 17 полей, две
/// взаимоисключающие ветки: «упражнение» и «из дня»), при этом до этого
/// файла у него не было ни одного теста. Самая ценная проверка —
/// интеграция `_fillFieldsForExercise` / `_caloriesForPlanned` /
/// `_updateExercisesFromDay`, где исторически жили баги (потеря comment,
/// кардио → отрицательные калории, порядок автозаполнения).
void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    DataManager.persistChanges = false;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_wed_');
    DataManager.directoryProvider = () async => tempDir;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  // ============ Хелперы ============

  /// Добавляет категорию `cardio: 1` и упражнение в ней.
  Future<int> makeCardioExercise(String name) async {
    final catId = await store.addCategory(
      CategoryEntry(id: 0, name: 'CardioTest', cardio: 1),
    );
    return store.addExercise(
      ExerciseEntry(id: 0, name: name, categoryId: catId),
    );
  }

  /// Открывает диалог через `showDialog` (диалог не имеет
  /// `show*Dialog`-обёртки — это `StatefulWidget`, который
  /// вызывающий код монтирует напрямую).
  Future<Future<WorkoutEntryDialogResult?>> openDialog(
    WidgetTester tester, {
    WorkoutEntry? entry,
    bool isEditing = false,
    DateTime? initialDate,
    bool allowMultiDate = false,
    PickDate? pickDate,
  }) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              ctx = context;
              return const Scaffold(body: SizedBox());
            },
          ),
        ),
      ),
    );

    final future = showDialog<WorkoutEntryDialogResult>(
      context: ctx,
      builder: (_) => WorkoutEntryDialog(
        store: store,
        entry: entry,
        isEditing: isEditing,
        initialDate: initialDate,
        allowMultiDate: allowMultiDate,
        pickDate: pickDate,
      ),
    );
    await tester.pumpAndSettle();
    return future;
  }

  /// Выбирает упражнение через bottom sheet поиска.
  ///
  /// После включения `search` в `WorkoutEntryDialog` exercise dropdown
  /// больше не `DropdownButtonFormField<int>`, а `InkWell + InputDecorator`,
  /// тап по которому открывает `showSearchPickerSheet`. Выбор — тап по
  /// `ListTile` в sheet; для надёжности сначала фильтруем поиском по
  /// имени, чтобы элемент был в видимой части `ListView.builder`
  /// независимо от количества упражнений в store.
  Future<void> selectExercise(WidgetTester tester, int exerciseId) async {
    final name =
        store.exercises.firstWhere((e) => e.id == exerciseId).name;

    // Открываем sheet упражнений: тапаем по InputDecorator с label
    // «Упражнение». Это search-режим (InkWell оборачивает InputDecorator).
    // Поиск по labelText надёжнее, чем ancestor-of-text: InputDecorator
    // Material 3 может класть label в отдельный слой.
    final exerciseField = find.byWidgetPredicate(
      (w) => w is InputDecorator && w.decoration.labelText == 'Упражнение',
    );
    expect(exerciseField, findsOneWidget);
    await tester.tap(exerciseField);
    await tester.pumpAndSettle();

    // Внутри sheet'а — единственный TextField (поиск). Берём по типу:
    // comment-поле диалога — TextFormField, но hint у него другой,
    // а в sheet TextField один.
    final searchField = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(TextField),
    );
    expect(searchField, findsOneWidget);
    await tester.enterText(searchField, name);
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(
      of: find.byType(ListTile),
      matching: find.text(name),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> selectDay(WidgetTester tester, int dayId) async {
    final dropdown = tester.widget<DropdownButtonFormField<int?>>(
      find.byType(DropdownButtonFormField<int?>),
    );
    dropdown.onChanged!(dayId);
    await tester.pumpAndSettle();
  }

  /// Вводит число в `NumberFieldWithButtons` по его label.
  /// `.first` — `find.text(label)` может матчить 2 `Text` (floating + rest label).
  Future<void> enterNumber(
    WidgetTester tester,
    String label,
    String value,
  ) async {
    final field = find.ancestor(
      of: find.text(label),
      matching: find.byType(TextField),
    ).first;
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.enterText(field, value);
    await tester.pump();
  }

  String readField(WidgetTester tester, String label) {
    final field = find.ancestor(
      of: find.text(label),
      matching: find.byType(TextField),
    ).first;
    return tester.widget<TextField>(field).controller?.text ?? '';
  }

  // ============ 1. Валидация ============

  testWidgets('валидация: пустое упражнение → диалог не закрывается',
      (tester) async {
    await openDialog(tester);

    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    expect(find.text('Новая тренировка'), findsOneWidget);
    expect(find.text('Выберите упражнение'), findsOneWidget);

    // Закрываем через «Отмена», чтобы future завершился.
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
  });

  // ============ 2. Strength, no history, дефолты из settings ============

  testWidgets(
      'strength без истории: sets/reps из settings, weight пустой',
      (tester) async {
    await store.patchSettings(
      const SettingsPatch(defaultSets: 5, defaultReps: 8),
    );
    final exerciseId = store.exercises.first.id;

    final future = await openDialog(tester);
    await selectExercise(tester, exerciseId);

    // Поля подставлены из settings, не из 3/12.
    expect(readField(tester, 'Подходы'), '5');
    expect(readField(tester, 'Повторения'), '8');
    // Вес пуст: истории нет → не заполняется.
    expect(readField(tester, 'Вес (кг)'), '');

    // Валидация требует вес.
    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();
    expect(find.text('Введите вес'), findsOneWidget);
    expect(find.text('Новая тренировка'), findsOneWidget);

    // Заполняем вес и сохраняем.
    await enterNumber(tester, 'Вес (кг)', '42.5');
    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result, isNotNull);
    expect(result!.isCardio, isFalse);
    expect(result.isFromDay, isFalse);
    expect(result.isEditing, isFalse);
    expect(result.exerciseId, exerciseId);
    expect(result.sets, 5);
    expect(result.reps, 8);
    expect(result.weight, 42.5);
    expect(result.intensity, 0);
    expect(result.duration, 0);
  });

  // ============ 3. Strength, с историей ============

  testWidgets(
      'strength с историей: поля из lastWorkout + подпись с датой',
      (tester) async {
    final exerciseId = store.exercises.first.id;
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-09-15',
      exerciseId: exerciseId,
      sets: 4,
      reps: 6,
      weight: 72.5,
      targetWeight: 80.0,
    ));

    await openDialog(tester);
    await selectExercise(tester, exerciseId);

    expect(readField(tester, 'Подходы'), '4');
    expect(readField(tester, 'Повторения'), '6');
    expect(readField(tester, 'Вес (кг)'), '72.5');
    expect(readField(tester, 'Целевой вес (кг) (опционально)'), '80.0');
    expect(
      find.textContaining('Значения из последней тренировки'),
      findsOneWidget,
    );
    expect(
      find.textContaining('2026-09-15'),
      findsWidgets,
    );
  });

  // ============ 4. Cardio, no history ============

  testWidgets('cardio без истории: дефолты 4/5, силовые поля скрыты',
      (tester) async {
    final cardioId = await makeCardioExercise('CardioRun');

    final future = await openDialog(tester);
    await selectExercise(tester, cardioId);

    // Силовые поля скрыты, кардио — показаны.
    expect(find.text('Подходы'), findsNothing);
    expect(find.text('Повторения'), findsNothing);
    expect(find.text('Вес (кг)'), findsNothing);
    expect(find.text('Интенсивность (0-10)'), findsWidgets);
    expect(find.text('Длительность (мин)'), findsWidgets);

    expect(readField(tester, 'Интенсивность (0-10)'), '4');
    expect(readField(tester, 'Длительность (мин)'), '5');

    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result, isNotNull);
    expect(result!.isCardio, isTrue);
    expect(result.exerciseId, cardioId);
    expect(result.sets, 0);
    expect(result.reps, 0);
    expect(result.weight, 0);
    expect(result.targetWeight, 0);
    expect(result.intensity, 4);
    expect(result.duration, 5);
  });

  // ============ 5. Cardio, с историей ============

  testWidgets('cardio с историей: intensity/duration из lastWorkout',
      (tester) async {
    final cardioId = await makeCardioExercise('CardioRun');
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-09-10',
      exerciseId: cardioId,
      sets: 0,
      reps: 0,
      weight: 0,
      intensity: 7,
      duration: 25,
    ));

    final future = await openDialog(tester);
    await selectExercise(tester, cardioId);

    expect(readField(tester, 'Интенсивность (0-10)'), '7');
    expect(readField(tester, 'Длительность (мин)'), '25');

    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result!.intensity, 7);
    expect(result.duration, 25);
  });

  // ============ 6. Переключение cardio ↔ strength ============

  testWidgets('переключение cardio → strength меняет набор полей',
      (tester) async {
    await makeCardioExercise('CardioRun');
    final strengthId = await store.addExercise(
      ExerciseEntry(id: 0, name: 'StrengthPress'),
    );

    final future = await openDialog(tester);

    final cardioId = store.exercises
        .firstWhere((e) => e.name == 'CardioRun').id;

    await selectExercise(tester, cardioId);
    expect(find.text('Интенсивность (0-10)'), findsWidgets);
    expect(find.text('Подходы'), findsNothing);

    await selectExercise(tester, strengthId);
    expect(find.text('Интенсивность (0-10)'), findsNothing);
    expect(find.text('Подходы'), findsWidgets);
    expect(find.text('Вес (кг)'), findsWidgets);

    // Вводим вес и сохраняем.
    await enterNumber(tester, 'Вес (кг)', '50');
    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result!.isCardio, isFalse);
    expect(result.exerciseId, strengthId);
  });

  // ============ 7. Edit mode: strength ============

  testWidgets('edit mode strength: поля и comment предзаполнены',
      (tester) async {
    final exerciseId = store.exercises.first.id;
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-09-15',
      exerciseId: exerciseId,
      sets: 4,
      reps: 8,
      weight: 60.5,
      targetWeight: 65.0,
      comment: 'прошлый комментарий',
    ));
    final entry = store.workouts.first;

    final future = await openDialog(
      tester,
      entry: entry,
      isEditing: true,
    );

    expect(find.text('Редактировать тренировку'), findsOneWidget);
    expect(find.text('Сохранить'), findsOneWidget);

    expect(readField(tester, 'Подходы'), '4');
    expect(readField(tester, 'Повторения'), '8');
    expect(readField(tester, 'Вес (кг)'), '60.5');
    expect(readField(tester, 'Целевой вес (кг) (опционально)'), '65.0');

    // comment предзаполнен.
    final commentField =
        tester.widget<TextFormField>(find.byType(TextFormField));
    expect(commentField.controller?.text, 'прошлый комментарий');

    // Day dropdown скрыт в edit-режиме.
    expect(find.byType(DropdownButtonFormField<int?>), findsNothing);

    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result, isNotNull);
    expect(result!.isEditing, isTrue);
    expect(result.existingEntryId, entry.id);
    expect(result.existingOrder, entry.order);
    expect(result.sets, 4);
    expect(result.reps, 8);
    expect(result.weight, 60.5);
    expect(result.targetWeight, 65.0);
    expect(result.comment, 'прошлый комментарий');
  });

  // ============ 8. Edit mode: cardio ============

  testWidgets('edit mode cardio: intensity/duration предзаполнены',
      (tester) async {
    final cardioId = await makeCardioExercise('CardioRun');
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-09-20',
      exerciseId: cardioId,
      sets: 0,
      reps: 0,
      weight: 0,
      intensity: 8,
      duration: 30,
      comment: 'утро',
    ));
    final entry = store.workouts.first;

    final future = await openDialog(
      tester,
      entry: entry,
      isEditing: true,
    );

    expect(find.text('Интенсивность (0-10)'), findsWidgets);
    expect(find.text('Длительность (мин)'), findsWidgets);
    expect(readField(tester, 'Интенсивность (0-10)'), '8');
    expect(readField(tester, 'Длительность (мин)'), '30');
    expect(find.text('Подходы'), findsNothing);

    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result!.isCardio, isTrue);
    expect(result.intensity, 8);
    expect(result.duration, 30);
    expect(result.sets, 0);
    expect(result.weight, 0);
  });

  // ============ 9. From day: успешный сценарий ============

  testWidgets('from day: возвращает selectedDay + exercisesFromDay',
      (tester) async {
    await store.addTrainingDay(TrainingDayEntry(
      id: 0,
      name: 'Day1',
      exercises: [
        PlannedExercise(
          id: 0,
          exerciseId: store.exercises[0].id,
          sets: 3,
          reps: 10,
          weight: 50.0,
          position: 1,
        ),
        PlannedExercise(
          id: 0,
          exerciseId: store.exercises[1].id,
          sets: 4,
          reps: 8,
          weight: 60.0,
          position: 2,
        ),
      ],
    ));

    final future = await openDialog(tester);
    await selectDay(tester, store.trainingDays.single.id);

    // Плашка «Будут добавлены упражнения» и список.
    expect(find.text('Будут добавлены упражнения:'), findsOneWidget);
    // Силовые поля скрыты — ветка «из дня» их не показывает.
    expect(find.text('Подходы'), findsNothing);

    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result, isNotNull);
    expect(result!.isFromDay, isTrue);
    expect(result.selectedDay, isNotNull);
    expect(result.selectedDay!.name, 'Day1');
    expect(result.exercisesFromDay, hasLength(2));
    // В ветке «из дня» все поля ветки «упражнение» игнорируются.
    expect(result.exerciseId, 0);
    expect(result.sets, 0);
    expect(result.weight, 0);
    expect(result.isCardio, isFalse);
    expect(result.comment, '');
  });

  testWidgets(
      'from day: упражнения упорядочены по position, а не по порядку в массиве',
      (tester) async {
    final firstEx = store.exercises[0].id;
    final secondEx = store.exercises[1].id;
    // Как после импорта: строки файла легли в массив не по position.
    await store.addTrainingDay(TrainingDayEntry(
      id: 0,
      name: 'Импортированный день',
      exercises: [
        PlannedExercise(
          id: 0,
          exerciseId: secondEx,
          sets: 4,
          reps: 8,
          weight: 60.0,
          position: 2,
        ),
        PlannedExercise(
          id: 0,
          exerciseId: firstEx,
          sets: 3,
          reps: 10,
          weight: 50.0,
          position: 1,
        ),
      ],
    ));

    final future = await openDialog(tester);
    await selectDay(tester, store.trainingDays.single.id);
    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(
      result!.exercisesFromDay!.map((e) => e.exerciseId).toList(),
      [firstEx, secondEx],
    );
  });

  // ============ 10. From day: пустой день → saveError ============

  testWidgets('from day: пустой день → «В выбранном дне нет упражнений»',
      (tester) async {
    await store.addTrainingDay(TrainingDayEntry(
      id: 0,
      name: 'EmptyDay',
      exercises: [],
    ));

    final future = await openDialog(tester);
    await selectDay(tester, store.trainingDays.single.id);

    expect(find.text('Будут добавлены упражнения:'), findsOneWidget);
    // Подсказка о пустом дне.
    expect(find.textContaining('В этом дне пока нет упражнений'),
        findsOneWidget);

    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    // Диалог не закрылся, показан DialogErrorBanner.
    expect(find.text('Новая тренировка'), findsOneWidget);
    expect(find.text('В выбранном дне нет упражнений'), findsOneWidget);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(await future, isNull);
  });

  testWidgets('все упражнения из store доступны в sheet поиска',
      (tester) async {
    await makeCardioExercise('CardioRun');

    final future = await openDialog(tester);

    final exerciseField = find.byWidgetPredicate(
      (w) => w is InputDecorator && w.decoration.labelText == 'Упражнение',
    );
    expect(exerciseField, findsOneWidget);
    await tester.tap(exerciseField);
    await tester.pumpAndSettle();

    final searchField = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(TextField),
    );
    expect(searchField, findsOneWidget);

    // 1. Упражнение в конце списка.
    await tester.enterText(searchField, 'CardioRun');
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ListTile),
        matching: find.text('CardioRun'),
      ),
      findsOneWidget,
    );

    // 2. Первое упражнение из store (дефолтные).
    final firstExerciseName = store.exercises.first.name;
    await tester.enterText(searchField, firstExerciseName);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ListTile),
        matching: find.text(firstExerciseName),
      ),
      findsOneWidget,
    );

    // Закрываем sheet.
    await tester.tap(find.descendant(
      of: find.byType(BottomSheet),
      matching: find.widgetWithText(TextButton, 'Отмена'),
    ));
    await tester.pumpAndSettle();

    // Закрываем диалог.
    await tester.tap(find.widgetWithText(TextButton, 'Отмена'));
    await tester.pumpAndSettle();

    expect(await future, isNull);
  });
 
  // ============ 11. Strength: запятая как десятичный разделитель ============

  testWidgets('strength: вес и целевой вес с запятой парсятся',
      (tester) async {
    final exerciseId = store.exercises.first.id;

    final future = await openDialog(tester);
    await selectExercise(tester, exerciseId);

    // Русская локаль на мобильной клавиатуре даёт запятую —
    // без tryParseDecimal диалог показал бы «Введите вес».
    await enterNumber(tester, 'Вес (кг)', '42,5');
    await enterNumber(
        tester, 'Целевой вес (кг) (опционально)', '50,5');

    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result, isNotNull);
    expect(result!.weight, 42.5);
    expect(result.targetWeight, 50.5);
  });

  // ============ 12. Мультивыбор дат ============

  PickDate queuePicker(List<DateTime> dates) {
    var index = 0;
    return (context, initial) async {
      if (index >= dates.length) return null;
      return dates[index++];
    };
  }

  Future<void> addDateTap(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('workoutEntryDialog_addDate')));
    await tester.pumpAndSettle();
  }

  Future<void> fillStrengthAndSave(WidgetTester tester) async {
    await selectExercise(tester, store.exercises.first.id);
    await enterNumber(tester, 'Вес (кг)', '40');
    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();
  }

  testWidgets('allowMultiDate=false: кнопки «Ещё дата» и чипов нет',
      (tester) async {
    final future = await openDialog(
      tester,
      initialDate: DateTime(2026, 12, 1),
    );
    expect(find.byKey(const Key('workoutEntryDialog_addDate')), findsNothing);

    await fillStrengthAndSave(tester);
    final result = await future;
    expect(result!.selectedDates, ['2026-12-01']);
  });

  testWidgets('две доп. даты: чипы, сортировка, selectedDates', (tester) async {
    final future = await openDialog(
      tester,
      allowMultiDate: true,
      initialDate: DateTime(2026, 12, 1),
      pickDate: queuePicker([
        DateTime(2026, 12, 10),
        DateTime(2026, 12, 5),
      ]),
    );

    await addDateTap(tester);
    await addDateTap(tester);

    expect(
      find.byKey(const ValueKey('workoutEntryDialog_dateChip|2026-12-10')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('workoutEntryDialog_dateChip|2026-12-05')),
      findsOneWidget,
    );

    await fillStrengthAndSave(tester);
    final result = await future;
    expect(
      result!.selectedDates,
      ['2026-12-01', '2026-12-05', '2026-12-10'],
    );
  });

  testWidgets('чип удаляется; дубликат даты не добавляется', (tester) async {
    await openDialog(
      tester,
      allowMultiDate: true,
      initialDate: DateTime(2026, 12, 1),
      pickDate: queuePicker([
        DateTime(2026, 12, 10),
        DateTime(2026, 12, 1), // дубликат первой даты
      ]),
    );

    await addDateTap(tester);
    final chipFinder =
        find.byKey(const ValueKey('workoutEntryDialog_dateChip|2026-12-10'));
    expect(chipFinder, findsOneWidget);

    final chip = tester.widget<InputChip>(chipFinder);
    chip.onDeleted!();
    await tester.pumpAndSettle();
    expect(chipFinder, findsNothing);

    await addDateTap(tester); // вернул 2026-12-01 — уже есть
    expect(find.byType(InputChip), findsNothing);
  });

  testWidgets('edit: мультивыбор игнорируется, дата одна', (tester) async {
    final id = await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-12-03',
      exerciseId: store.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 40,
    ));
    final entry = store.workouts.firstWhere((w) => w.id == id);

    final future = await openDialog(
      tester,
      entry: entry,
      isEditing: true,
      allowMultiDate: true,
    );
    expect(find.byKey(const Key('workoutEntryDialog_addDate')), findsNothing);

    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    final result = await future;
    expect(result!.selectedDates, ['2026-12-03']);
  });

  testWidgets('«из дня» + две даты: isFromDay и две даты', (tester) async {
    final dayId = await store.addTrainingDay(TrainingDayEntry(
      id: 0,
      profileId: store.currentProfileId,
      name: 'День A',
      exercises: [
        PlannedExercise(
          id: 0,
          exerciseId: store.exercises[0].id,
          sets: 3,
          reps: 10,
          weight: 20,
        ),
        PlannedExercise(
          id: 0,
          exerciseId: store.exercises[1].id,
          sets: 3,
          reps: 8,
          weight: 25,
        ),
      ],
    ));

    final future = await openDialog(
      tester,
      allowMultiDate: true,
      initialDate: DateTime(2026, 12, 1),
      pickDate: queuePicker([DateTime(2026, 12, 10)]),
    );
    await selectDay(tester, dayId);
    await addDateTap(tester);
    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result!.isFromDay, isTrue);
    expect(result.selectedDates, ['2026-12-01', '2026-12-10']);
  });

  testWidgets('initialDate становится первой датой', (tester) async {
    final future = await openDialog(
      tester,
      allowMultiDate: true,
      initialDate: DateTime(2026, 11, 20),
    );
    expect(find.text('2026-11-20'), findsOneWidget);

    await fillStrengthAndSave(tester);
    final result = await future;
    expect(result!.selectedDates, ['2026-11-20']);
  });
}