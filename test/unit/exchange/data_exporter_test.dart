import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/exchange/data_exporter.dart';
import 'package:drblackfit/utils/exchange/export_format.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/sheet_registry.dart';
import 'package:drblackfit/utils/exchange/xlsx_reader.dart';
import 'package:drblackfit/utils/exchange/zip_csv_reader.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;
  late DataExporter exporter;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_export_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
    exporter = DataExporter(registry: SheetRegistry.standard());
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<SheetPayload> exportAndRead(ExportFormat format) async {
    final bytes = await exporter.exportAll(store, format);
    switch (format) {
      case ExportFormat.zipCsv:
        return ZipCsvReader().read(bytes);
      case ExportFormat.xlsx:
        return XlsxReader().read(bytes);
    }
  }

  group('все 8 секций', () {
    test('ZIP-CSV: секции и их имена', () async {
      final payload = await exportAndRead(ExportFormat.zipCsv);
      expect(
        payload.sectionNames.toSet(),
        {
          'categories',
          'day_categories',
          'measurement_categories',
          'exercises',
          'profiles',
          'trainingdays',
          'workouts',
          'measurements',
        },
      );
    });

    test('XLSX: те же 8 листов', () async {
      final payload = await exportAndRead(ExportFormat.xlsx);
      expect(
        payload.sectionNames.toSet(),
        {
          'categories',
          'day_categories',
          'measurement_categories',
          'exercises',
          'profiles',
          'trainingdays',
          'workouts',
          'measurements',
        },
      );
    });
  });

  group('round-trip с реальными данными (ZIP-CSV)', () {
    test('workouts: FK и field-mapping сохраняются', () async {
      final exercise = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: exercise.id,
        sets: 4,
        reps: 8,
        weight: 72.5,
        comment: 'test',
      ));

      final payload = await exportAndRead(ExportFormat.zipCsv);
      final row = payload['workouts']!.single;

      expect(row['date'], '29.10.2026');
      expect(row['exercise_id'], exercise.id.toString());
      expect(row['exercise'], exercise.name);
      expect(row['sets'], '4');
      expect(row['reps'], '8');
      expect(row['weight'], '72,5');
      expect(row['comment'], 'test');
      expect(row['profile'], 'Основной');
    });

    test('measurements: round-trip', () async {
      final category = store.measurementCategories.first;
      await store.addMeasurement(MeasurementEntry(
        id: 0,
        categoryId: category.id,
        value: 82.5,
        date: '2026-10-29',
      ));

      final payload = await exportAndRead(ExportFormat.zipCsv);
      final row = payload['measurements']!.single;
      expect(row['value'], '82,5');
      expect(row['measurement_category_id'], category.id.toString());
      expect(row['category'], category.name);
    });

    test('trainingdays: N строк на день', () async {
      final ex1 = store.exercises[0];
      final ex2 = store.exercises[1];
      await store.addTrainingDay(TrainingDayEntry(
        id: 0,
        name: 'PushDay',
        exercises: [
          PlannedExercise(
            id: 0,
            exerciseId: ex1.id,
            sets: 3,
            reps: 10,
            weight: 50,
            position: 1,
          ),
          PlannedExercise(
            id: 0,
            exerciseId: ex2.id,
            sets: 3,
            reps: 12,
            weight: 30,
            position: 2,
          ),
        ],
      ));

      final payload = await exportAndRead(ExportFormat.zipCsv);
      final rows = payload['trainingdays']!;
      expect(rows, hasLength(2));
      expect(rows.every((r) => r['day_name'] == 'PushDay'), isTrue);
      expect(rows[0]['position'], '1');
      expect(rows[1]['position'], '2');
      expect(rows[0]['exercise_id'], ex1.id.toString());
      expect(rows[1]['exercise_id'], ex2.id.toString());
    });

    test('trainingdays: пустой день → sentinel', () async {
      await store.addTrainingDay(TrainingDayEntry(
        id: 0,
        name: 'EmptyDay',
        exercises: const [],
      ));

      final payload = await exportAndRead(ExportFormat.zipCsv);
      final rows = payload['trainingdays']!;
      expect(rows, hasLength(1));
      final row = rows.first;
      expect(row['day_name'], 'EmptyDay');
      expect(row['position'], '0');
      expect(row['exercise_id'], '0');
      expect(row['exercise'], '');
    });

    test('trainingdays + workouts + measurements: все секции с данными',
        () async {
      final ex = store.exercises.first;
      final cat = store.measurementCategories.first;

      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
      ));
      await store.addMeasurement(MeasurementEntry(
        id: 0,
        categoryId: cat.id,
        value: 82.5,
        date: '2026-10-29',
      ));
      await store.addTrainingDay(TrainingDayEntry(
        id: 0,
        name: 'PushDay',
        exercises: [
          PlannedExercise(
            id: 0,
            exerciseId: ex.id,
            sets: 3,
            reps: 8,
            weight: 50,
            position: 1,
          ),
        ],
      ));

      final payload = await exportAndRead(ExportFormat.zipCsv);
      expect(payload['workouts'], hasLength(1));
      expect(payload['measurements'], hasLength(1));
      expect(payload['trainingdays'], hasLength(1));
    });
  });

  group('XLSX: round-trip с реальными данными', () {
    test('workouts: числа нативные, даты текстом', () async {
      final exercise = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: exercise.id,
        sets: 4,
        reps: 8,
        weight: 72.5,
      ));

      final payload = await exportAndRead(ExportFormat.xlsx);
      final row = payload['workouts']!.single;
      expect(row['date'], '29.10.2026');
      expect(row['sets'], '4');
      expect(row['reps'], '8');
      expect(double.parse(row['weight']!), 72.5);
    });
  });

  group('кастомные данные', () {
    test('только активный профиль в workouts/measurements/trainingdays',
        () async {
      await store.addProfile(ProfileEntry(id: 0, name: 'Second'));
      // После addProfile активный всё ещё «Основной».
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
      ));

      final payload = await exportAndRead(ExportFormat.zipCsv);
      // profiles — только активный
      expect(payload['profiles'], hasLength(1));
      expect(payload['profiles']!.first['name'], 'Основной');
      // workouts — только активного профиля
      expect(payload['workouts'], hasLength(1));
    });
  });
}