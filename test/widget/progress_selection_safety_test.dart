import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/widgets/progress_chart_screen.dart';
import 'package:drblackfit/widgets/progress_measurement_screen.dart';

/// Живучесть выбора на экранах прогресса: удалённая запись не должна
/// ронять `firstWhere`/`Legend` и не должна оставлять мёртвый выбор.
///
/// Сценарий руками не воспроизводится (с экрана прогресса нет перехода
/// к удалению), поэтому это единственное покрытие § 10 п.10 плана
/// `plans/needImpl/id-lookup-and-selection-safety.md`.
void main() {
  late Directory tempDir;
  late Future<Directory> Function() originalDirectoryProvider;
  late AppDataStore store;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    originalDirectoryProvider = DataManager.directoryProvider;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_progress_sel_');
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

  Widget wrap(Widget child) => ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: MaterialApp(home: child),
      );

  /// `pumpAndSettle` зависает, пока крутится `CircularProgressIndicator`
  /// (анимация бесконечна). Ждём исчезновения спиннера серией `pump`-ов.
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

  testWidgets(
      'прогресс измерений: удаление выбранной категории не роняет легенду',
      (tester) async {
    final catA = store.measurementCategories[0];
    final catB = store.measurementCategories[1];
    await store.addMeasurement(MeasurementEntry(
      id: 0,
      categoryId: catA.id,
      value: 80.0,
      date: '2026-10-01',
    ));
    await store.addMeasurement(MeasurementEntry(
      id: 0,
      categoryId: catB.id,
      value: 90.0,
      date: '2026-10-01',
    ));

    await tester.pumpWidget(wrap(const ProgressMeasurementScreen()));
    await settleLoading(tester);

    // Две выбранные категории → две непустые линии → легенда строится
    // (при пустых `_chartLines` легенды нет вовсе).
    await tester.tap(find.text(catA.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text(catB.name));
    await tester.pumpAndSettle();

    // Чипс + строка легенды у каждой.
    expect(find.text(catA.name), findsNWidgets(2),
        reason: 'sanity: легенда построена для двух категорий');
    expect(find.text(catB.name), findsNWidgets(2));

    await store.deleteMeasurementCategory(catA.id);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.measurements, hasLength(1),
        reason: 'sanity: каскад удалил измерение категории A');
    expect(find.text(catA.name), findsNothing,
        reason: 'удалённой категории нет ни в чипсах, ни в легенде');
    expect(find.text(catB.name), findsNWidgets(2),
        reason: 'вторая категория осталась и в чипсах, и в легенде');
  });

  testWidgets(
      'прогресс упражнений: удаление выбранного упражнения сбрасывает '
      'dropdown на «Все упражнения»', (tester) async {
    final categoryId = await store.addCategory(
      CategoryEntry(id: 0, name: 'Кат-P'),
    );
    // Имя в начале алфавита: открытый DropdownButton — виртуализированный
    // список, пункты за viewport не построены (см. `08-testing.md`).
    final exerciseId = await store.addExercise(ExerciseEntry(
      id: 0,
      name: 'Ааа',
      categoryId: categoryId,
    ));
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-10-01',
      exerciseId: exerciseId,
      sets: 3,
      reps: 10,
      weight: 50.0,
      isExec: true,
      order: 1,
    ));

    await tester.pumpWidget(wrap(const ProgressChartScreen()));
    await settleLoading(tester);

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ааа').last);
    await settleLoading(tester);

    var dropdown = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(dropdown.value, 'Ааа', reason: 'sanity: упражнение выбрано');

    await store.deleteExercise(exerciseId);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.exercises.any((e) => e.id == exerciseId), isFalse,
        reason: 'sanity: упражнение удалено');
    dropdown = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(dropdown.value, 'Все упражнения',
        reason: 'выбор сброшен, мёртвого id в dropdown нет');
  });
}
