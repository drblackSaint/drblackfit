import 'dart:io';
import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/entity_repository.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';
import 'package:drblackfit/utils/exchange/data_importer.dart';
import 'package:drblackfit/utils/exchange/export_format.dart';
import 'package:drblackfit/utils/exchange/import_result.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/sheet_registry.dart';
import 'package:drblackfit/utils/exchange/zip_csv_writer.dart';
import 'package:drblackfit/utils/timestamp.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/data/base_entry.dart';

/// Обёртка над репозиторием, которая бросает на указанном методе.
/// Используется только в тесте rollback-успех — проверить, что
/// `applyImport` реально восстанавливает данные из auto-backup.
class _ThrowingRepository implements EntityRepository<BaseEntry> {
  final EntityRepository<dynamic> delegate;
  final String throwOnMethod;

  _ThrowingRepository(this.delegate, {this.throwOnMethod = 'insertAll'});

  @override
  Future<void> init() => delegate.init();

  @override
  List<BaseEntry> getAllEntries() =>
      delegate.getAllEntries().cast<BaseEntry>();

  @override
  Future<int> addEntry(BaseEntry entry) => delegate.addEntry(entry);

  @override
  Future<void> insertEntry(BaseEntry entry) => delegate.insertEntry(entry);

  @override
  Future<void> updateEntry(int id, BaseEntry entry) =>
      delegate.updateEntry(id, entry);

  @override
  Future<void> deleteEntry(int id) => delegate.deleteEntry(id);

  @override
  Future<List<int>> addAll(List<BaseEntry> entries) =>
      delegate.addAll(entries);

  @override
  Future<void> insertAll(List<dynamic> entries) async {
    if (throwOnMethod == 'insertAll') {
      throw StateError('insertAll injected failure');
    }
    await delegate.insertAll(entries);
  }

  @override
  Future<void> updateAll(Map<int, dynamic> entries) async {
    if (throwOnMethod == 'updateAll') {
      throw StateError('updateAll injected failure');
    }
    await delegate.updateAll(entries);
  }

