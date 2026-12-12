import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/day_category_entry.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/measurement_category_entry.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

/// IT-3 плана `plans/needImpl/id-lookup-and-selection-safety.md`:
/// интеграционное покрытие четырёх `update*`-методов справочников на
/// **реальных файлах**: после `reloadAll` и «рестарта» (новый store на
/// том же каталоге) новые поля persisted, а FK не потеряны.
///
/// Unit-тесты A–D (`app_data_store_test.dart`, группа
/// `update reference tables`) проверяют мутацию и запись файла, но не
/// перезагрузку и не целостность FK — этот файл закрывает именно это.
void main() {
  late Directory tempDir;
  late Future<Directory> Function() originalDirectoryProvider;
  late AppDataStore store;

  // id, которые понадобятся проверкам.
  late int firstCategoryId;
  late int secondCategoryId;
  late int exerciseId;
  late int dayCategoryId;
  late int trainingDayId;
  late int measurementCategoryId;
  late int measurementId;
  late int workoutId;

  setUp(() async {
    DataManager.persistChanges = true;
    DataManager.saveDataCallCount = 0;
    originalDirectoryProvider = DataManager.directoryProvider;

    tempDir = await Directory.systemTemp.createTemp('drblackfit_it_refs_');
    DataManager.directoryProvider = () async => tempDir;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.directoryProvider = originalDirectoryProvider;
    DataManager.persistChanges = true;
    DataManager.saveDataCallCount = 0;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// Проверки persisted-состояния для [s] — одни и те же после
  /// `reloadAll` и после «рестарта», чтобы не дублировать ожидания.
  void expectPersisted(AppDataStore s) {
    // ── Справочники: новые значения ──
    expect(
      s.categories.firstWhere((c) => c.id == firstCategoryId).name,
      'Спина-2',
    );
    expect(
      s.dayCategories.firstWhere((c) => c.id == dayCategoryId).name,
      'Дни A2',
    );
    final measurementCategory =
        s.measurementCategories.firstWhere((c) => c.id == measurementCategoryId);
    expect(measurementCategory.name, 'Замер B2');
    expect(measurementCategory.targetValue, 90.0);

    // ── FK: упражнение → категория (перенос) ──
    final exercise = s.exercises.firstWhere((e) => e.id == exerciseId);
    expect(exercise.name, 'Пулловер (новый)');
    expect(exercise.categoryId, secondCategoryId,
        reason: 'упражнение перенесено во вторую категорию');

    // ── FK: тренировочный день → категория дня ──
    final day = s.trainingDays.firstWhere((d) => d.id == trainingDayId);
    expect(day.categoryId, dayCategoryId);
    expect(day.exercises.single.exerciseId, exerciseId,
        reason: 'план дня ссылается на то же упражнение');

    // ── FK: измерение → категория измерений ──
    expect(
      s.measurements.firstWhere((m) => m.id == measurementId).categoryId,
      measurementCategoryId,
    );

    // ── FK: журнал → упражнение; id не изменился и резолвится ──
    final workout = s.workouts.firstWhere((w) => w.id == workoutId);
    expect(workout.exerciseId, exerciseId);
    expect(
      s.exercises.firstWhere((e) => e.id == workout.exerciseId).name,
      'Пулловер (новый)',
      reason: 'журнал показывает переименованное упражнение',
    );
  }

  test('update* справочников переживают reloadAll и рестарт, FK целы',
      () async {
    // ── Seed ──
    firstCategoryId = await store.addCategory(
      CategoryEntry(id: 0, name: 'Спина-1'),
    );
    secondCategoryId = await store.addCategory(
      CategoryEntry(id: 0, name: 'Кат-2'),
    );
    exerciseId = await store.addExercise(ExerciseEntry(
      id: 0,
      name: 'Пулловер (старый)',
      categoryId: firstCategoryId,
    ));
    dayCategoryId = await store.addDayCategory(
      DayCategoryEntry(id: 0, name: 'Дни A'),
    );
    trainingDayId = await store.addTrainingDay(TrainingDayEntry(
      id: 0,
      name: 'День 1',
      categoryId: dayCategoryId,
      exercises: [
        PlannedExercise(
          id: 0,
          exerciseId: exerciseId,
          sets: 3,
          reps: 10,
          weight: 40.0,
          position: 1,
        ),
      ],
    ));
    measurementCategoryId = await store.addMeasurementCategory(
      MeasurementCategoryEntry(id: 0, name: 'Замер A', targetValue: 0.0),
    );
    measurementId = await store.addMeasurement(MeasurementEntry(
      id: 0,
      categoryId: measurementCategoryId,
      value: 85.0,
      date: '2026-10-01',
    ));
    workoutId = await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-10-01',
      exerciseId: exerciseId,
      sets: 3,
      reps: 10,
      weight: 40.0,
      order: 1,
    ));

    // ── Правки через публичный API store ──
    // У справочников нет `copyWith` — пересборка конструктором легальна
    // (`03-data-model.md § Неизменяемость и copyWith`).
    await store.updateCategory(
      firstCategoryId,
      CategoryEntry(id: firstCategoryId, name: 'Спина-2', cardio: 0),
    );
    final oldExercise =
        store.exercises.firstWhere((e) => e.id == exerciseId);
    await store.updateExercise(
      exerciseId,
      oldExercise.copyWith(
        name: 'Пулловер (новый)',
        categoryId: secondCategoryId,
      ),
    );
    await store.updateDayCategory(
      dayCategoryId,
      DayCategoryEntry(id: dayCategoryId, name: 'Дни A2'),
    );
    await store.updateMeasurementCategory(
      measurementCategoryId,
      MeasurementCategoryEntry(
        id: measurementCategoryId,
        name: 'Замер B2',
        targetValue: 90.0,
      ),
    );

    // ── 1. Перечитывание с диска ──
    await store.reloadAll();
    expectPersisted(store);

    // ── 2. «Рестарт»: новый store на том же каталоге ──
    final restarted = await AppDataStore.createForTesting();
    expectPersisted(restarted);

    // Справочники действительно содержат обновлённые записи, а не
    // старые копии рядом с новыми.
    expect(
      restarted.categories.where((c) => c.id == firstCategoryId),
      hasLength(1),
    );
    expect(
      restarted.exercises.where((e) => e.id == exerciseId),
      hasLength(1),
    );
  });
}
