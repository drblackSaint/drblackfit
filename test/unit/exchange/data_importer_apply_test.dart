import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';

import 'package:drblackfit/data/data_manager.dart';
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
import 'package:drblackfit/utils/exchange/zip_csv_writer.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;
  late DataExporter exporter;
  late DataImporter importer;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_apply_');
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

  Future<List<int>> exportCsv() =>
      exporter.exportAll(store, ExportFormat.zipCsv);

  Future<List<int>> zipFromPayload(SheetPayload payload) =>
      ZipCsvWriter().write(payload);

  Future<void> expectNoBackupYet() async {
    final files = tempDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path
            .split(RegExp(r'[\\/]'))
            .last
            .startsWith('backup_pre_import_'))
        .toList();
    expect(files, isEmpty);
  }

  group('backup-first', () {
    test('валидационные ошибки → failed, backup НЕ создаётся', () async {
      final payload = SheetPayload(sections: {
        'categories': [
          {'id': '0', 'name': '', 'cardio': 'false'},
        ],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.failed);
      expect(result.errors, isNotEmpty);
      await expectNoBackupYet();
    });

    test('backup создаётся ДО применения', () async {
      final bytes = await exportCsv();
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      final backups = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path
              .split(RegExp(r'[\\/]'))
              .last
              .startsWith('backup_pre_import_'))
          .toList();
      expect(backups, hasLength(1));
    });
  });

  group('success: create / update', () {
    test('новая категория → added=1', () async {
      final before = store.categories.length;
      final payload = SheetPayload(sections: {
        'categories': [
          {'id': '0', 'name': 'Новая', 'cardio': 'true'},
        ],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 1);
      expect(result.updated, 0);
      expect(store.categories.length, before + 1);
      expect(
        store.categories.any((c) => c.name == 'Новая' && c.cardio == 1),
        isTrue,
      );
    });

    test('create с явным id → id сохраняется', () async {
      final payload = SheetPayload(sections: {
        'categories': [
          {'id': '1000', 'name': 'WithId', 'cardio': 'false'},
        ],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 1);
      final created = store.categories.firstWhere((c) => c.id == 1000);
      expect(created.name, 'WithId');
    });

    test('update существующей категории → updated=1', () async {
      final existing = store.categories.first;
      final payload = SheetPayload(sections: {
        'categories': [
          {
            'id': existing.id.toString(),
            'name': 'Изменённая',
            'cardio': 'true',
          },
        ],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.updated, 1);
      final updated =
          store.categories.firstWhere((c) => c.id == existing.id);
      expect(updated.name, 'Изменённая');
      expect(updated.cardio, 1);
    });

    test('round-trip: экспорт → apply на том же store → counts = 0 / >0',
        () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-10-29', exerciseId: ex.id,
        sets: 3, reps: 8, weight: 50, order: 1,
      ));

      final bytes = await exportCsv();
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 0,
          reason: 'все id уже в БД — не должно быть create');
      // Справочники и записи журнала — все updated.
      expect(result.updated, greaterThan(0));
      expect(store.workouts, hasLength(1));
    });
  });

  group('isExec обновляется всегда', () {
    test('update isExec false → true применяется', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-10-29', exerciseId: ex.id,
        sets: 3, reps: 8, weight: 50, order: 1, isExec: false,
      ));
      final w = store.workouts.first;

      final payload = SheetPayload(sections: {
        'workouts': [
          {
            'id': w.id.toString(),
            'date': '29.10.2026',
            'exercise_id': ex.id.toString(),
            'exercise': ex.name,
            'category': '',
            'sets': '3',
            'reps': '8',
            'weight': '50',
            'target_weight': '0',
            'intensity': '0',
            'duration': '0',
            'calories': '0',
            'is_extra': 'false',
            'is_exec': 'true',
            'order': '1',
            'comment': '',
            'profile': store.currentProfile!.name,
          },
        ],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(store.workouts.first.isExec, isTrue);
    });
  });

  group('variant C: deleteMissing', () {
    test('off → запись в БД не удаляется', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-10-29', exerciseId: ex.id,
        sets: 3, reps: 8, weight: 50,  order: 1,
      ));

      final payload = SheetPayload(sections: {
        'workouts': <Map<String, String>>[],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.deleted, 0);
      expect(store.workouts, hasLength(1));
    });

    test('on → запись в БД удаляется', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-10-29', exerciseId: ex.id,
        sets: 3, reps: 8, weight: 50,  order: 1,
      ));

      final payload = SheetPayload(sections: {
        'workouts': <Map<String, String>>[],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: true,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.deleted, 1);
      expect(store.workouts, isEmpty);
    });

    test('on, но секции нет в файле → не удаляем', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-10-29', exerciseId: ex.id,
        sets: 3, reps: 8, weight: 50,  order: 1,
      ));

      final payload = SheetPayload(sections: {
        'categories': [
          {'id': '0', 'name': 'X', 'cardio': 'false'},
        ],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: true,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.deleted, 0);
      expect(store.workouts, hasLength(1),
          reason: 'секции workouts нет → не трогаем');
    });

    test('on: пустой trainingdays → удалить все дни', () async {
      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'X', exercises: const [],
      ));
      expect(store.trainingDays, hasLength(1));

      final payload = SheetPayload(sections: {
        'trainingdays': <Map<String, String>>[],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: true,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.deleted, 1);
      expect(store.trainingDays, isEmpty);
    });
  });

  group('trainingdays: пустой день и N строк', () {
    test('пустой день создаётся', () async {
      final payload = SheetPayload(sections: {
        'trainingdays': [
          {
            'day_id': '0',
            'day_name': 'Empty',
            'day_category_id': '0',
            'day_category': '',
            'day_comment': '',
            'position': '0',
            'exercise_id': '0',
            'exercise': '',
            'sets': '0',
            'reps': '0',
            'weight': '0',
            'target_weight': '0',
            'intensity': '0',
            'duration': '0',
            'profile': store.currentProfile!.name,
          },
        ],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 1);
      expect(store.trainingDays, hasLength(1));
      expect(store.trainingDays.first.name, 'Empty');
      expect(store.trainingDays.first.exercises, isEmpty);
    });

    test('2 строки → 1 день с 2 упражнениями', () async {
      final ex1 = store.exercises[0];
      final ex2 = store.exercises[1];
      final payload = SheetPayload(sections: {
        'trainingdays': [
          {
            'day_id': '0',
            'day_name': 'Day',
            'day_category_id': '0',
            'day_category': '',
            'day_comment': '',
            'position': '1',
            'exercise_id': ex1.id.toString(),
            'exercise': '',
            'sets': '3',
            'reps': '8',
            'weight': '50',
            'target_weight': '0',
            'intensity': '0',
            'duration': '0',
            'profile': store.currentProfile!.name,
          },
          {
            'day_id': '0',
            'day_name': 'Day',
            'day_category_id': '0',
            'day_category': '',
            'day_comment': '',
            'position': '2',
            'exercise_id': ex2.id.toString(),
            'exercise': '',
            'sets': '3',
            'reps': '10',
            'weight': '30',
            'target_weight': '0',
            'intensity': '0',
            'duration': '0',
            'profile': store.currentProfile!.name,
          },
        ],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 1);
      expect(store.trainingDays, hasLength(1));
      final day = store.trainingDays.first;
      expect(day.exercises, hasLength(2));
      expect(day.exercises[0].exerciseId, ex1.id);
      expect(day.exercises[1].exerciseId, ex2.id);
    });
  });

  group('measurements: comment null ↔ empty', () {
    test('пустой comment в файле → null в БД', () async {
      final category = store.measurementCategories.first;
      final payload = SheetPayload(sections: {
        'measurements': [
          {
            'id': '0',
            'date': '29.10.2026',
            'measurement_category_id': category.id.toString(),
            'category': category.name,
            'value': '82,5',
            'comment': '',
            'profile': store.currentProfile!.name,
          },
        ],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 1);
      expect(store.measurements, hasLength(1));
      expect(store.measurements.first.comment, isNull);
      expect(store.measurements.first.value, 82.5);
    });
  });

  group('idempotency', () {
    test('двойной apply одного файла → второй — no-op', () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-10-29', exerciseId: ex.id,
        sets: 3, reps: 8, weight: 50, order: 1,
      ));
      final bytes = await exportCsv();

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

  group('new exercise reference', () {
    test('новое упражнение с новой категорией → создаются оба', () async {
      final payload = SheetPayload(sections: {
        'categories': [
          {'id': '100', 'name': 'Новая категория', 'cardio': 'false'},
        ],
        'exercises': [
          {
            'id': '200',
            'name': 'Новое упражнение',
            'category_id': '100',
            'category': 'Новая категория',
          },
        ],
      });
      final bytes = await zipFromPayload(payload);
      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 2);
      final cat = store.categories.firstWhere((c) => c.id == 100);
      final ex = store.exercises.firstWhere((e) => e.id == 200);
      expect(ex.categoryId, cat.id);
    });
  });

  group('applyImport при pending', () {
    test('pending в store → ImportOutcome.pendingRecoveryExists, '
        'backup не создаётся, БД не тронута', () async {
      DataManager.directoryProvider = () async => tempDir;
      await File('${tempDir.path}/workouts.json').writeAsString('not json');
      await File('${tempDir.path}/workouts.json.recovery-pending.json')
          .writeAsString('[{"id":1}]');
      final store = await AppDataStore.createForTesting();

      final importer = DataImporter(
        store: store,
        registry: SheetRegistry.standard(),
      );
      final result = await importer.applyImport(
        const [],
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.pendingRecoveryExists);
      expect(result.errors, hasLength(1));
      expect(result.errors.first.message, contains('pending'));
      // Backup не создан — отказ до _parseAndValidate.
      expect(
        tempDir.listSync().whereType<File>()
            .any((f) => f.path.contains('backup_pre_import_')),
        isFalse,
      );
    });
  });

  group('applyImport при активном карантине', () {
    const badBytes = [0x5B, 0x7B, 0xFF, 0xFE, 0x7D, 0x5D];

    List<File> backups() => tempDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path
            .split(RegExp(r'[\\/]'))
            .last
            .startsWith('backup_pre_import_'))
        .toList();

    test('UTF-8 quarantine → failed с key quarantine, без backup/pending/'
        'изменений main и копии', () async {
      final workouts = File('${tempDir.path}/workouts.json');
      await workouts.writeAsBytes(badBytes);
      final qStore = await AppDataStore.createForTesting();
      expect(qStore.hasAnyPendingRecovery, isFalse);
      expect(qStore.hasAnyUnresolvedQuarantine, isTrue);
      final copies = tempDir.listSync().whereType<File>().where(
            (f) => f.path.split(RegExp(r'[\\/]')).last
                .startsWith('workouts.corrupt-'),
          ).toList();
      expect(copies, hasLength(1));
      final copyBytes = await copies.single.readAsBytes();

      final qImporter = DataImporter(
        store: qStore,
        registry: SheetRegistry.standard(),
      );
      final result = await qImporter.applyImport(
        const [],
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.failed);
      expect(result.errors, hasLength(1));
      expect(result.errors.first.sectionName, 'quarantine');
      expect(result.errors.first.message, contains('неразрешённый карантин'));
      expect(backups(), isEmpty);
      expect(
        await File('${workouts.path}.recovery-pending.json').exists(),
        isFalse,
      );
      expect(await workouts.readAsBytes(), badBytes);
      expect(await copies.single.readAsBytes(), copyBytes);
      expect(copies, hasLength(1));
    });

    test('legacy quarantine → failed, без backup/pending', () async {
      final copy = File(
        '${tempDir.path}/workouts.corrupt-2026-01-01T00-00-00.json',
      );
      await copy.writeAsString('not json');
      final qStore = await AppDataStore.createForTesting();
      expect(qStore.hasAnyPendingRecovery, isFalse);
      expect(qStore.hasAnyUnresolvedQuarantine, isTrue);

      final qImporter = DataImporter(
        store: qStore,
        registry: SheetRegistry.standard(),
      );
      final result = await qImporter.applyImport(
        const [],
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.failed);
      expect(result.errors, hasLength(1));
      expect(result.errors.first.sectionName, 'quarantine');
      expect(result.errors.first.message, contains('неразрешённый карантин'));
      expect(backups(), isEmpty);
      expect(
        await File('${tempDir.path}/workouts.json.recovery-pending.json')
            .exists(),
        isFalse,
      );
      expect(await File('${tempDir.path}/workouts.json').exists(), isFalse);
      expect(await copy.readAsString(), 'not json');
    });
  });

  // ==================== T9: order после apply ====================

  group('T9: order нормализуется миграцией после apply', () {
    test('order=5 у единственной записи → warning, после apply order=1',
        () async {
      final ex = store.exercises.first.id;
      final payload = SheetPayload(sections: {
        'workouts': [
          {
            'id': '0',
            'date': '29.10.2026',
            'exercise_id': ex.toString(),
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
            'order': '5',
            'comment': '',
            'profile': store.currentProfile!.name,
          },
        ],
      });
      final bytes = await zipFromPayload(payload);

      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );

      expect(result.outcome, ImportOutcome.success);
      expect(result.warnings, hasLength(1));
      expect(result.warnings.single.message, contains('не 1…N'));

      final imported = store.workouts.single;
      expect(imported.date, '2026-10-29');
      expect(imported.order, 1,
          reason: '_migrateOldOrdersIfNeeded приводит к 1…N после reloadAll');
    });
  });

  // ==================== Прогресс по подходам при импорте ====================

  group('импорт: прогресс по подходам (§ 3.6 плана)', () {
    Map<String, String> workoutRow({
      required int id,
      required int exerciseId,
      int sets = 3,
      bool isExec = false,
    }) =>
        {
          'id': id.toString(),
          'date': '29.10.2026',
          'exercise_id': exerciseId.toString(),
          'exercise': '',
          'category': '',
          'sets': sets.toString(),
          'reps': '8',
          'weight': '50',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'calories': '0',
          'is_extra': 'false',
          'is_exec': isExec.toString(),
          'order': '1',
          'comment': '',
          'profile': store.currentProfile!.name,
        };

    Future<ImportResult> applyRow(Map<String, String> row) async {
      final bytes = await zipFromPayload(SheetPayload(sections: {
        'workouts': [row],
      }));
      return importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
    }

    Future<WorkoutEntry> seedExisting({
      int sets = 3,
      int completedSets = 0,
      bool isExec = false,
    }) async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-29',
        exerciseId: ex.id,
        sets: sets,
        reps: 8,
        weight: 50,
        order: 1,
        isExec: isExec,
        completedSets: completedSets,
      ));
      return store.workouts.single;
    }

    test('существующая 2/3 + is_exec=false → 2/3 сохранён', () async {
      final w = await seedExisting(completedSets: 2);
      final result = await applyRow(workoutRow(
        id: w.id,
        exerciseId: w.exerciseId,
        isExec: false,
      ));

      expect(result.outcome, ImportOutcome.success);
      final imported = store.workouts.single;
      expect(imported.isExec, isFalse);
      expect(imported.completedSets, 2);
    });

    test('существующая 3/3 + is_exec=false → прогресс 0, isExec=false',
        () async {
      final w = await seedExisting(completedSets: 3, isExec: true);
      final result = await applyRow(workoutRow(
        id: w.id,
        exerciseId: w.exerciseId,
        isExec: false,
      ));

      expect(result.outcome, ImportOutcome.success);
      final imported = store.workouts.single;
      expect(imported.isExec, isFalse);
      expect(imported.completedSets, 0);
    });

    test('новая запись при is_exec=true → completedSets 0', () async {
      final ex = store.exercises.first;
      final result = await applyRow(workoutRow(
        id: 0,
        exerciseId: ex.id,
        isExec: true,
      ));

      expect(result.outcome, ImportOutcome.success);
      expect(result.added, 1);
      final imported = store.workouts.single;
      expect(imported.isExec, isTrue, reason: 'файл — источник истины');
      expect(imported.completedSets, 0);
    });

    test('легаси isExec=true/c=0 + is_exec=true нормализуется в 3/3',
        () async {
      final w = await seedExisting(completedSets: 0, isExec: true);
      final result = await applyRow(workoutRow(
        id: w.id,
        exerciseId: w.exerciseId,
        isExec: true,
      ));

      expect(result.outcome, ImportOutcome.success);
      final imported = store.workouts.single;
      expect(imported.isExec, isTrue);
      expect(imported.completedSets, 3);
    });

    test('isExecChangeCount в preview согласован с apply', () async {
      final w = await seedExisting(completedSets: 0, isExec: true);
      final bytes = await zipFromPayload(SheetPayload(sections: {
        'workouts': [
          workoutRow(id: w.id, exerciseId: w.exerciseId, isExec: false),
        ],
      }));

      final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
      expect(preview.hasErrors, isFalse);
      expect(preview.isExecChangeCount, 1);

      final result = await importer.applyImport(
        bytes,
        ExportFormat.zipCsv,
        deleteMissing: false,
      );
      expect(result.outcome, ImportOutcome.success);
      expect(store.workouts.single.isExec, isFalse,
          reason: 'apply ставит ровно is_exec файла');
    });
  });
}