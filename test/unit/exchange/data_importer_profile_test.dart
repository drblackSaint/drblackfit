import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/exchange/data_exporter.dart';
import 'package:drblackfit/utils/exchange/data_importer.dart';
import 'package:drblackfit/utils/exchange/export_format.dart';
import 'package:drblackfit/utils/exchange/import_result.dart';
import 'package:drblackfit/utils/exchange/sheet_registry.dart';
import 'package:drblackfit/utils/backup_manager.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;
  late DataExporter exporter;
  late DataImporter importer;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_profile_import_');
    DataManager.directoryProvider = () async => tempDir;
    // applyImport делает backup-first. Для этого:
    //   1. BackupManager должен читать/писать в tempDir (appDocDirProvider);
    //   2. На диске должны быть файлы (persistChanges = true в этом тесте),
    //      иначе createPreImportBackup вернёт null → backupFailed.
    DataManager.persistChanges = true;
    BackupManager.appDocDirProvider = () async => tempDir;
    BackupManager.tempDirProvider = () async => tempDir;
    store = await AppDataStore.createForTesting();
    final registry = SheetRegistry.standard();
    exporter = DataExporter(registry: registry);
    importer = DataImporter(store: store, registry: registry);
  });

  tearDown(() async {
    DataManager.persistChanges = false;
    BackupManager.reset();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('импорт на профиле B: запись остаётся в B, не уезжает в A',
      () async {
    // 1. Профилей два: «Основной» (создаётся в _populateIfNeeded)
    // и «B» (создаём мы). Активный — «Основной».
    final aProfileId = store.currentProfileId;
    final bProfileId = await store.addProfile(
      ProfileEntry(id: 0, name: 'B'),
    );

    // 2. Переключаемся на B, добавляем туда запись журнала.
    await store.switchProfile(bProfileId);
    final ex = store.exercises.first;
    await store.addWorkout(WorkoutEntry(
      id: 0,
      profileId: -1, // addWorkout подставит текущий (B)
      date: '2026-10-29',
      exerciseId: ex.id,
      sets: 3,
      reps: 8,
      weight: 50,
      order: 1,
    ));
    final workoutId = store.workouts.single.id;

    // 3. Экспорт из B (XLSX — как в ручном сценарии пользователя).
    final bytes = await exporter.exportAll(store, ExportFormat.xlsx);

    // 4. Импорт обратно на B. Без правок fromRow (profileId: -1)
    // запись уедет в A через _migrateProfilesIfNeeded при reloadAll.
    final result = await importer.applyImport(
      bytes,
      ExportFormat.xlsx,
      deleteMissing: false,
    );
    expect(
      result.outcome,
      ImportOutcome.success,
      reason: 'applyImport вернул failed. errors:\n'
          '${result.errors.map((e) => '$e').join('\n')}\n'
          'warnings:\n'
          '${result.warnings.map((e) => '$e').join('\n')}',
    );

    // 5. Запись осталась в B.
    final w = store.allWorkouts.firstWhere((w) => w.id == workoutId);
    expect(
      w.profileId,
      bProfileId,
      reason: 'импорт не должен менять владельца записи',
    );
    expect(w.profileId, isNot(aProfileId));

    // И в фильтрованном списке активного профиля B она видна.
    expect(store.workouts.map((w) => w.id), contains(workoutId));
  });
}