  @override
  Future<void> deleteAll(List<int> ids) async {
    if (throwOnMethod == 'deleteAll') {
      throw StateError('deleteAll injected failure');
    }
    await delegate.deleteAll(ids);
  }
}

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_rollback_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = true;
    BackupManager.appDocDirProvider = () async => tempDir;
    BackupManager.tempDirProvider = () async => tempDir;
    BackupManager.shareProvider =
        (_) async => ShareResult('', ShareResultStatus.success);
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<List<int>> zipFromPayload(SheetPayload payload) =>
      ZipCsvWriter().write(payload);

  Future<File> writeValidImportBackup(String ts) async {
    // Валидный ZIP с [] для workouts — минимальный, чтобы
    // _extractZipToDocs вернул true и файл записался.
    final archive = Archive();
    final bytes = utf8.encode('[]');
    archive.addFile(ArchiveFile('workouts.json', bytes.length, bytes));
    final zipBytes = ZipEncoder().encode(archive);
    final file = File(p.join(tempDir.path, 'backup_pre_import_$ts.zip'));
    await file.writeAsBytes(zipBytes);
    return file;
  }      

  test('backup failed → backupFailed, БД не тронута', () async {
    // Backup теперь идёт в канонический store.storageDirectory (план 06),
    // а не в appDocDirProvider. Ломаем создание backup: занимаем имена
    // `backup_pre_import_<ts>.zip` каталогами на диапазон секунд.
    final now = DateTime.now();
    for (var i = -2; i <= 6; i++) {
      final ts = formatTimestamp(now.add(Duration(seconds: i)));
      await Directory('${tempDir.path}/backup_pre_import_$ts.zip')
          .create(recursive: true);
    }

    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '0', 'name': 'X', 'cardio': 'false'},
      ],
    });
    final bytes = await zipFromPayload(payload);
    final before = store.categories.length;

    final importer = DataImporter(
      store: store,
      registry: SheetRegistry.standard(),
    );
    final result = await importer.applyImport(
      bytes,
      ExportFormat.zipCsv,
      deleteMissing: false,
    );
    expect(result.outcome, ImportOutcome.backupFailed);
    expect(store.categories.length, before);

    BackupManager.appDocDirProvider = () async => tempDir;
  });

  test('apply failed + rollback успешен → applyFailedRolledBack, '
      'БД восстановлена', () async {
    // Сид: 1 workout. Снимок «до».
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
    final workoutsBefore =
        store.workouts.map((w) => w.toMap()).toList();
    final categoriesBefore = store.categories.length;

    // Файл: одна новая категория. Попадёт в `_applySections` для
    // секции `categories`, дёрнет `insertAll` — который сломан.
    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '0', 'name': 'Новая', 'cardio': 'false'},
      ],
    });
    final bytes = await zipFromPayload(payload);

    // repoResolver: для `categories` — обёртка с injected failure;
    // для остальных — `throw` (тест их не должен дёрнуть: payload
    // содержит только categories).
    final importer = DataImporter(
      store: store,
      registry: SheetRegistry.standard(),
      repoResolver: (section) {
        if (section == 'categories') {
          return _ThrowingRepository(
            store.categoriesRepository,
            throwOnMethod: 'insertAll',
          );
        }
        throw StateError('Unexpected section: $section');
      },
    );

    final result = await importer.applyImport(
      bytes,
      ExportFormat.zipCsv,
      deleteMissing: false,
    );

    // 1. Outcome — rollback успешен.
    expect(result.outcome, ImportOutcome.applyFailedRolledBack);
    expect(result.backupPath, isNotNull);
    expect(
      result.backupPath!.split(RegExp(r'[\\/]')).last,
      startsWith('backup_pre_import_'),
    );

    // 2. БД восстановлена — категория «Новая» не создалась,
    //    существующие workouts не тронуты.
    expect(store.categories.length, categoriesBefore);
    expect(
      store.categories.any((c) => c.name == 'Новая'),
      isFalse,
    );
    expect(
      store.workouts.map((w) => w.toMap()).toList(),
      workoutsBefore,
    );

    // 3. Auto-backup реально на диске.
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

  test('apply failed + rollback тоже упал → applyFailedRollbackFailed',
      () async {
    final ex = store.exercises.first;
    await store.addWorkout(WorkoutEntry(
      id: 0, date: '2026-10-29', exerciseId: ex.id,
      sets: 3, reps: 8, weight: 50, order: 1,
    ));
    final workoutsBefore = store.workouts.map((w) => w.toMap()).toList();

    // Любой restore из ZIP → false (и rollback, и первый — неважно,
    // нам нужен исход «откат не удался»).
    final defaultExtract = BackupManager.extractZipToDocsProvider;
    BackupManager.extractZipToDocsProvider = (_, _) async => false;
    addTearDown(() {
      BackupManager.extractZipToDocsProvider = defaultExtract;
    });

    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '0', 'name': 'Новая', 'cardio': 'false'},
      ],
    });
    final bytes = await zipFromPayload(payload);

    final importer = DataImporter(
      store: store,
      registry: SheetRegistry.standard(),
      repoResolver: (section) {
        if (section == 'categories') {
          return _ThrowingRepository(
            store.categoriesRepository,
            throwOnMethod: 'insertAll',
          );
        }
        throw StateError('Unexpected section: $section');
      },
    );

    final result = await importer.applyImport(
      bytes, ExportFormat.zipCsv, deleteMissing: false,
    );

    expect(result.outcome, ImportOutcome.applyFailedRollbackFailed);
    expect(result.backupPath, isNotNull);
    expect(
      result.backupPath!.split(RegExp(r'[\\/]')).last,
      startsWith('backup_pre_import_'),
    );
    expect(result.exception, isA<StateError>());

    // Файл бэкапа реально существует.
    expect(await File(result.backupPath!).exists(), isTrue);

    // БД в неизвестном состоянии — не проверяем «восстановлено»,
    // потому что откат провалился.
    expect(store.workouts.map((w) => w.toMap()).toList(), workoutsBefore);
  });

  test('multi-backup: свежий битый, старый валидный → '
      'applyFailedRolledBack из старого', () async {
    final ex = store.exercises.first;
    await store.addWorkout(WorkoutEntry(
      id: 0, date: '2026-10-29', exerciseId: ex.id,
      sets: 3, reps: 8, weight: 50, order: 1,
    ));

    // Старый валидный бэкап (создан «заранее»).
    final old = await writeValidImportBackup('2026-10-30T10-00-00');

    // Свежий битый — но наш applyImport создаст ещё один свежий
    // (валидный) в начале. Чтобы гарантировать «свежий битый»,
    // подменим сортировку через подмену extractZipToDocs: свежий
    // (созданный applyImport) с временем «сейчас» будет
    // лексикографически больше, чем old. Он тоже валидный…
    //
    // Значит сценарий «свежий битый, старый валидный» в
    // applyImport честно не сконструировать: auto-backup создаётся
    // только что и всегда валидный (строится из текущих данных).
    // Multi-backup спасает только если auto-backup **перестал**
    // быть валидным между созданием и откатом (редкий race:
    // например, диск переполнился при write — но тогда и создание
    // провалится).
    //
    // Поэтому покрываем multi-backup изоляцией:
    // в backup_manager_test есть тесты _tryRestoreFromAnyBackup.
    // Здесь проверяем интеграционно: подменим extractZipToDocs
    // так, чтобы свежий (все с временем «сейчас») падал, а old —
    // валидный.
    final defaultExtract = BackupManager.extractZipToDocsProvider;
    BackupManager.extractZipToDocsProvider = (zip, dest) async {
      final name = zip.path.split(RegExp(r'[\\/]')).last;
      // «Свежий» — тот, что только что создан applyImport
      // (имя начинается с backup_pre_import_2026-… но время
      // «сейчас», не 10-00-00). Падает.
      // Старый (наш old) — пропускаем через реальный.
      if (name.endsWith('10-00-00.zip')) {
        return defaultExtract(zip, dest);
      }
      return false;
    };
    addTearDown(() {
      BackupManager.extractZipToDocsProvider = defaultExtract;
    });

    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '0', 'name': 'Новая', 'cardio': 'false'},
      ],
    });
    final bytes = await zipFromPayload(payload);

    final importer = DataImporter(
      store: store,
      registry: SheetRegistry.standard(),
      repoResolver: (section) {
        if (section == 'categories') {
          return _ThrowingRepository(
            store.categoriesRepository,
            throwOnMethod: 'insertAll',
          );
        }
        throw StateError('Unexpected section: $section');
      },
    );

    final result = await importer.applyImport(
      bytes, ExportFormat.zipCsv, deleteMissing: false,
    );

    expect(result.outcome, ImportOutcome.applyFailedRolledBack);
    expect(result.backupPath, isNotNull);
    expect(p.basename(result.backupPath!), p.basename(old.path));
  });

  test('multi-backup: все битые → applyFailedRollbackFailed, '
      'backupPath = свежий', () async {
    final ex = store.exercises.first;
    await store.addWorkout(WorkoutEntry(
      id: 0, date: '2026-10-29', exerciseId: ex.id,
      sets: 3, reps: 8, weight: 50, order: 1,
    ));

    final defaultExtract = BackupManager.extractZipToDocsProvider;
    BackupManager.extractZipToDocsProvider = (_, _) async => false;
    addTearDown(() {
      BackupManager.extractZipToDocsProvider = defaultExtract;
    });

    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '0', 'name': 'Новая', 'cardio': 'false'},
      ],
    });
    final bytes = await zipFromPayload(payload);

    final importer = DataImporter(
      store: store,
      registry: SheetRegistry.standard(),
      repoResolver: (section) {
        if (section == 'categories') {
          return _ThrowingRepository(
            store.categoriesRepository,
            throwOnMethod: 'insertAll',
          );
        }
        throw StateError('Unexpected section: $section');
      },
    );

    final result = await importer.applyImport(
      bytes, ExportFormat.zipCsv, deleteMissing: false,
    );

    expect(result.outcome, ImportOutcome.applyFailedRollbackFailed);
    expect(result.backupPath, isNotNull);
    expect(
      result.backupPath!.split(RegExp(r'[\\/]')).last,
      startsWith('backup_pre_import_'),
    );
    expect(await File(result.backupPath!).exists(), isTrue);
  });  
}