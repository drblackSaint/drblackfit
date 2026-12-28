import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/base_entry.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/entity_repository.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/data/storage_recovery_registry.dart';
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';
import 'package:drblackfit/utils/exchange/data_importer.dart';
import 'package:drblackfit/utils/exchange/export_format.dart';
import 'package:drblackfit/utils/exchange/import_result.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/sheet_registry.dart';
import 'package:drblackfit/utils/exchange/zip_csv_writer.dart';

class _ThrowingRepo implements EntityRepository<BaseEntry> {
  _ThrowingRepo(this.delegate, {this.corruptBackups = true});

  final EntityRepository<dynamic> delegate;
  final bool corruptBackups;

  @override
  Future<void> init() => delegate.init();

  @override
  List<BaseEntry> getAllEntries() =>
      delegate.getAllEntries().cast<BaseEntry>().toList();

  @override
  Future<int> addEntry(BaseEntry entry) => throw UnimplementedError();

  @override
  Future<void> insertEntry(BaseEntry entry) => throw UnimplementedError();

  @override
  Future<void> updateEntry(int id, BaseEntry entry) =>
      throw UnimplementedError();

  @override
  Future<void> deleteEntry(int id) => throw UnimplementedError();

  @override
  Future<List<int>> addAll(List<BaseEntry> entries) =>
      throw UnimplementedError();

  @override
  Future<void> insertAll(List<dynamic> entries) async {
    if (corruptBackups) {
      // Порт backup-файлов созданного импортом пула.
      final dir = _dir!;
      final backups = dir
          .listSync()
          .whereType<File>()
          .where(
            (f) => f.path
                .split(RegExp(r'[\\/]'))
                .last
                .startsWith('backup_pre_import_'),
          )
          .toList();
      for (final f in backups) {
        await f.writeAsString('broken', flush: true);
      }
    }
    throw StateError('injected apply failure');
  }

  @override
  Future<void> updateAll(Map<int, dynamic> entries) =>
      throw UnimplementedError();

  @override
  Future<void> deleteAll(List<int> ids) => throw UnimplementedError();
}

