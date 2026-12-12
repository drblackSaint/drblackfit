import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_all_xxx_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> seedTwoProfiles() async {
    final ex = store.exercises.first;
    // Профиль 1 (Основной): 1 workout, 1 measurement, 1 day, 1 settings.
    await store.addWorkout(WorkoutEntry(
      id: 0, date: '2026-10-29', exerciseId: ex.id,
      sets: 3, reps: 8, weight: 50,
    ));
    await store.addMeasurement(MeasurementEntry(
      id: 0, categoryId: store.measurementCategories.first.id,
      value: 80.0, date: '2026-10-29',
    ));
    await store.addTrainingDay(TrainingDayEntry(
      id: 0, name: 'Day1', exercises: const [],
    ));
    await store.patchSettings(const SettingsPatch(age: 30));

    // Второй профиль.
    await store.addProfile(ProfileEntry(id: 0, name: 'Second'));
    final second = store.profiles.firstWhere((p) => p.name == 'Second');
    await store.switchProfile(second.id);

    await store.addWorkout(WorkoutEntry(
      id: 0, date: '2026-10-30', exerciseId: ex.id,
      sets: 4, reps: 6, weight: 60,
    ));
    await store.addMeasurement(MeasurementEntry(
      id: 0, categoryId: store.measurementCategories.first.id,
      value: 81.0, date: '2026-10-30',
    ));
    await store.addTrainingDay(TrainingDayEntry(
      id: 0, name: 'Day2', exercises: const [],
    ));
    await store.patchSettings(const SettingsPatch(age: 40));
  }

  test('allWorkouts содержит записи обоих профилей', () async {
    await seedTwoProfiles();
    expect(store.allWorkouts, hasLength(2));
    expect(store.workouts, hasLength(1)); // только активный (Second)
  });

  test('allMeasurements содержит измерения обоих профилей', () async {
    await seedTwoProfiles();
    expect(store.allMeasurements, hasLength(2));
    expect(store.measurements, hasLength(1));
  });

  test('allTrainingDays содержит дни обоих профилей', () async {
    await seedTwoProfiles();
    expect(store.allTrainingDays, hasLength(2));
    expect(store.trainingDays, hasLength(1));
  });

  test('allSettings содержит настройки обоих профилей', () async {
    await seedTwoProfiles();
    expect(store.allSettings, hasLength(2));
    expect(store.settings, isNotNull); // активный (Second)
    expect(store.settings!.age, 40);
  });

  test('allXxx геттеры возвращают unmodifiable', () async {
    await seedTwoProfiles();
    expect(
      () => store.allWorkouts.clear(),
      throwsUnsupportedError,
    );
    expect(
      () => store.allMeasurements.clear(),
      throwsUnsupportedError,
    );
    expect(
      () => store.allTrainingDays.clear(),
      throwsUnsupportedError,
    );
    expect(
      () => store.allSettings.clear(),
      throwsUnsupportedError,
    );
  });

  test('пустое хранилище: все геттеры пусты', () async {
    expect(store.allWorkouts, isEmpty);
    expect(store.allMeasurements, isEmpty);
    expect(store.allTrainingDays, isEmpty);
    expect(store.allSettings, isEmpty);
  });
}