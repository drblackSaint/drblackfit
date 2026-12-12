import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/icon_picker.dart';

/// Регресс на «тихие» потери данных: `update*`/`repeat*`/batch-обновления
/// раньше пересобирали запись вручную с дефолтами, и забытое поле молча
/// обнулялось. После перехода на `copyWith` все поля обязаны сохраняться.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_copy_pres_');
    DataManager.directoryProvider = () async => tempDir;

    // Мокаем path_provider для корректной работы icon_picker
    // (как в app_data_store_test.dart).
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        if (methodCall.method == 'getApplicationDocumentsDirectory') {
          return tempDir.path;
        }
        return null;
      },
    );

    await initIconPicker();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );

    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  WorkoutEntry sampleWorkout(int exerciseId) => WorkoutEntry(
        id: 0,
        date: '2026-01-15',
        exerciseId: exerciseId,
        sets: 3,
        reps: 10,
        weight: 50,
        calories: 120,
        isExtra: true,
        order: 1,
        completedSets: 2,
        targetWeight: 55,
        intensity: 7,
        duration: 60,
        comment: 'x',
      );

  test('updateWorkout сохраняет comment/targetWeight/intensity/duration/'
      'calories', () async {
    final store = await AppDataStore.createForTesting();
    final id = await store.addWorkout(sampleWorkout(store.exercises.first.id));

    final before = store.workouts.firstWhere((w) => w.id == id);
    await store.updateWorkout(id, before.copyWith(isExec: true));
    final after = store.workouts.firstWhere((w) => w.id == id);

    expect(after.isExec, isTrue);
    expect(after.comment, 'x');
    expect(after.calories, 120);
    expect(after.targetWeight, 55);
    expect(after.intensity, 7);
    expect(after.duration, 60);
    expect(after.isExtra, isTrue);
    expect(after.sets, 3);
    expect(after.reps, 10);
    expect(after.weight, 50);
    // Прогресс по подходам — тоже поле модели: update не должен его терять.
    expect(after.completedSets, 2);
    expect(after.profileId, store.currentProfileId);
  });

  test('updateWorkout по-прежнему нормализует profileId == -1', () async {
    final store = await AppDataStore.createForTesting();
    final id = await store.addWorkout(sampleWorkout(store.exercises.first.id));

    final before = store.workouts.firstWhere((w) => w.id == id);
    // Запись «без профиля»: так её получил бы Dialog/импорт без profileId.
    final unowned = before.copyWith(profileId: -1, comment: 'y');
    await store.updateWorkout(id, unowned);
    final after = store.workouts.firstWhere((w) => w.id == id);

    expect(after.profileId, store.currentProfileId);
    expect(after.comment, 'y');
    expect(after.targetWeight, 55);
    expect(after.intensity, 7);
    expect(after.duration, 60);
  });

  test('reorder через updateWorkoutsBatch сохраняет остальные поля', () async {
    final store = await AppDataStore.createForTesting();
    final id = await store.addWorkout(sampleWorkout(store.exercises.first.id));
    final before = store.workouts.firstWhere((w) => w.id == id);

    await store.updateWorkoutsBatch({id: before.copyWith(order: 9)});
    final after = store.workouts.firstWhere((w) => w.id == id);

    expect(after.order, 9);
    expect(after.comment, 'x');
    expect(after.calories, 120);
    expect(after.targetWeight, 55);
    expect(after.intensity, 7);
    expect(after.duration, 60);
    expect(after.isExtra, isTrue);
  });

  test('repeatLastWorkout копирует все поля и сбрасывает isExec', () async {
    final store = await AppDataStore.createForTesting();
    final id = await store.addWorkout(
      sampleWorkout(store.exercises.first.id).copyWith(isExec: true),
    );
    final source = store.workouts.firstWhere((w) => w.id == id);

    final added = await store.repeatLastWorkout(
      targetDate: DateTime(2026, 1, 20),
    );
    expect(added, 1);

    final copy = store.workouts
        .firstWhere((w) => w.date == '2026-01-20' && w.exerciseId == source.exerciseId);
    expect(copy.id, isNot(source.id));
    expect(copy.isExec, isFalse);
    expect(copy.comment, 'x');
    expect(copy.calories, 120);
    expect(copy.targetWeight, 55);
    expect(copy.intensity, 7);
    expect(copy.duration, 60);
    expect(copy.isExtra, isTrue);
    // R1 плана: прогресс по подходам в копию не переносится.
    expect(copy.completedSets, 0);
    expect(source.completedSets, 2);
    expect(copy.profileId, store.currentProfileId);
  });

  test('updateMeasurement сохраняет comment и profileId, copyWith(comment: null) '
      'стирает комментарий', () async {
    final store = await AppDataStore.createForTesting();
    final id = await store.addMeasurement(MeasurementEntry(
      id: 0,
      categoryId: store.measurementCategories.first.id,
      value: 80,
      date: '2026-01-15',
      comment: 'утром',
    ));
    final before = store.measurements.firstWhere((m) => m.id == id);
    expect(before.comment, 'утром');
    expect(before.profileId, store.currentProfileId);

    await store.updateMeasurement(id, before.copyWith(value: 81));
    var after = store.measurements.firstWhere((m) => m.id == id);
    expect(after.value, 81);
    expect(after.comment, 'утром');
    expect(after.profileId, store.currentProfileId);

    await store.updateMeasurement(id, after.copyWith(comment: null));
    after = store.measurements.firstWhere((m) => m.id == id);
    expect(after.comment, isNull);
    expect(after.value, 81);
    expect(after.profileId, store.currentProfileId);
  });
}