Directory? _dir;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory tempDir2;
  late Future<Directory> Function() originalProvider;

  setUp(() async {
    originalProvider = DataManager.directoryProvider;
    StorageRecoveryRegistry.resetForTests();
    BackupManager.reset();
    AppDataStore.debugHook = null;
    DataManager.persistChanges = true;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_guard_');
    tempDir2 = await Directory.systemTemp.createTemp('drblackfit_guard2_');
    DataManager.directoryProvider = () async => tempDir;
    BackupManager.appDocDirProvider = () async => tempDir;
    BackupManager.tempDirProvider = () async => tempDir2;
    BackupManager.shareProvider = (_) async =>
        throw StateError('share must not be called');
  });

  tearDown(() async {
    BackupManager.reset();
    AppDataStore.debugHook = null;
    DataManager.directoryProvider = originalProvider;
    StorageRecoveryRegistry.resetForTests();
    _dir = null;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
    if (await tempDir2.exists()) await tempDir2.delete(recursive: true);
  });

  test('backup() при cache-барьере: строка ошибки, share не вызван, temp нет',
      () async {
    await File('${tempDir.path}/$kWorkoutsFileName').writeAsString('[]');
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    StorageRecoveryRegistry.setCacheNeedsResync(key, true);
    final result = await BackupManager.backup();
    expect(result, isNotNull);
    expect(BackupManager.isBackupCancelled(result), isFalse);
    expect(await tempDir2.list().toList(), isEmpty);
  });

  test('обёртки с явным Directory проверяют фактический каталог', () async {
    await File('${tempDir.path}/$kWorkoutsFileName').writeAsString('[]');
    await File('${tempDir2.path}/$kWorkoutsFileName').writeAsString('[]');
    await Directory('${tempDir2.path}/.drblackfit_tx/tx-evil').create(
      recursive: true,
    );
    expect(await BackupManager.createAutoBackupForTesting(tempDir), isNotNull);
    expect(
      await BackupManager.createPreImportBackupForTesting(tempDir),
      isNotNull,
    );
    expect(await BackupManager.createAutoBackupForTesting(tempDir2), isNull);
    expect(
      await BackupManager.createPreImportBackupForTesting(tempDir2),
      isNull,
    );
    // Чистый tempDir не блокируется барьером соседнего каталога.
    final key2 = await StorageRecoveryRegistry.canonicalize(tempDir2);
    StorageRecoveryRegistry.setCacheNeedsResync(key2, true);
    expect(await BackupManager.createAutoBackupForTesting(tempDir), isNotNull);
    expect(await BackupManager.createAutoBackupForTesting(tempDir2), isNull);
  });

  test('DataImporter: барьер отклоняет импорт до backup/записи', () async {
    final store = await AppDataStore.createForTesting();
    final registry = SheetRegistry.standard();
    final importer = DataImporter(store: store, registry: registry);
    final before = await File(
      '${tempDir.path}/$kCategoriesFileName',
    ).readAsString();
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    StorageRecoveryRegistry.setCacheNeedsResync(key, true);
    final bytes = await ZipCsvWriter().write(
      SheetPayload(sections: {
        'categories': [
          {'id': '0', 'name': 'Новая', 'cardio': 'false'},
        ],
      }),
    );
    final result = await importer.applyImport(
      bytes,
      ExportFormat.zipCsv,
      deleteMissing: false,
    );
    expect(result.outcome, ImportOutcome.failed);
    expect(result.errors.any((e) => e.sectionName == 'storage'), isTrue);
    expect(
      await File('${tempDir.path}/$kCategoriesFileName').readAsString(),
      before,
    );
    final backups = tempDir
        .listSync()
        .whereType<File>()
        .where(
          (f) => f.path
              .split(RegExp(r'[\\/]'))
              .last
              .startsWith('backup_pre_import_'),
        );
    expect(backups, isEmpty);
  });

  test('DataImporter: failed rollback → cache-барьер до освобождения lease; '
      'успешный reloadAll снимает', () async {
    final store = await AppDataStore.createForTesting();
    final registry = SheetRegistry.standard();
    _dir = tempDir;
    final importer = DataImporter(
      store: store,
      registry: registry,
      repoResolver: (section) {
        final repo = switch (section) {
          'categories' => store.categoriesRepository,
          'day_categories' => store.dayCategoriesRepository,
          'measurement_categories' => store.measurementCategoriesRepository,
          'exercises' => store.exercisesRepository,
          'trainingdays' => store.trainingDaysRepository,
          'workouts' => store.workoutsRepository,
          'measurements' => store.measurementsRepository,
          _ => throw StateError('unknown $section'),
        };
        return section == 'categories' ? _ThrowingRepo(repo) : repo;
      },
    );
    final bytes = await ZipCsvWriter().write(
      SheetPayload(sections: {
        'categories': [
          {'id': '0', 'name': 'Новая', 'cardio': 'false'},
        ],
      }),
    );
    final result = await importer.applyImport(
      bytes,
      ExportFormat.zipCsv,
      deleteMissing: false,
    );
    expect(result.outcome, ImportOutcome.applyFailedRollbackFailed);
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isTrue);
    await expectLater(
      store.addCategory(CategoryEntry(id: 0, name: 'After')),
      throwsA(isA<RepositoryIoException>()),
    );
    await store.reloadAll();
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isFalse);
    final id = await store.addCategory(CategoryEntry(id: 0, name: 'After'));
    expect(id, isPositive);
  });

  test('DataImporter: rollback ok, reload failed → applyFailedRollbackFailed '
      'и cache-барьер; успешный reload снимает', () async {
    final store = await AppDataStore.createForTesting();
    final registry = SheetRegistry.standard();
    final before = await File(
      '${tempDir.path}/$kCategoriesFileName',
    ).readAsString();
    _dir = tempDir;
    final importer = DataImporter(
      store: store,
      registry: registry,
      repoResolver: (section) {
        final repo = switch (section) {
          'categories' => store.categoriesRepository,
          'day_categories' => store.dayCategoriesRepository,
          'measurement_categories' => store.measurementCategoriesRepository,
          'exercises' => store.exercisesRepository,
          'trainingdays' => store.trainingDaysRepository,
          'workouts' => store.workoutsRepository,
          'measurements' => store.measurementsRepository,
          _ => throw StateError('unknown $section'),
        };
        return section == 'categories'
            ? _ThrowingRepo(repo, corruptBackups: false)
            : repo;
      },
    );
    var failReload = true;
    AppDataStore.debugHook = (point) async {
      if (failReload && point == 'reload:after-managers') {
        throw StateError('reload boom');
      }
    };
    final bytes = await ZipCsvWriter().write(
      SheetPayload(sections: {
        'categories': [
          {'id': '0', 'name': 'Новая', 'cardio': 'false'},
        ],
      }),
    );
    final result = await importer.applyImport(
      bytes,
      ExportFormat.zipCsv,
      deleteMissing: false,
    );
    expect(result.outcome, ImportOutcome.applyFailedRollbackFailed);
    final key = await StorageRecoveryRegistry.canonicalize(tempDir);
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isTrue);
    // Откат восстановил файлы.
    expect(
      await File('${tempDir.path}/$kCategoriesFileName').readAsString(),
      before,
    );
    failReload = false;
    await store.reloadAll();
    expect(StorageRecoveryRegistry.cacheNeedsResync(key), isFalse);
    final id = await store.addCategory(CategoryEntry(id: 0, name: 'After'));
    expect(id, isPositive);
  });

  test('backup: мутация ждёт сборку ZIP, share вызывается вне gate', () async {
    final store = await AppDataStore.createForTesting();
    final exerciseId = store.exercises.first.id;
    final buildStarted = Completer<void>();
    final releaseBuild = Completer<void>();
    BackupManager.debugOnBuild = () async {
      if (!buildStarted.isCompleted) buildStarted.complete();
      await releaseBuild.future;
    };
    var shareSawBusy = true;
    var shareMutationDone = false;
    BackupManager.shareProvider = (params) async {
      // Внутри share замок backup уже отпущен: мутация из share-периода
      // должна выполниться (и после неё очередь пуста).
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-01-01',
        exerciseId: exerciseId,
        sets: 3,
        reps: 10,
        weight: 50,
        order: 0,
      ));
      shareSawBusy = StorageWriteGate.shared.isBusy;
      shareMutationDone = true;
      return ShareResult('', ShareResultStatus.dismissed);
    };
    final backupFuture = BackupManager.backup();
    await buildStarted.future;
    expect(StorageWriteGate.shared.isBusy, isTrue);
    var mutationDone = false;
    final mutationFuture = store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-01-02',
      exerciseId: exerciseId,
      sets: 3,
      reps: 10,
      weight: 50,
      order: 0,
    ));
    unawaited(mutationFuture.then((_) => mutationDone = true));
    await Future<void>.delayed(Duration.zero);
    expect(mutationDone, isFalse,
        reason: 'во время сборки ZIP мутация ждёт общий FIFO');

    releaseBuild.complete();
    final result = await backupFuture;
    expect(result, BackupManager.kBackupCancelledMessage);
    await mutationFuture;
    expect(mutationDone, isTrue);
    expect(shareSawBusy, isFalse, reason: 'share вызывается вне gate');
    expect(shareMutationDone, isTrue,
        reason: 'мутация из share-периода выполняется без deadlock');
    expect(store.workouts, hasLength(2));
  });
}
