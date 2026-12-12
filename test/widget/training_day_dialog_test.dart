import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/dialogs/training_day_dialog.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

/// Тесты для диалогов `_AddExerciseDialog` / `_EditExerciseDialog`
/// (файл `training_day_dialog.dart`).
///
/// До этого файла у диалогов не было тестов вообще — только у экрана
/// `TrainingDayTable`. Фокус — парсинг чисел: `double.tryParse` без
/// `tryParseDecimal` ломал ввод с запятой (русская локаль).
void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    DataManager.persistChanges = false;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_tdd_');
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

  Future<BuildContext> pumpHost(WidgetTester tester) async {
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
    return ctx;
  }

  Map<int, String> idToName() =>
      {for (var e in store.exercises) e.id: e.name};

  Future<void> enterByLabel(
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

  // ============ _AddExerciseDialog ============

  testWidgets('add: вес и целевой вес с запятой парсятся',
      (tester) async {
    final ctx = await pumpHost(tester);

    final future = showAddExerciseDialog(
      context: ctx,
      exerciseIdToName: idToName(),
      exerciseIsCardio: store.exerciseIsCardioMap,
    );
    await tester.pumpAndSettle();

    // Дефолтное упражнение уже выбрано (первое в справочнике).
    // sets/reps подставлены из settings (3/12), weight пуст.
    await enterByLabel(tester, 'Вес (кг)', '42,5');
    await enterByLabel(
        tester, 'Целевой вес (кг) (опционально)', '50,5');

    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result, isNotNull);
    expect(result!.weight, 42.5);
    expect(result.targetWeight, 50.5);
    expect(result.sets, 3);
    expect(result.reps, 12);
  });

  testWidgets('add: точка как разделитель тоже работает',
      (tester) async {
    final ctx = await pumpHost(tester);

    final future = showAddExerciseDialog(
      context: ctx,
      exerciseIdToName: idToName(),
      exerciseIsCardio: store.exerciseIsCardioMap,
    );
    await tester.pumpAndSettle();

    await enterByLabel(tester, 'Вес (кг)', '42.5');

    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result!.weight, 42.5);
  });

  testWidgets('add: невалидный вес → ошибка, диалог не закрывается',
      (tester) async {
    final ctx = await pumpHost(tester);

    // ignore: unawaited_futures
    showAddExerciseDialog(
      context: ctx,
      exerciseIdToName: idToName(),
      exerciseIsCardio: store.exerciseIsCardioMap,
    );
    await tester.pumpAndSettle();

    // «50,,5» → tryParseDecimal вернёт null → ошибка «Введите вес».
    await enterByLabel(tester, 'Вес (кг)', '50,,5');

    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    expect(find.text('Добавить упражнение'), findsOneWidget);
    expect(find.text('Введите вес'), findsOneWidget);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
  });

  // ============ _EditExerciseDialog ============

  testWidgets('edit: вес с запятой парсится', (tester) async {
    final exercise = PlannedExercise(
      id: 0,
      exerciseId: store.exercises.first.id,
      sets: 3,
      reps: 12,
      weight: 42.5,
      position: 1,
      targetWeight: 50.0,
    );

    final ctx = await pumpHost(tester);

    final future = showEditExerciseDialog(
      context: ctx,
      exercise: exercise,
      isCardio: false,
      exerciseIdToName: idToName(),
      exerciseIsCardio: store.exerciseIsCardioMap,
    );
    await tester.pumpAndSettle();

    // Перезаписываем предзаполненные значения на ввод с запятой.
    await enterByLabel(tester, 'Вес (кг)', '55,5');
    await enterByLabel(
        tester, 'Целевой вес (кг) (опционально)', '60,5');

    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result, isNotNull);
    expect(result!.weight, 55.5);
    expect(result.targetWeight, 60.5);
    expect(result.position, 1);
  });
}