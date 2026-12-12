import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';

import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';
import 'package:drblackfit/utils/exchange/data_exporter.dart';
import 'package:drblackfit/utils/exchange/data_importer.dart';
import 'package:drblackfit/utils/exchange/export_format.dart';
import 'package:drblackfit/utils/exchange/import_result.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/sheet_registry.dart';
import 'package:drblackfit/utils/exchange/xlsx_reader.dart';
import 'package:drblackfit/utils/exchange/xlsx_writer.dart';
import 'package:drblackfit/utils/exchange/zip_csv_reader.dart';
import 'package:drblackfit/utils/exchange/zip_csv_writer.dart';

/// Интеграционные сценарии §9.2 плана v3: реальный export → реальная
/// правка payload → реальный import через writer/reader.
///
/// Покрывает:
///  * round-trip ZIP-CSV и XLSX (export → apply → БД не меняется);
///  * правка `weight` / `exercise_id` / `order` / `date` → update по id;
///  * create с `id=0` (новый id) и с `id=42` (сохранение id);
///  * cross-profile коллизия id → failed, БД не тронута;
///  * cardio-мисматч → failed; «все нули» кардио → валидно;
///  * order-коллизия с БД → failed;
///  * пустой тренировочный день round-trip;
///  * идемпотентность (второй apply — no-op).
void main() {
  late Directory tempDir;
  late AppDataStore store;
  late DataExporter exporter;
  late DataImporter importer;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_int_exch_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = true;
    BackupManager.appDocDirProvider = () async => tempDir;
    BackupManager.tempDirProvider = () async => tempDir;
    BackupManager.shareProvider =
        (_) async => ShareResult('', ShareResultStatus.success);

    store = await AppDataStore.createForTesting();
    final registry = SheetRegistry.standard();
    exporter = DataExporter(registry: registry);
    importer = DataImporter(store: store, registry: registry);
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<List<int>> exportZip() =>
      exporter.exportAll(store, ExportFormat.zipCsv);

  Future<List<int>> exportXlsx() =>
      exporter.exportAll(store, ExportFormat.xlsx);

  Future<SheetPayload> readZip(List<int> bytes) =>
      ZipCsvReader().read(bytes);

  Future<SheetPayload> readXlsx(List<int> bytes) =>
      XlsxReader().read(bytes);

  Future<List<int>> writeZip(SheetPayload p) => ZipCsvWriter().write(p);
  Future<List<int>> writeXlsx(SheetPayload p) => XlsxWriter().write(p);

  // ============================================================
  // Round-trip ZIP-CSV
  // ============================================================

  group('round-trip ZIP-CSV', () {
    test('export → apply → БД не меняется (added=0)', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
      ));
      final before = store.workouts.single.toMap();

      final result = await importer.applyImport(
        await exportZip(),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 0);
      expect(result.deleted, 0);
      expect(store.workouts.single.toMap(), before);
    });

    test('правка weight → apply → update по id', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
      ));
      final id = store.workouts.single.id;

      final payload = await readZip(await exportZip());
      payload['workouts']!.single['weight'] = '55,5';

      final result = await importer.applyImport(
        await writeZip(payload),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      expect(result.updated, greaterThan(0));
      final w = store.workouts.single;
      expect(w.id, id);
      expect(w.weight, 55.5);
    });
  });

  // ============================================================
  // Прогресс по подходам: колонки нет, но импорт не стирает
  // ============================================================

  group('прогресс по подходам в exchange', () {
    test('seed 2/3 → export → import → 2/3 сохранён (колонки нет)', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
        completedSets: 2,
      ));
      expect(store.workouts.single.completedSets, 2);

      final payload = await readZip(await exportZip());
      expect(payload['workouts']!.single.containsKey('completed_sets'), isFalse,
          reason: 'решение 6: колонки прогресса в exchange нет');

      final result = await importer.applyImport(
        await writeZip(payload),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      final imported = store.workouts.single;
      expect(imported.isExec, isFalse, reason: 'файл — источник истины');
      expect(imported.completedSets, 2, reason: 'партиал переживает импорт');
    });

    test('XLSX round-trip тоже сохраняет 2/3', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
        completedSets: 2,
      ));

      final result = await importer.applyImport(
        await exportXlsx(),
        ExportFormat.xlsx,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      expect(store.workouts.single.completedSets, 2);
    });
  });

  // ============================================================
  // Round-trip XLSX
  // ============================================================

  group('round-trip XLSX', () {
    test('export → apply → БД не меняется', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
      ));
      final before = store.workouts.single.toMap();

      final result = await importer.applyImport(
        await exportXlsx(),
        ExportFormat.xlsx,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 0);
      expect(store.workouts.single.toMap(), before);
    });

    test('правка weight в XLSX → apply → update', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
      ));
      final id = store.workouts.single.id;

      final payload = await readXlsx(await exportXlsx());
      payload['workouts']!.single['weight'] = '60,5';

      final result = await importer.applyImport(
        await writeXlsx(payload),
        ExportFormat.xlsx,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      final w = store.workouts.single;
      expect(w.id, id);
      expect(w.weight, 60.5);
    });
  });

  // ============================================================
  // Правка exercise_id / order / date → update по id
  // ============================================================

  group('правка exercise_id / order / date', () {
    test('exercise_id изменён → update, не create', () async {
      final ex1 = store.exercises[0];
      final ex2 = store.exercises[1];
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex1.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
      ));
      final id = store.workouts.single.id;

      final payload = await readZip(await exportZip());
      payload['workouts']!.single['exercise_id'] = ex2.id.toString();
      payload['workouts']!.single['exercise'] = ex2.name;

      final result = await importer.applyImport(
        await writeZip(payload),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 0);
      expect(store.workouts, hasLength(1));
      expect(store.workouts.single.id, id);
      expect(store.workouts.single.exerciseId, ex2.id);
    });

    test('order swap двух записей → id сохранены, порядок поменялся',
        () async {
      // `_migrateOldOrdersIfNeeded` после reloadAll нормализует order
      // к 1..N, поэтому «просто поменять на 5» не покажет эффекта.
      // Проверяем осмысленный сценарий — swap двух записей.
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
        comment: 'A',
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 5,
        reps: 5,
        weight: 70,
        order: 2,
        comment: 'B',
      ));
      final idA = store.workouts
          .firstWhere((w) => w.comment == 'A').id;
      final idB = store.workouts
          .firstWhere((w) => w.comment == 'B').id;

      final payload = await readZip(await exportZip());
      for (final row in payload['workouts']!) {
        if (row['id'] == idA.toString()) row['order'] = '2';
        if (row['id'] == idB.toString()) row['order'] = '1';
      }

      final result = await importer.applyImport(
        await writeZip(payload),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      expect(store.workouts, hasLength(2));
      // id сохранены, comment = маркер, order после миграции = swap.
      final a = store.workouts.firstWhere((w) => w.id == idA);
      final b = store.workouts.firstWhere((w) => w.id == idB);
      expect(a.comment, 'A');
      expect(b.comment, 'B');
      expect(a.order, 2);
      expect(b.order, 1);
    });

    test('date изменён → update', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
      ));
      final id = store.workouts.single.id;

      final payload = await readZip(await exportZip());
      payload['workouts']!.single['date'] = '30.10.2026';

      final result = await importer.applyImport(
        await writeZip(payload),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      expect(store.workouts.single.id, id);
      expect(store.workouts.single.date, '2026-10-30');
    });
  });

  // ============================================================
  // create с разными id
  // ============================================================

  group('create: id=0 и id>0', () {
    test('id=0 → create с новым id', () async {
      final beforeIds = store.exercises.map((e) => e.id).toSet();
      final payload = SheetPayload(sections: {
        'exercises': [
          {
            'id': '0',
            'name': 'Новое',
            'category_id': '0',
            'category': '',
          },
        ],
      });
      final result = await importer.applyImport(
        await writeZip(payload),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 1);
      final created = store.exercises.firstWhere((e) => e.name == 'Новое');
      expect(beforeIds.contains(created.id), isFalse);
    });

    test('id=1001 → create с сохранением id', () async {
      final payload = SheetPayload(sections: {
        'exercises': [
          {
            'id': '1001',
            'name': 'С явным id',
            'category_id': '0',
            'category': '',
          },
        ],
      });
      final result = await importer.applyImport(
        await writeZip(payload),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 1);
      final created = store.exercises.firstWhere((e) => e.id == 1001);
      expect(created.name, 'С явным id');
    });
  });

  // ============================================================
  // Валидация: cross-profile, cardio, order
  // ============================================================

  group('валидация: cross-profile / cardio / order', () {
    test('cross-profile коллизия id → failed, БД не тронута', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
      ));
      final profileAWorkoutId = store.workouts.single.id;

      await store.addProfile(ProfileEntry(id: 0, name: 'Second'));
      final second = store.profiles.firstWhere((p) => p.name == 'Second');
      await store.switchProfile(second.id);

      final payload = await readZip(await exportZip());
      payload.putSection('workouts', [
        {
          'id': profileAWorkoutId.toString(),
          'date': '29.10.2026',
          'exercise_id': ex.id.toString(),
          'exercise': '',
          'category': '',
          'sets': '3',
          'reps': '8',
          'weight': '50',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'calories': '0',
          'is_extra': 'false',
          'is_exec': 'false',
          'order': '1',
          'comment': '',
          'profile': 'Second',
        },
      ]);

      final beforeA =
          store.allWorkouts.where((w) => w.profileId != second.id).length;

      final result = await importer.applyImport(
        await writeZip(payload),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.failed);
      expect(
        result.errors.any((e) => e.message.contains('другому профилю')),
        isTrue,
      );
      expect(
        store.allWorkouts.where((w) => w.profileId != second.id).length,
        beforeA,
      );
    });

    test('cardio-мисматч: силовые поля на кардио → failed', () async {
      final cardioCat = await store.addCategory(
        CategoryEntry(id: 0, name: 'Кардио', cardio: 1),
      );
      final cardioEx = await store.addExercise(
        ExerciseEntry(id: 0, name: 'Бег', categoryId: cardioCat),
      );

      final payload = SheetPayload(sections: {
        'workouts': [
          {
            'id': '0',
            'date': '29.10.2026',
            'exercise_id': cardioEx.toString(),
            'exercise': 'Бег',
            'category': 'Кардио',
            'sets': '3',
            'reps': '10',
            'weight': '50',
            'target_weight': '0',
            'intensity': '0',
            'duration': '0',
            'calories': '0',
            'is_extra': 'false',
            'is_exec': 'false',
            'order': '1',
            'comment': '',
            'profile': store.currentProfile!.name,
          },
        ],
      });

      final result = await importer.applyImport(
        await writeZip(payload),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.failed);
      expect(
        result.errors.any((e) => e.message.contains('кардио')),
        isTrue,
      );
    });

    test('cardio всё-по-нулям → валидно', () async {
      final cardioCat = await store.addCategory(
        CategoryEntry(id: 0, name: 'Кардио', cardio: 1),
      );
      final cardioEx = await store.addExercise(
        ExerciseEntry(id: 0, name: 'Бег', categoryId: cardioCat),
      );

      final payload = SheetPayload(sections: {
        'workouts': [
          {
            'id': '0',
            'date': '29.10.2026',
            'exercise_id': cardioEx.toString(),
            'exercise': '',
            'category': '',
            'sets': '0',
            'reps': '0',
            'weight': '0',
            'target_weight': '0',
            'intensity': '5',
            'duration': '30',
            'calories': '0',
            'is_extra': 'false',
            'is_exec': 'false',
            'order': '1',
            'comment': '',
            'profile': store.currentProfile!.name,
          },
        ],
      });

      final result = await importer.applyImport(
        await writeZip(payload),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 1);
    });

    test('order-коллизия с БД → failed', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
      ));

      final payload = SheetPayload(sections: {
        'workouts': [
          {
            'id': '0',
            'date': '29.10.2026',
            'exercise_id': ex.id.toString(),
            'exercise': '',
            'category': '',
            'sets': '3',
            'reps': '8',
            'weight': '50',
            'target_weight': '0',
            'intensity': '0',
            'duration': '0',
            'calories': '0',
            'is_extra': 'false',
            'is_exec': 'false',
            'order': '1',
            'comment': '',
            'profile': store.currentProfile!.name,
          },
        ],
      });

      final result = await importer.applyImport(
        await writeZip(payload),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.failed);
      expect(
        result.errors.any((e) => e.message.contains('order=1')),
        isTrue,
      );
    });
  });

  // ============================================================
  // Тренировочные дни
  // ============================================================

  group('тренировочные дни round-trip', () {
    test('пустой день', () async {
      await store.addTrainingDay(TrainingDayEntry(
        id: 0,
        name: 'Empty',
        exercises: const [],
      ));

      final result = await importer.applyImport(
        await exportZip(),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      expect(store.trainingDays, hasLength(1));
      expect(store.trainingDays.single.name, 'Empty');
      expect(store.trainingDays.single.exercises, isEmpty);
    });

    test('день с 2 упражнениями', () async {
      final ex1 = store.exercises[0];
      final ex2 = store.exercises[1];
      await store.addTrainingDay(TrainingDayEntry(
        id: 0,
        name: 'Push',
        exercises: [
          PlannedExercise(
            id: 0,
            exerciseId: ex1.id,
            sets: 3,
            reps: 8,
            weight: 50,
            position: 1,
          ),
          PlannedExercise(
            id: 0,
            exerciseId: ex2.id,
            sets: 3,
            reps: 10,
            weight: 30,
            position: 2,
          ),
        ],
      ));

      final result = await importer.applyImport(
        await exportZip(),
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      expect(store.trainingDays, hasLength(1));
      expect(store.trainingDays.single.name, 'Push');
      expect(store.trainingDays.single.exercises, hasLength(2));
      expect(store.trainingDays.single.exercises[0].exerciseId, ex1.id);
      expect(store.trainingDays.single.exercises[1].exerciseId, ex2.id);
    });
  });

  // ============================================================
  // Идемпотентность
  // ============================================================

  group('идемпотентность', () {
    test('двойной apply одного файла → второй — no-op', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
      ));
      final bytes = await exportZip();

      final r1 = await importer.applyImport(
        bytes, ExportFormat.zipCsv, deleteMissing: false,
      );
      expect(r1.outcome, ImportOutcome.success);
      expect(r1.added, 0);

      final r2 = await importer.applyImport(
        bytes, ExportFormat.zipCsv, deleteMissing: false,
      );
      expect(r2.outcome, ImportOutcome.success);
      expect(r2.added, 0);
      expect(r2.deleted, 0);
    });
  });
}