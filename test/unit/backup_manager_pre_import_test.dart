import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    // true: createPreImportBackup работает с файловой системой, а
    // значит seedData() должен реально записать data-файлы на диск,
    // иначе _buildZipBytes вернёт null.
    DataManager.persistChanges = true;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_preimport_');
    DataManager.directoryProvider = () async => tempDir;
    BackupManager.appDocDirProvider = () async => tempDir;
    BackupManager.tempDirProvider = () async => tempDir;
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> seedData() async {
    final store = await AppDataStore.createForTesting();
    await store.addProfile(ProfileEntry(id: 0, name: 'X'));
  }

  group('createPreImportBackupForTesting', () {
    test('создаёт файл backup_pre_import_<ts>.zip', () async {
      await seedData();
      final file = await BackupManager.createPreImportBackupForTesting(tempDir);
      expect(file, isNotNull);
      expect(
        file!.path.split(RegExp(r'[\\/]')).last,
        startsWith('backup_pre_import_'),
      );
      expect(file.path, endsWith('.zip'));
    });

    test('если нечего бэкапить → null', () async {
      // appDocDir пуст, никаких data-файлов.
      final file = await BackupManager.createPreImportBackupForTesting(tempDir);
      expect(file, isNull);
    });

    test('prune: 4 подряд → 3 файла в пуле backup_pre_import_', () async {
      await seedData();
      for (var i = 0; i < 4; i++) {
        await BackupManager.createPreImportBackupForTesting(tempDir);
      }
      final preImport = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path
              .split(RegExp(r'[\\/]'))
              .last
              .startsWith('backup_pre_import_'))
          .toList();
      expect(preImport, hasLength(3));
    });

    test('prune не трогает backup_pre_restore_* (разные пулы)', () async {
      await seedData();
      // Создаём файл pre_restore вручную.
      final restoreFile = File(
        '${tempDir.path}/backup_pre_restore_1999-01-01T00-00-00.zip',
      );
      await restoreFile.writeAsBytes([0x50, 0x4B, 0x03, 0x04]);

      // 4 pre_import → prune до 3.
      for (var i = 0; i < 4; i++) {
        await BackupManager.createPreImportBackupForTesting(tempDir);
      }

      final preImport = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path
              .split(RegExp(r'[\\/]'))
              .last
              .startsWith('backup_pre_import_'))
          .toList();
      expect(preImport, hasLength(3));
      expect(await restoreFile.exists(), isTrue,
          reason: 'pre_restore не должен попасть под prune');
    });
  });

  group('pruneOldPreImportBackupsForTesting (напрямую)', () {
    test('с пулом > 3 оставляет 2 (keep = max - 1)', () async {
      await seedData();
      for (var i = 0; i < 5; i++) {
        await BackupManager.createPreImportBackupForTesting(tempDir);
      }
      // После 5 createPreImportBackupForTesting в пуле 3 (prune при создании).
      // Прямой вызов prune при пуле 3 оставит 2.
      await BackupManager.pruneOldPreImportBackupsForTesting(tempDir);
      final count = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path
              .split(RegExp(r'[\\/]'))
              .last
              .startsWith('backup_pre_import_'))
          .length;
      expect(count, 2);
    });
  });

  group('createPreImportBackup (публичный)', () {
    test('использует appDocDirProvider', () async {
      await seedData();
      final path = await BackupManager.createPreImportBackup();
      expect(path, isNotNull);
      expect(
        path!.split(RegExp(r'[\\/]')).last,
        startsWith('backup_pre_import_'),
      );
    });

    test('если appDocDirProvider бросил → null', () async {
      BackupManager.appDocDirProvider =
          () async => throw StateError('boom');
      final path = await BackupManager.createPreImportBackup();
      expect(path, isNull);
      BackupManager.appDocDirProvider = () async => tempDir;
    });
  });
}