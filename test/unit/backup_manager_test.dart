import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';
import 'package:drblackfit/constants.dart';
import 'package:path/path.dart' as p;

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/storage_recovery_registry.dart';
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';
import 'package:drblackfit/utils/timestamp.dart';

void main() {
  late Directory tempDir;
  late Future<bool> Function(File, Directory) defaultExtract;
  late Future<Directory> Function() originalDirectoryProvider;

  setUpAll(() {
    defaultExtract = BackupManager.extractZipToDocsProvider;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_bm_');
    originalDirectoryProvider = DataManager.directoryProvider;
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = true;
    StorageRecoveryRegistry.resetForTests();
    AppDataStore.debugHook = null;
    BackupManager.appDocDirProvider = () async => tempDir;
    BackupManager.tempDirProvider = () async => tempDir;
    BackupManager.extractZipToDocsProvider = defaultExtract;
    BackupManager.pickFileProvider = () async => null;
    BackupManager.shareProvider = (_) async =>
        throw UnimplementedError('shareProvider must be overridden in test');
  });

  tearDown(() async {
    BackupManager.extractZipToDocsProvider = defaultExtract;
    BackupManager.debugOnBuild = null;
    AppDataStore.debugHook = null;
    StorageRecoveryRegistry.resetForTests();
    DataManager.directoryProvider = originalDirectoryProvider;
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<File> makeZip(Map<String, List<int>> files) async {
    final archive = Archive();
    for (final entry in files.entries) {
      archive.addFile(
        ArchiveFile(entry.key, entry.value.length, entry.value),
      );
    }
    final bytes = ZipEncoder().encode(archive);
    final file = File(
      '${tempDir.path}/test_${DateTime.now().microsecondsSinceEpoch}.zip',
    );
    await file.writeAsBytes(bytes);
    return file;
  }

  Future<File> makeTextZip(Map<String, String> files) => makeZip({
        for (final e in files.entries) e.key: utf8.encode(e.value),
      });

  /// ZIP со всеми 10 файлами из [kKnownJsonFiles] — валидный backup
  /// для `_isDrBlackFitBackup`.
  Future<File> makeValidBackupZip() => makeZip(_allKnownJsonFiles());

  /// Валидный backup + запись-нарушитель. `_isDrBlackFitBackup` пропустит
  /// (все 10 на месте), `_extractZipToDocs` упадёт на traversal.
  Future<File> makeValidBackupWithTraversal() async {
    final files = _allKnownJsonFiles();
    files['../../evil.json'] = utf8.encode('x');
    return makeZip(files);
  }

  /// Занимает имена `backup_pre_restore_<ts>.zip` каталогами на диапазон
  /// секунд — авто-бэкап не создаётся (как при сбое записи).
  Future<void> blockAutoBackups() async {
    final now = DateTime.now();
    for (var i = -1; i <= 5; i++) {
      final ts = formatTimestamp(now.add(Duration(seconds: i)));
      await Directory('${tempDir.path}/backup_pre_restore_$ts.zip')
          .create(recursive: true);
    }
  }

  /// Новый production-путь restore: реальный store + performRestoreLocked
  /// под lease; сообщения-данные раздаются в show*-колбэки после выхода.
  Future<RestoreOutcome> runRestore({
    required String zipPath,
    required String archiveName,
    required bool hadData,
    required Future<bool> Function() confirm,
    Future<void> Function()? reload,
    required void Function(String) showInfo,
    required void Function(String) showWarning,
    required void Function(String) showError,
    bool hasPendingRecovery = false,
  }) async {
    // cancelled формирует только внешняя UI-обёртка до захвата lease.
    if (!await confirm()) return RestoreOutcome.cancelled;
    if (hasPendingRecovery) {
      await File('${tempDir.path}/$kWorkoutsFileName.recovery-pending.json')
          .writeAsString('[]');
    }
    final store = await AppDataStore.createForTesting();
    if (hadData) {
      await store.patchSettings(const SettingsPatch(age: 31));
    }
    AppDataStore.debugHook = (point) async {
      if (point == 'reload:after-managers' && reload != null) {
        await reload();
      }
    };
    try {
      final exec = await StorageWriteGate.shared.run(
        (lease) => BackupManager.performRestoreLocked(
          store: store,
          appDocDir: tempDir,
          zipPath: zipPath,
          archiveName: archiveName,
          lease: lease,
        ),
      );
      for (final message in exec.messages) {
        switch (message.kind) {
          case RestoreMessageKind.info:
            showInfo(message.text);
            break;
          case RestoreMessageKind.warning:
            showWarning(message.text);
            break;
          case RestoreMessageKind.error:
            showError(message.text);
            break;
        }
      }
      return exec.outcome;
    } finally {
      AppDataStore.debugHook = null;
    }
  }

  // ========== buildZipBytes ==========

  group('buildZipBytes', () {
    test('пустой каталог → null', () async {
      expect(
        await BackupManager.buildZipBytesForTesting(tempDir),
        isNull,
      );
    });

    test('один dataFile → ZIP содержит его', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
      expect(bytes, isNotNull);
      final archive = ZipDecoder().decodeBytes(bytes!);
      expect(archive.files.any((f) => f.name == 'workouts.json'), isTrue);
    });

    test('только файлы из _dataFiles и recovery-артефакты попадают в ZIP',
        () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      await File('${tempDir.path}/random.txt').writeAsString('x');
      await File('${tempDir.path}/workouts.json.tmp').writeAsString('{}');
      await File('${tempDir.path}/workouts.corrupt-2026.json')
          .writeAsString('{}');
      final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
      final archive = ZipDecoder().decodeBytes(bytes!);
      final names = archive.files.map((f) => f.name).toList();
      expect(names, contains('workouts.json'));
      expect(names, isNot(contains('random.txt')));
      expect(names, isNot(contains('workouts.json.tmp')));
      // `.corrupt-*` теперь recovery-артефакт (D4).
      expect(names, contains('workouts.corrupt-2026.json'));
    });

    test('icons/ попадает в ZIP с относительным путём', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      await Directory('${tempDir.path}/icons').create();
      await File('${tempDir.path}/icons/a.png').writeAsBytes([1, 2, 3]);
      final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
      final archive = ZipDecoder().decodeBytes(bytes!);
      final names = archive.files.map((f) => f.name).toList();
      expect(names, contains('icons/a.png'));
      expect(names, contains('workouts.json'));
    });
  });

  // ========== extractZipToDocs ==========

  group('extractZipToDocs', () {
    test('валидный ZIP распаковывается', () async {
      final zip = await makeTextZip({'workouts.json': '[1,2,3]'});
      final ok = await BackupManager.extractZipToDocsProvider(zip, tempDir);
      expect(ok, isTrue);
      final content =
          await File('${tempDir.path}/workouts.json').readAsString();
      expect(content, '[1,2,3]');
    });

    test('битый ZIP → false', () async {
      final bad = File('${tempDir.path}/bad.zip');
      await bad.writeAsBytes([1, 2, 3]);
      final ok =
          await BackupManager.extractZipToDocsProvider(bad, tempDir);
      expect(ok, isFalse);
    });

    test('вложенная папка создаётся', () async {
      final zip = await makeTextZip({
        'icons/a.png': 'bytes',
        'workouts.json': '[]',
      });
      await BackupManager.extractZipToDocsProvider(zip, tempDir);
      expect(
        await File('${tempDir.path}/icons/a.png').exists(),
        isTrue,
      );
    });

    test('пустой ZIP (нет файлов) — false, ничего не пишется',
        () async {
      final zip = await makeZip({});
      final ok =
          await BackupManager.extractZipToDocsProvider(zip, tempDir);
      expect(ok, isFalse);
      // В каталоге только сам test-zip; staging удалён.
      final files = tempDir.listSync().whereType<File>().toList();
      expect(files.length, 1);
      final staging = tempDir.listSync().where(
          (e) => e is Directory && e.path.contains('.staging_extract_'));
      expect(staging, isEmpty);
    });
  });

  group('extractZipToDocs — безопасность', () {
    Future<File> zipWith(Map<String, String> files) async =>
        makeTextZip(files);

    test('path traversal: ../../evil.json → false, файл не создан',
        () async {
      final zip = await zipWith({'../../evil.json': 'x'});
      final ok =
          await BackupManager.extractZipToDocsProvider(zip, tempDir);
      expect(ok, isFalse);
      expect(
        await File('${tempDir.parent.path}/evil.json').exists(),
        isFalse,
      );
      expect(await File('${tempDir.path}/evil.json').exists(), isFalse);
    });

    test('path traversal: /etc/passwd → false, ничего не пишется',
        () async {
      final zip = await zipWith({'/etc/passwd': 'x'});
      final ok =
          await BackupManager.extractZipToDocsProvider(zip, tempDir);
      expect(ok, isFalse);
      expect(tempDir.listSync().whereType<File>().length, 1);
    });

    test('path traversal: C:\\evil.json → false, ничего не пишется',
        () async {
      final zip = await zipWith({r'C:\evil.json': 'x'});
      final ok =
          await BackupManager.extractZipToDocsProvider(zip, tempDir);
      expect(ok, isFalse);
      expect(tempDir.listSync().whereType<File>().length, 1);
    });

    test('path traversal: ..\\evil.json (Windows-style) → false',
        () async {
      final zip = await zipWith({r'..\evil.json': 'x'});
      final ok =
          await BackupManager.extractZipToDocsProvider(zip, tempDir);
      expect(ok, isFalse);
    });

    test('path traversal: icons/../../evil.json → false', () async {
      final zip = await zipWith({'icons/../../evil.json': 'x'});
      final ok =
          await BackupManager.extractZipToDocsProvider(zip, tempDir);
      expect(ok, isFalse);
    });

    test('смесь валидного + traversal → false, валидный НЕ записан '
        '(атомарность)', () async {
      final zip = await zipWith({
        'workouts.json': '[]',
        '../../evil.json': 'x',
      });
      final ok =
          await BackupManager.extractZipToDocsProvider(zip, tempDir);
      expect(ok, isFalse);
      expect(
        await File('${tempDir.path}/workouts.json').exists(),
        isFalse,
        reason: 'валидация до записи: ничего не должно появиться',
      );
    });

    test('валидные файлы → true, оба записаны, staging удалён',
        () async {
      final zip = await zipWith({
        'workouts.json': '[]',
        'icons/a.png': 'png',
      });
      final ok =
          await BackupManager.extractZipToDocsProvider(zip, tempDir);
      expect(ok, isTrue);
      expect(
        await File('${tempDir.path}/workouts.json').exists(),
        isTrue,
      );
      expect(
        await File('${tempDir.path}/icons/a.png').exists(),
        isTrue,
      );
      final staging = tempDir.listSync().where(
          (e) => e is Directory && e.path.contains('.staging_extract_'));
      expect(staging, isEmpty);
    });

    test('превышение лимита размера → false', () async {
      final bigFile = File('${tempDir.path}/big.zip');
      final raf = await bigFile.open(mode: FileMode.write);
      await raf.truncate(kMaxImportFileSizeBytes + 1);
      await raf.close();
      final ok =
          await BackupManager.extractZipToDocsProvider(bigFile, tempDir);
      expect(ok, isFalse);
    });

    test('дубликат после нормализации (icons/a.png и icons/./a.png) → false',
        () async {
      // `archive 4.x` нормализует `\` → `/` ещё на этапе encode,
      // поэтому zip с двумя разными `\`-вариантами сконструировать
      // нельзя. Проверяем ту же защиту через `.` — его библиотека
      // не трогает, а `p.normalize` в `_extractZipToDocs` приводит
      // оба к одному destPath → срабатывает seenTargets.
      final zip = await zipWith({
        'icons/a.png': 'x',
        'icons/./a.png': 'y',
      });
      final ok =
          await BackupManager.extractZipToDocsProvider(zip, tempDir);
      expect(ok, isFalse);
    });
  });

  // ========== pruneOldAutoBackups ==========

  group('pruneOldAutoBackups', () {
    Future<File> addAutoBackup(String ts) async {
      final f = File('${tempDir.path}/backup_pre_restore_$ts.zip');
      await f.writeAsBytes([1]);
      return f;
    }

    test('0 файлов — ничего', () async {
      await BackupManager.pruneOldAutoBackupsForTesting(tempDir);
      expect(tempDir.listSync().whereType<File>().length, 0);
    });

    test('1 файл — ничего не удаляется', () async {
      await addAutoBackup('2026-10-01T10-00-00');
      await BackupManager.pruneOldAutoBackupsForTesting(tempDir);
      expect(tempDir.listSync().whereType<File>().length, 1);
    });

    test('2 файла — ничего не удаляется', () async {
      await addAutoBackup('2026-10-01T10-00-00');
      await addAutoBackup('2026-10-02T10-00-00');
      await BackupManager.pruneOldAutoBackupsForTesting(tempDir);
      expect(tempDir.listSync().whereType<File>().length, 2);
    });

    test('3 файла — удаляется самый старый', () async {
      await addAutoBackup('2026-10-01T10-00-00');
      await addAutoBackup('2026-10-02T10-00-00');
      await addAutoBackup('2026-10-03T10-00-00');
      await BackupManager.pruneOldAutoBackupsForTesting(tempDir);
      final files = tempDir.listSync().whereType<File>().toList();
      expect(files.length, 2);
      expect(
        files.any((f) => f.path.endsWith('2026-10-01T10-00-00.zip')),
        isFalse,
      );
    });

    // T-1: порядок пула с суффиксами — свойство, на котором держатся
    // prune и «свежий бэкап первым» в `_tryRestoreFromAnyBackup`.
    // Лексикографическая сортировка должна давать
    // `00` < `00_1` < `00_2` < `01` (`.` < `_` < цифры).
    test('порядок пула: T10-00-00, _1, _2, T10-00-01 → при keep=2 '
        'удаляются 00 и 00_1', () async {
      final f0 = await addAutoBackup('2026-01-01T10-00-00');
      final f1 = await addAutoBackup('2026-01-01T10-00-00_1');
      final f2 = await addAutoBackup('2026-01-01T10-00-00_2');
      final f3 = await addAutoBackup('2026-01-01T10-00-01');

      await BackupManager.pruneOldAutoBackupsForTesting(tempDir);

      expect(await f0.exists(), isFalse);
      expect(await f1.exists(), isFalse);
      expect(await f2.exists(), isTrue);
      expect(await f3.exists(), isTrue);
    });

    test('5 файлов — остаются 2 самых новых', () async {
      for (var i = 1; i <= 5; i++) {
        await addAutoBackup('2026-10-0${i}T10-00-00');
      }
      await BackupManager.pruneOldAutoBackupsForTesting(tempDir);
      final files = tempDir.listSync().whereType<File>().toList();
      expect(files.length, 2);
      expect(
        files.any((f) => f.path.endsWith('2026-10-04T10-00-00.zip')),
        isTrue,
      );
      expect(
        files.any((f) => f.path.endsWith('2026-10-05T10-00-00.zip')),
        isTrue,
      );
    });

    test('чужие .zip и .txt — не трогаются', () async {
      await File('${tempDir.path}/other.zip').writeAsBytes([1]);
      await File('${tempDir.path}/backup_pre_restore_2026-10-01T10-00-00.txt')
          .writeAsBytes([1]);
      await addAutoBackup('2026-10-01T10-00-00');
      await addAutoBackup('2026-10-02T10-00-00');
      await addAutoBackup('2026-10-03T10-00-00');
      await BackupManager.pruneOldAutoBackupsForTesting(tempDir);
      final names = tempDir
          .listSync()
          .whereType<File>()
          .map((f) => f.path.split(Platform.pathSeparator).last)
          .toList();
      expect(names, contains('other.zip'));
      expect(names, contains('backup_pre_restore_2026-10-01T10-00-00.txt'));
      // Самый старый авто-бэкап удалён
      expect(
        names,
        isNot(contains('backup_pre_restore_2026-10-01T10-00-00.zip')),
      );
    });
  });

  // ========== createAutoBackup ==========

  group('createAutoBackup', () {
    test('нет данных → null', () async {
      expect(
        await BackupManager.createAutoBackupForTesting(tempDir),
        isNull,
      );
    });

    test('есть данные → файл создан, имя содержит backup_pre_restore_',
        () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      final file =
          await BackupManager.createAutoBackupForTesting(tempDir);
      expect(file, isNotNull);
      expect(await file!.exists(), isTrue);
      expect(file.path, contains('backup_pre_restore_'));
      expect(file.path, endsWith('.zip'));
    });

    test('создание чистит старые до записи нового (итого ≤ 3)',
        () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      // Три старых авто-бэкапа
      for (var i = 1; i <= 3; i++) {
        await File(
          '${tempDir.path}/backup_pre_restore_2026-10-0${i}T10-00-00.zip',
        ).writeAsBytes([1]);
      }
      await BackupManager.createAutoBackupForTesting(tempDir);
      final autoBackups = tempDir
          .listSync()
          .whereType<File>()
          .where((f) =>
              f.path.contains('backup_pre_restore_') &&
              f.path.endsWith('.zip'))
          .toList();
      expect(autoBackups.length, lessThanOrEqualTo(3));
    });
  });

  // ========== backup() ==========

  group('backup', () {
    test('нет данных → null, shareProvider не вызывается', () async {
      var shareCalled = false;
      BackupManager.shareProvider = (_) async {
        shareCalled = true;
        return ShareResult('', ShareResultStatus.dismissed);
      };
      final result = await BackupManager.backup();
      expect(result, isNull);
      expect(shareCalled, isFalse);
    });

    test('success → null, temp-файл удалён', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      File? sharedFile;
      BackupManager.shareProvider = (params) async {
        sharedFile = File(params.files!.first.path);
        return ShareResult('', ShareResultStatus.success);
      };
      final result = await BackupManager.backup();
      expect(result, isNull);
      expect(sharedFile, isNotNull);
      expect(await sharedFile!.exists(), isFalse);
    });

    test('delete() падает → контракт не меняется: success → null',
        () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      String? sharedPath;
      BackupManager.shareProvider = (params) async {
        sharedPath = params.files!.first.path;
        // Эмулируем Windows: файл занят и не удаляется (Variant A).
        // Заменяем его непустым каталогом — `File.delete()` на таком
        // пути бросает `FileSystemException` на всех платформах.
        await File(sharedPath!).delete();
        await Directory(sharedPath!).create();
        await File(p.join(sharedPath!, 'busy.txt')).writeAsString('busy');
        return ShareResult('', ShareResultStatus.success);
      };

      final result = await BackupManager.backup();

      // Сбой удаления temp-файла не должен превращать успешный
      // шаринг в «Ошибку».
      expect(result, isNull);
      expect(
        await Directory(sharedPath!).exists(),
        isTrue,
        reason: 'delete() действительно упал — каталог-заглушка на месте',
      );
    });

    test('dismissed → строка «отменено»', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      BackupManager.shareProvider =
          (_) async => ShareResult('', ShareResultStatus.dismissed);
      final result = await BackupManager.backup();
      expect(result, contains('отменено'));
      expect(result, BackupManager.kBackupCancelledMessage);
      expect(BackupManager.isBackupCancelled(result), isTrue);
    });

    test('unavailable (Windows ≥ 10 1809) → null, не отмена, '
        'temp-файл существует (регресс: было «отменено» + delete)',
        () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      String? sharedPath;
      BackupManager.shareProvider = (params) async {
        sharedPath = params.files!.first.path;
        return ShareResult('', ShareResultStatus.unavailable);
      };

      final result = await BackupManager.backup();

      expect(result, isNull);
      expect(BackupManager.isBackupCancelled(result), isFalse);
      expect(await File(sharedPath!).exists(), isTrue,
          reason: 'ОС может читать файл после возврата share()');
    });

    test('success удаляет temp-файл; dismissed — тоже', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      for (final status in [
        ShareResultStatus.success,
        ShareResultStatus.dismissed,
      ]) {
        String? sharedPath;
        BackupManager.shareProvider = (params) async {
          sharedPath = params.files!.first.path;
          return ShareResult('', status);
        };
        await BackupManager.backup();
        expect(await File(sharedPath!).exists(), isFalse,
            reason: '$status');
      }
    });

    test('старые drblackfit_backup_* (> 24 ч) чистятся в начале backup, '
        'свежие — нет', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      final old = File('${tempDir.path}/drblackfit_backup_1000.zip');
      await old.writeAsString('old');
      await old.setLastModified(
        DateTime.now().subtract(const Duration(hours: 25)),
      );
      final fresh = File('${tempDir.path}/drblackfit_backup_2000.zip');
      await fresh.writeAsString('fresh');

      BackupManager.shareProvider =
          (_) async => ShareResult('', ShareResultStatus.unavailable);
      await BackupManager.backup();

      expect(await old.exists(), isFalse);
      expect(await fresh.exists(), isTrue);
    });

    test('shareProvider бросает → строка «Ошибка…»', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      BackupManager.shareProvider = (_) async =>
          throw Exception('boom');
      final result = await BackupManager.backup();
      expect(result, contains('Ошибка'));
      expect(BackupManager.isBackupCancelled(result), isFalse);
    });
  });

  group('isBackupCancelled', () {
    test('null → false (успех)', () {
      expect(BackupManager.isBackupCancelled(null), isFalse);
    });

    test('kBackupCancelledMessage → true', () {
      expect(
        BackupManager.isBackupCancelled(
          BackupManager.kBackupCancelledMessage,
        ),
        isTrue,
      );
    });

    test('строка ошибки → false', () {
      expect(
        BackupManager.isBackupCancelled('Ошибка при создании резервной копии: x'),
        isFalse,
      );
    });
  });

  // ========== performRestoreLocked ==========

  group('performRestoreLocked', () {
    Future<RestoreOutcome> run({
      required String zipPath,
      required String archiveName,
      required bool hadData,
      required Future<bool> Function() confirm,
      Future<void> Function()? reload,
      required void Function(String) showInfo,
      required void Function(String) showWarning,
      required void Function(String) showError,
    }) =>
        runRestore(
          zipPath: zipPath,
          archiveName: archiveName,
          reload: reload ?? () async {},
          confirm: confirm,
          hadData: hadData,
          showInfo: showInfo,
          showWarning: showWarning,
          showError: showError,
        );

    test('confirm == false → cancelled, файлы не тронуты', () async {
      final outcome = await run(
        zipPath: '/nonexistent',
        archiveName: 'x.zip',
        hadData: true,
        confirm: () async => false,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: (_) {},
      );
      expect(outcome, RestoreOutcome.cancelled);
    });

    test('unpack fail, нет данных → unpackFailedNoBackup', () async {
      // Валидный backup + traversal-нарушитель: `_isDrBlackFitBackup`
      // пропустит, `_extractZipToDocs` упадёт на traversal.
      final badZip = await makeValidBackupWithTraversal();
      await blockAutoBackups();
      final errors = <String>[];
      final outcome = await run(
        zipPath: badZip.path,
        archiveName: 'bad.zip',
        hadData: false,
        confirm: () async => true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );
      expect(outcome, RestoreOutcome.unpackFailedNoBackup);
      expect(errors, hasLength(1));
      expect(errors.first, contains('Не удалось восстановить'));
    });

    test('unpack fail, авто-бэкап откатил → unpackFailedRolledBack',
        () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      final badZip = await makeValidBackupWithTraversal();
      final errors = <String>[];
      final outcome = await run(
        zipPath: badZip.path,
        archiveName: 'bad.zip',
        hadData: true,
        confirm: () async => true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );
      expect(outcome, RestoreOutcome.unpackFailedRolledBack);
      expect(errors.first, contains('Прежние данные восстановлены'));
    });

    test('unpack fail, откат тоже упал → unpackFailedRollbackFailed',
        () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      // Валидный ZIP — `_isDrBlackFitBackup` пропустит.
      // Распаковка отключена целиком → и первая, и откат false.
      final badZip = await makeValidBackupZip();
      BackupManager.extractZipToDocsProvider = (_, _) async => false;
      final errors = <String>[];
      final outcome = await run(
        zipPath: badZip.path,
        archiveName: 'bad.zip',
        hadData: true,
        confirm: () async => true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );
      expect(outcome, RestoreOutcome.unpackFailedRollbackFailed);
      expect(errors.first, contains('Не удалось и откатить'));
    });

    test('success с авто-бэкапом → success + showInfo', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      final newZip = await makeValidBackupZip();
      final infos = <String>[];
      final outcome = await run(
        zipPath: newZip.path,
        archiveName: 'new.zip',
        hadData: true,
        confirm: () async => true,
        showInfo: infos.add,
        showWarning: (_) {},
        showError: (_) {},
      );
      expect(outcome, RestoreOutcome.success);
      expect(infos, hasLength(1));
      expect(infos.first, contains('Восстановлено'));
      expect(infos.first, contains('Копия прежних данных'));
    });

    test('success без данных (авто-бэкап null) → success', () async {
      final newZip = await makeValidBackupZip();
      await blockAutoBackups();
      final infos = <String>[];
      final warnings = <String>[];
      final outcome = await run(
        zipPath: newZip.path,
        archiveName: 'new.zip',
        hadData: false,
        confirm: () async => true,
        showInfo: infos.add,
        showWarning: warnings.add,
        showError: (_) {},
      );
      expect(outcome, RestoreOutcome.success);
      expect(infos.first, 'Восстановлено из new.zip.');
      expect(warnings, isEmpty);
    });

    test('hadData: true, авто-бэкап не создан → backupFailedBeforeRestore '
        '(раньше был successWithWarning)', () async {
      // Валидный ZIP. Создание auto-backup ломаем занятыми именами;
      // hadData: true → блокировка до распаковки.
      final newZip = await makeValidBackupZip();
      await blockAutoBackups();
      final errors = <String>[];
      final warnings = <String>[];
      final outcome = await run(
        zipPath: newZip.path,
        archiveName: 'new.zip',
        hadData: true,
        confirm: () async => true,
        showInfo: (_) {},
        showWarning: warnings.add,
        showError: errors.add,
      );
      expect(outcome, RestoreOutcome.backupFailedBeforeRestore);
      expect(warnings, isEmpty);
      expect(errors, hasLength(1));
      expect(errors.first, contains('резервную копию'));
    });

    test('reload бросает → reloadFailed', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      final newZip = await makeValidBackupZip();
      final errors = <String>[];
      final outcome = await run(
        zipPath: newZip.path,
        archiveName: 'new.zip',
        hadData: true,
        confirm: () async => true,
        reload: () async => throw Exception('boom'),
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );
      expect(outcome, RestoreOutcome.reloadFailed);
      expect(errors.first, contains('не смогло их прочитать'));
    });

    test('hadData: true, авто-бэкап fail → extractZipToDocs не вызывается',
        () async {
      var extractCalled = false;
      BackupManager.extractZipToDocsProvider = (_, _) async {
        extractCalled = true;
        return true;
      };
      // Валидный ZIP; создание auto-backup ломаем занятыми именами.
      final newZip = await makeValidBackupZip();
      await blockAutoBackups();
      final errors = <String>[];
      final outcome = await run(
        zipPath: newZip.path,
        archiveName: 'x.zip',
        hadData: true,
        confirm: () async => true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );
      expect(outcome, RestoreOutcome.backupFailedBeforeRestore);
      expect(extractCalled, isFalse, reason: 'блокировка до распаковки');
    });

    test('hadData: false, авто-бэкап null → restore продолжается (success)',
        () async {
      final newZip = await makeValidBackupZip();
      await blockAutoBackups();
      final errors = <String>[];
      final infos = <String>[];
      final outcome = await run(
        zipPath: newZip.path,
        archiveName: 'new.zip',
        hadData: false,
        confirm: () async => true,
        showInfo: infos.add,
        showWarning: (_) {},
        showError: errors.add,
      );
      expect(outcome, RestoreOutcome.success);
      expect(outcome, isNot(RestoreOutcome.backupFailedBeforeRestore));
      expect(errors, isEmpty);
      expect(infos.first, 'Восстановлено из new.zip.');
    });

    test('hadData: true, авто-бэкап успешен → restore продолжается',
        () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      final newZip = await makeValidBackupZip();
      final outcome = await run(
        zipPath: newZip.path,
        archiveName: 'new.zip',
        hadData: true,
        confirm: () async => true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: (_) {},
      );
      expect(outcome, RestoreOutcome.success);
      expect(outcome, isNot(RestoreOutcome.backupFailedBeforeRestore));
    });

    test('traversal ZIP, hadData: false → unpackFailedNoBackup',
        () async {
      // Валидный backup + traversal: `_isDrBlackFitBackup` пропустит,
      // `_extractZipToDocs` упадёт на traversal.
      final zip = await makeValidBackupWithTraversal();
      await blockAutoBackups();
      final errors = <String>[];
      final outcome = await run(
        zipPath: zip.path,
        archiveName: 'evil.zip',
        hadData: false,
        confirm: () async => true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );
      expect(outcome, RestoreOutcome.unpackFailedNoBackup);
      expect(errors.first, contains('Не удалось восстановить'));
      expect(
        await File('${tempDir.parent.path}/evil.json').exists(),
        isFalse,
      );
    });

    test('traversal ZIP, hadData: true, откат удался → '
        'unpackFailedRolledBack', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      final zip = await makeValidBackupWithTraversal();
      final errors = <String>[];
      final outcome = await run(
        zipPath: zip.path,
        archiveName: 'evil.zip',
        hadData: true,
        confirm: () async => true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );
      expect(outcome, RestoreOutcome.unpackFailedRolledBack);
      expect(errors.first, contains('Прежние данные восстановлены'));
      expect(
        await File('${tempDir.parent.path}/evil.json').exists(),
        isFalse,
      );
    });

    test('traversal ZIP, hadData: true, откат тоже упал → '
        'unpackFailedRollbackFailed', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      // Валидный ZIP — `_isDrBlackFitBackup` пропустит, распаковку
      // отключаем целиком.
      final zip = await makeValidBackupZip();
      BackupManager.extractZipToDocsProvider = (_, _) async => false;
      final errors = <String>[];
      final outcome = await run(
        zipPath: zip.path,
        archiveName: 'evil.zip',
        hadData: true,
        confirm: () async => true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );
      expect(outcome, RestoreOutcome.unpackFailedRollbackFailed);
      expect(errors.first, contains('Не удалось и откатить'));
    });
  });

  group('_tryRestoreFromAnyBackup (multi-backup)', () {
    Future<File> writeBackup(
      String prefix,
      String ts, {
      Map<String, String>? files,
    }) async {
      final archive = Archive();
      for (final e in (files ?? {'workouts.json': '[]'}).entries) {
        final bytes = utf8.encode(e.value);
        archive.addFile(ArchiveFile(e.key, bytes.length, bytes));
      }
      final zipBytes = ZipEncoder().encode(archive);
      final file = File(p.join(tempDir.path, '$prefix$ts.zip'));
      await file.writeAsBytes(zipBytes);
      return file;
    }

    Future<File> writeBadBackup(String prefix, String ts) async {
      final file = File(p.join(tempDir.path, '$prefix$ts.zip'));
      await file.writeAsBytes([1, 2, 3]); // короче 4 байт → не ZIP
      return file;
    }

    test('свежий битый, старый валидный → откат из старого', () async {
      final fresh = await writeBadBackup(
        'backup_pre_restore_', '2026-10-30T12-00-00',
      );
      final old = await writeBackup(
        'backup_pre_restore_', '2026-10-30T10-00-00',
      );

      final restoredPath = await BackupManager
          .tryRestoreFromAnyBackupForTesting(tempDir, 'backup_pre_restore_');

      expect(restoredPath, isNotNull);
      final restored = restoredPath!;
      expect(p.basename(restored), p.basename(old.path));
      expect(p.basename(restored), isNot(p.basename(fresh.path)));
    });

    test('все битые → null', () async {
      await writeBadBackup('backup_pre_restore_', '2026-10-30T10-00-00');
      await writeBadBackup('backup_pre_restore_', '2026-10-30T11-00-00');
      await writeBadBackup('backup_pre_restore_', '2026-10-30T12-00-00');

      final restoredPath = await BackupManager
          .tryRestoreFromAnyBackupForTesting(tempDir, 'backup_pre_restore_');

      expect(restoredPath, isNull);
    });

    test('один битый → null', () async {
      await writeBadBackup('backup_pre_restore_', '2026-10-30T10-00-00');
      final restoredPath = await BackupManager
          .tryRestoreFromAnyBackupForTesting(tempDir, 'backup_pre_restore_');
      expect(restoredPath, isNull);
    });

    test('пул пуст → null', () async {
      final restoredPath = await BackupManager
          .tryRestoreFromAnyBackupForTesting(tempDir, 'backup_pre_restore_');
      expect(restoredPath, isNull);
    });

    test('чужой пул не трогается (свой префикс)', () async {
      // Есть валидный backup_pre_import, но ищем pre_restore.
      await writeBackup('backup_pre_import_', '2026-10-30T10-00-00');
      final restoredPath = await BackupManager
          .tryRestoreFromAnyBackupForTesting(tempDir, 'backup_pre_restore_');
      expect(restoredPath, isNull);
    });

    test('сортировка: свежий первым, суффиксы нарастают', () async {
      // В пуле: свежий_2 (валидный), свежий_1 (битый),
      // без суффикса (валидный).
      // Сортировка по убыванию: свежий_2, свежий_1, без_суффикса.
      // Свежий_2 валидный → возвращается он.
      final fresh2 = await writeBackup(
        'backup_pre_restore_', '2026-10-30T10-00-00_2',
      );
      await writeBadBackup(
        'backup_pre_restore_', '2026-10-30T10-00-00_1',
      );
      await writeBackup(
        'backup_pre_restore_', '2026-10-30T10-00-00',
      );

      final restoredPath = await BackupManager
          .tryRestoreFromAnyBackupForTesting(tempDir, 'backup_pre_restore_');
      expect(restoredPath, isNotNull);
      final restored = restoredPath!;
      expect(p.basename(restored), p.basename(fresh2.path));
    });
  });

  group('performRestoreLocked — invalidBackup', () {
    test('ZIP с фото → invalidBackup, без auto-backup, без reload',
        () async {
      final zipPath = await _createZip(tempDir, {
        'photo.jpg': [0xFF, 0xD8, 0xFF, 0xE0], // JPEG magic
      });

      final errors = <String>[];
      var reloadCalled = false;
      final outcome = await runRestore(
        zipPath: zipPath,
        archiveName: 'photo.zip',
        reload: () async {
          reloadCalled = true;
        },
        confirm: () async => true,
        hadData: true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: (msg) => errors.add(msg),
      );

      expect(outcome, RestoreOutcome.invalidBackup);
      expect(errors.length, 1);
      expect(errors.first, contains('не является резервной копией'));
      expect(errors.first, contains('Данные не изменены'));
      expect(reloadCalled, isFalse);

      // Auto-backup не создан.
      final backups = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('backup_pre_restore_'))
          .toList();
      expect(backups, isEmpty);

      // Мусор в appDocDir не появился.
      expect(
        File('${tempDir.path}/photo.jpg').existsSync(),
        isFalse,
      );
    });

    test('ZIP с книгой и txt → invalidBackup', () async {
      final zipPath = await _createZip(tempDir, {
        'book.epub': [0x50, 0x4B, 0x03, 0x04],
        'chapter1.txt': utf8.encode('Hello, world'),
      });

      final errors = <String>[];
      final outcome = await runRestore(
        zipPath: zipPath,
        archiveName: 'book.zip',
        reload: () async {},
        confirm: () async => true,
        hadData: true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: (msg) => errors.add(msg),
      );

      expect(outcome, RestoreOutcome.invalidBackup);
      expect(errors.length, 1);
      expect(
        File('${tempDir.path}/book.epub').existsSync(),
        isFalse,
      );
      expect(
        File('${tempDir.path}/chapter1.txt').existsSync(),
        isFalse,
      );
    });

    test('пустой ZIP → invalidBackup', () async {
      final zipPath = await _createZip(tempDir, {});

      final errors = <String>[];
      final outcome = await runRestore(
        zipPath: zipPath,
        archiveName: 'empty.zip',
        reload: () async {},
        confirm: () async => true,
        hadData: false, // даже если данных нет — не наш backup
        showInfo: (_) {},
        showWarning: (_) {},
        showError: (msg) => errors.add(msg),
      );

      expect(outcome, RestoreOutcome.invalidBackup);
      expect(errors.length, 1);
    });

    test('ZIP с 9 из 10 JSON (нет app_state.json) → invalidBackup',
        () async {
      final files = _allKnownJsonFiles()
        ..remove(kAppStateFileName);
      final zipPath = await _createZip(tempDir, files);

      final errors = <String>[];
      final outcome = await runRestore(
        zipPath: zipPath,
        archiveName: 'partial.zip',
        reload: () async {},
        confirm: () async => true,
        hadData: false,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: (msg) => errors.add(msg),
      );

      // Проверка «все», не «хотя бы один» — принципиально.
      expect(outcome, RestoreOutcome.invalidBackup);
      expect(errors.length, 1);
    });

    test('ZIP со всеми 10 JSON → success', () async {
      final zipPath = await _createZip(tempDir, _allKnownJsonFiles());

      // Подменяем распаковку и reload — проверяем только, что
      // _isDrBlackFitBackup пропустил и performRestoreLocked дошёл до конца.
      BackupManager.extractZipToDocsProvider =
          (_, _) async => true;
      var reloadCalled = false;

      final infos = <String>[];
      final outcome = await runRestore(
        zipPath: zipPath,
        archiveName: 'valid.zip',
        reload: () async {
          reloadCalled = true;
        },
        confirm: () async => true,
        hadData: false, // без auto-backup — проще
        showInfo: (msg) => infos.add(msg),
        showWarning: (_) {},
        showError: (_) {},
      );

      expect(outcome, RestoreOutcome.success);
      expect(reloadCalled, isTrue);
      expect(infos.length, 1);
      expect(infos.first, contains('Восстановлено'));
    });

    test('обрезанный валидный ZIP → invalidBackup (_isDrBlackFitBackup false)',
        () async {
      // Валидный бэкап, затем обрезаем байты: структура ломается (central
      // directory / хвост файлов), но размер остаётся под лимитом.
      // `_isDrBlackFitBackup` должен отклонить — либо decode упадёт, либо не
      // все 10 JSON останутся на месте → invalidBackup, без reload/auto-backup.
      final full = await makeValidBackupZip();
      final bytes = await full.readAsBytes();
      // Обрезаем половину: центральный каталог / хвост файлов теряются —
      // decode ломается или не все 10 JSON остаются целыми → _isDrBlackFitBackup
      // false. Размер остаётся многократно под лимитом (это не tooLarge).
      final cutAt = bytes.length ~/ 2;

      final truncated = File('${tempDir.path}/truncated_backup.zip');
      await truncated.writeAsBytes(bytes.sublist(0, cutAt));

      var reloadCalled = false;
      final outcome = await runRestore(
        zipPath: truncated.path,
        archiveName: 'truncated_backup.zip',
        reload: () async {
          reloadCalled = true;
        },
        confirm: () async => true,
        hadData: false,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: (_) {},
      );

      expect(outcome, RestoreOutcome.invalidBackup);
      expect(reloadCalled, isFalse);
    });
  });

  // ========== buildZipBytes с pending ==========

  group('buildZipBytes с pending', () {
    test('pending приоритетнее main: в ZIP упакован pending', () async {
      await File('${tempDir.path}/workouts.json')
          .writeAsString('not json');
      // D4: raw main при pending обязан быть подтверждён same-base
      // recovery-артефактом с теми же байтами.
      await File('${tempDir.path}/workouts.corrupt-2026-01-01T10-00-00.json')
          .writeAsString('not json');
      await File(
              '${tempDir.path}/workouts.json.recovery-pending.json')
          .writeAsString('[{"id":1,"note":"pending-data"}]');

      final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
      expect(bytes, isNotNull);

      final archive = ZipDecoder().decodeBytes(bytes!);
      final workouts = archive.files
          .firstWhere((f) => f.name == 'workouts.json');
      final content = utf8.decode(workouts.content as List<int>);
      expect(content, contains('pending-data'));
      expect(content, isNot(contains('not json')));
    });

    test('hasRealDataFile учитывает pending: main отсутствует, '
        'pending есть → не null', () async {
      // Только pending, никаких других файлов.
      await File(
              '${tempDir.path}/workouts.json.recovery-pending.json')
          .writeAsString('[{"id":1}]');

      final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
      expect(bytes, isNotNull,
          reason: 'pending = реальные данные, не «бэкапить нечего»');

      final archive = ZipDecoder().decodeBytes(bytes!);
      expect(
        archive.files.any((f) => f.name == 'workouts.json'),
        isTrue,
      );
    });

    test('без pending — main как раньше (sanity)', () async {
      await File('${tempDir.path}/workouts.json')
          .writeAsString('[{"id":1,"note":"main-data"}]');

      final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
      final archive = ZipDecoder().decodeBytes(bytes!);
      final workouts = archive.files
          .firstWhere((f) => f.name == 'workouts.json');
      final content = utf8.decode(workouts.content as List<int>);
      expect(content, contains('main-data'));
    });
  });

  // ========== buildZipBytes: legacy, артефакты, D4 fail-closed ==========

  group('buildZipBytes: legacy/артефакты/D4', () {
    const badBytes = [0x5B, 0x7B, 0xFF, 0xFE, 0x7D, 0x5D];

    Future<void> writeFile(String name, List<int> bytes) =>
        File('${tempDir.path}/$name').writeAsBytes(bytes);

    Future<Map<String, List<int>>> zipEntries() async {
      final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
      expect(bytes, isNotNull);
      final archive = ZipDecoder().decodeBytes(bytes!);
      return {
        for (final f in archive.files)
          if (f.isFile) f.name: f.content as List<int>,
      };
    }

    Future<bool> isPosixNonRoot() async {
      if (Platform.isWindows) return false;
      final uid = Platform.isLinux
          ? (await Process.run('id', ['-u'])).stdout.toString().trim()
          : '';
      return uid != '0';
    }

    test('только corrupt main-копия (main/pending нет) → backup не null, '
        'workouts.json = байты копии', () async {
      final copyBytes = utf8.encode('[{"id":1,"legacy":"copy"}]');
      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-00.json',
        copyBytes,
      );

      final entries = await zipEntries();
      expect(entries['workouts.json'], copyBytes);
      expect(
        entries['workouts.corrupt-2026-01-01T10-00-00.json'],
        copyBytes,
      );
    });

    test('приоритет источника: pending > main > main-corrupt > '
        'pending-corrupt', () async {
      await writeFile(
        'workouts.recovery-pending.corrupt-2026-01-01T10-00-00.json',
        utf8.encode('PC'),
      );
      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-01.json',
        utf8.encode('MC'),
      );
      // main/pending отсутствуют → приоритет main-corrupt над
      // pending-corrupt.
      var entries = await zipEntries();
      expect(utf8.decode(entries['workouts.json']!), 'MC');

      await writeFile(
        'workouts.json',
        utf8.encode('[{"id":1,"main":true}]'),
      );
      entries = await zipEntries();
      expect(
        utf8.decode(entries['workouts.json']!),
        contains('"main":true'),
      );

      await writeFile(
        'workouts.json.recovery-pending.json',
        utf8.encode('[{"id":2,"pending":true}]'),
      );
      entries = await zipEntries();
      expect(
        utf8.decode(entries['workouts.json']!),
        contains('"pending":true'),
      );
      // main валиден → подтверждение raw main не требуется; копии —
      // best-effort артефакты.
      expect(
        entries.keys,
        containsAll([
          'workouts.corrupt-2026-01-01T10-00-01.json',
          'workouts.recovery-pending.corrupt-2026-01-01T10-00-00.json',
        ]),
      );

      await File('${tempDir.path}/workouts.json').delete();
      await File('${tempDir.path}/workouts.json.recovery-pending.json')
          .delete();
      entries = await zipEntries();
      expect(utf8.decode(entries['workouts.json']!), 'MC');

      await File('${tempDir.path}/workouts.corrupt-2026-01-01T10-00-01.json')
          .delete();
      entries = await zipEntries();
      expect(utf8.decode(entries['workouts.json']!), 'PC');
    });

    test('выбор свежей копии по timestamp/path, не по полному имени',
        () async {
      // Одинаковый timestamp: _10 vs _2 → path tie-break выбирает _2.
      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-00_10.json',
        utf8.encode('A'),
      );
      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-00_2.json',
        utf8.encode('B'),
      );
      var entries = await zipEntries();
      expect(utf8.decode(entries['workouts.json']!), 'B');

      // Более новый timestamp выбирается даже при «меньшем» имени.
      await writeFile(
        'workouts.corrupt-2026-01-01T09-59-59_99.json',
        utf8.encode('OLD'),
      );
      await writeFile(
        'workouts.corrupt-2026-12-31T23-59-59_0.json',
        utf8.encode('NEW'),
      );
      entries = await zipEntries();
      expect(utf8.decode(entries['workouts.json']!), 'NEW');

      // Невалидный timestamp (epoch 0) не выбирается как свежий.
      await writeFile(
        'workouts.corrupt-not-a-timestamp.json',
        utf8.encode('INVALID'),
      );
      entries = await zipEntries();
      expect(utf8.decode(entries['workouts.json']!), 'NEW');

      // pending-corrupt — те же правила со своим префиксом.
      for (final f in tempDir.listSync().whereType<File>()) {
        final n = f.path.split(RegExp(r'[\\/]')).last;
        if (n.startsWith('workouts.corrupt-')) await f.delete();
      }
      await writeFile(
        'workouts.recovery-pending.corrupt-2026-01-01T10-00-00_10.json',
        utf8.encode('PA'),
      );
      await writeFile(
        'workouts.recovery-pending.corrupt-2026-01-01T10-00-00_2.json',
        utf8.encode('PB'),
      );
      entries = await zipEntries();
      expect(utf8.decode(entries['workouts.json']!), 'PB');
    });

    test('corrupt-артефакты (main и pending) в ZIP; .applied-* и .tmp — '
        'нет', () async {
      await writeFile('workouts.json', utf8.encode('[{"id":1}]'));
      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-00.json',
        utf8.encode('M'),
      );
      await writeFile(
        'workouts.recovery-pending.corrupt-2026-01-01T10-00-00.json',
        utf8.encode('P'),
      );
      await writeFile(
        'workouts.applied-2026-01-01T10-00-00.json',
        utf8.encode('AP'),
      );
      await writeFile(
        'workouts.corrupt-2026-02-02T10-00-00.json.tmp',
        utf8.encode('TMP'),
      );

      final entries = await zipEntries();
      expect(
        entries.keys,
        contains('workouts.corrupt-2026-01-01T10-00-00.json'),
      );
      expect(
        entries.keys,
        contains('workouts.recovery-pending.corrupt-2026-01-01T10-00-00.json'),
      );
      expect(
        entries.keys,
        isNot(contains('workouts.applied-2026-01-01T10-00-00.json')),
      );
      expect(entries.keys.any((n) => n.endsWith('.tmp')), isFalse);
    });

    test('только recovery-артефакты (.pre-*/.resolved-*), без '
        'main/pending/corrupt → backup не null, артефакт в ZIP', () async {
      await writeFile(
        'workouts.pre-skip-save-2026-01-01T10-00-00.json',
        utf8.encode('PRE'),
      );
      await writeFile(
        'workouts.resolved-2026-01-01T10-00-00.json',
        utf8.encode('RES'),
      );

      final entries = await zipEntries();
      expect(
        entries.keys,
        contains('workouts.pre-skip-save-2026-01-01T10-00-00.json'),
      );
      expect(
        entries.keys,
        contains('workouts.resolved-2026-01-01T10-00-00.json'),
      );
      expect(entries['workouts.json'], utf8.encode('[]'));
    });

    test('pending-corrupt-only даёт backup (не null) и слот = его байты',
        () async {
      await writeFile(
        'workouts.recovery-pending.corrupt-2026-01-01T10-00-00.json',
        utf8.encode('PC'),
      );
      final entries = await zipEntries();
      expect(utf8.decode(entries['workouts.json']!), 'PC');
    });

    // ---- raw main fail-closed (D4) ----

    test('pending + битый main без копии → StateError', () async {
      await writeFile('workouts.json', badBytes);
      await writeFile(
        'workouts.json.recovery-pending.json',
        utf8.encode('[{"id":1}]'),
      );
      await expectLater(
        BackupManager.buildZipBytesForTesting(tempDir),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('workouts'),
          ),
        ),
      );
    });

    test('pending + битый main + копия с теми же байтами → pending в '
        'слоте и raw main отдельным entry', () async {
      final pendingBytes = utf8.encode('[{"id":1,"pending":true}]');
      await writeFile('workouts.json', badBytes);
      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-00.json',
        badBytes,
      );
      await writeFile('workouts.json.recovery-pending.json', pendingBytes);

      final entries = await zipEntries();
      expect(entries['workouts.json'], pendingBytes);
      expect(
        entries['workouts.corrupt-2026-01-01T10-00-00.json'],
        badBytes,
      );
    });

    test('pending + битый main + устаревшая копия с другими байтами → '
        'StateError', () async {
      await writeFile('workouts.json', badBytes);
      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-00.json',
        utf8.encode('OLD'),
      );
      await writeFile(
        'workouts.json.recovery-pending.json',
        utf8.encode('[{"id":1}]'),
      );
      await expectLater(
        BackupManager.buildZipBytesForTesting(tempDir),
        throwsA(isA<StateError>()),
      );
    });

    test('бюджет артефактов: наполнитель 7 МБ вытесняет нужную копию 2 МБ '
        '→ StateError', () async {
      await writeFile('workouts.json', badBytes);
      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-00.json',
        List<int>.filled(2 * 1024 * 1024, 1),
      );
      await writeFile(
        'workouts.json.recovery-pending.json',
        utf8.encode('[{"id":1}]'),
      );
      // Имя сортируется раньше `workouts.corrupt-` ('0' < 'w').
      await writeFile(
        '0000.pre-skip-save-2026-01-01T10-00-00.json',
        List<int>.filled(7 * 1024 * 1024, 2),
      );
      await expectLater(
        BackupManager.buildZipBytesForTesting(tempDir),
        throwsA(isA<StateError>()),
      );
    });

    test('одинаковые байты в артефакте чужого base не засчитываются',
        () async {
      await writeFile('workouts.json', badBytes);
      await writeFile(
        'workouts.json.recovery-pending.json',
        utf8.encode('[{"id":1}]'),
      );
      await writeFile(
        'profiles.pre-skip-save-2026-01-01T10-00-00.json',
        badBytes,
      );
      await expectLater(
        BackupManager.buildZipBytesForTesting(tempDir),
        throwsA(isA<StateError>()),
      );

      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-00.json',
        badBytes,
      );
      final entries = await zipEntries();
      expect(entries['workouts.json'], utf8.encode('[{"id":1}]'));
      expect(
        entries['workouts.corrupt-2026-01-01T10-00-00.json'],
        badBytes,
      );
    });

    test('pending + валидный main — успех без требования raw main',
        () async {
      final mainBytes = utf8.encode('[{"id":1,"main":true}]');
      final pendingBytes = utf8.encode('[{"id":2,"pending":true}]');
      await writeFile('workouts.json', mainBytes);
      await writeFile('workouts.json.recovery-pending.json', pendingBytes);

      final entries = await zipEntries();
      expect(entries['workouts.json'], pendingBytes);
    });

    // ---- legacy: main отсутствует + pending + старые копии ----

    test('legacy: main нет + pending + .corrupt-* → успех, выбранная '
        'копия отдельным entry', () async {
      final pendingBytes = utf8.encode('[{"id":1,"pending":true}]');
      final oldBytes = utf8.encode('[{"id":0,"old":true}]');
      await writeFile('workouts.json.recovery-pending.json', pendingBytes);
      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-00.json',
        oldBytes,
      );

      final entries = await zipEntries();
      expect(entries['workouts.json'], pendingBytes);
      expect(
        entries['workouts.corrupt-2026-01-01T10-00-00.json'],
        oldBytes,
      );
    });

    test('legacy: main нет + pending + only pendingCorrupt → успех, '
        'выбранная pendingCorrupt отдельным entry', () async {
      final pendingBytes = utf8.encode('[{"id":1}]');
      final oldBytes = utf8.encode('POLD');
      await writeFile('workouts.json.recovery-pending.json', pendingBytes);
      await writeFile(
        'workouts.recovery-pending.corrupt-2026-01-01T10-00-00.json',
        oldBytes,
      );

      final entries = await zipEntries();
      expect(entries['workouts.json'], pendingBytes);
      expect(
        entries['workouts.recovery-pending.corrupt-2026-01-01T10-00-00.json'],
        oldBytes,
      );
    });

    test('свежий pending без старых копий — подтверждение не требуется',
        () async {
      final pendingBytes = utf8.encode('[{"id":1}]');
      await writeFile('workouts.json.recovery-pending.json', pendingBytes);

      final entries = await zipEntries();
      expect(entries['workouts.json'], pendingBytes);
    });

    test('legacy + бюджет: выбранная копия 2 МБ вытесняется → StateError',
        () async {
      await writeFile(
        'workouts.json.recovery-pending.json',
        utf8.encode('[{"id":1}]'),
      );
      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-00.json',
        List<int>.filled(2 * 1024 * 1024, 1),
      );
      await writeFile(
        '0000.pre-skip-save-2026-01-01T10-00-00.json',
        List<int>.filled(7 * 1024 * 1024, 2),
      );
      await expectLater(
        BackupManager.buildZipBytesForTesting(tempDir),
        throwsA(isA<StateError>()),
      );
    });

    test('legacy: одинаковые байты в чужом base не заменяют выбранную '
        'workouts-копию', () async {
      await writeFile(
        'workouts.json.recovery-pending.json',
        utf8.encode('[{"id":1}]'),
      );
      final copyBytes = List<int>.filled(300 * 1024, 7);
      await writeFile(
        'workouts.corrupt-2026-01-01T10-00-00.json',
        copyBytes,
      );
      // Чужая таблица с теми же байтами и сортируется раньше.
      await writeFile('profiles.corrupt-2026-01-01T10-00-00.json', copyBytes);
      // Наполнитель 7.5 МБ: помещается сам, оставляет место только на
      // одну 300-КБ копию (profiles сортируется раньше workouts).
      await writeFile(
        '0000.pre-skip-save-2026-01-01T10-00-00.json',
        List<int>.filled(7680 * 1024, 9),
      );
      await expectLater(
        BackupManager.buildZipBytesForTesting(tempDir),
        throwsA(isA<StateError>()),
      );
    });

    test('несколько копий с разными байтами: все — артефакты, слот = '
        'самая свежая, ни одна не удаляется', () async {
      await writeFile(
        'workouts.corrupt-2025-01-01T00-00-00.json',
        utf8.encode('A'),
      );
      await writeFile(
        'workouts.corrupt-2026-01-01T00-00-00.json',
        utf8.encode('B'),
      );
      final entries = await zipEntries();

      expect(utf8.decode(entries['workouts.json']!), 'B');
      expect(
        entries.keys,
        containsAll([
          'workouts.corrupt-2025-01-01T00-00-00.json',
          'workouts.corrupt-2026-01-01T00-00-00.json',
        ]),
      );
      expect(utf8.decode(entries['workouts.corrupt-2025-01-01T00-00-00.json']!),
          'A');
      expect(utf8.decode(entries['workouts.corrupt-2026-01-01T00-00-00.json']!),
          'B');
      // Ни одна копия не удалена с диска.
      expect(
        tempDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path
                .split(RegExp(r'[\\/]'))
                .last
                .startsWith('workouts.corrupt-'))
            .length,
        2,
      );
    });

    test('POSIX non-root: main не читается при pending → отказ', () async {
      if (!await isPosixNonRoot()) return;
      final main = File('${tempDir.path}/workouts.json');
      await main.writeAsString('[]');
      await writeFile(
        'workouts.json.recovery-pending.json',
        utf8.encode('[{"id":1}]'),
      );
      await Process.run('chmod', ['000', main.path]);
      try {
        await expectLater(
          BackupManager.buildZipBytesForTesting(tempDir),
          throwsA(isA<StateError>()),
        );
      } finally {
        await Process.run('chmod', ['644', main.path]);
      }
    });

    test('POSIX non-root: выбранная corrupt-копия не читается → отказ, '
        'не подменяется более старой', () async {
      if (!await isPosixNonRoot()) return;
      await writeFile(
        'workouts.json.recovery-pending.json',
        utf8.encode('[{"id":1}]'),
      );
      final older = File(
        '${tempDir.path}/workouts.corrupt-2025-01-01T10-00-00.json',
      );
      final chosen = File(
        '${tempDir.path}/workouts.corrupt-2026-01-01T10-00-00.json',
      );
      await older.writeAsString('OLDER');
      await chosen.writeAsString('CHOSEN');
      await Process.run('chmod', ['000', chosen.path]);
      try {
        await expectLater(
          BackupManager.buildZipBytesForTesting(tempDir),
          throwsA(isA<StateError>()),
        );
      } finally {
        await Process.run('chmod', ['644', chosen.path]);
      }
    });
  });

  // ========== performRestoreLocked — pendingRecoveryExists ==========

  group('performRestoreLocked — pendingRecoveryExists', () {
    test('hasPendingRecovery: true → pendingRecoveryExists (confirm уже '
        'выполнен внешней обёрткой), auto-backup не создаётся', () async {
      final zipPath = await _createZip(tempDir, _allKnownJsonFiles());
      var confirmCalled = false;
      var reloadCalled = false;
      final errors = <String>[];

      final outcome = await runRestore(
        zipPath: zipPath,
        archiveName: 'x.zip',
        reload: () async { reloadCalled = true; },
        confirm: () async { confirmCalled = true; return true; },
        hadData: true,
        hasPendingRecovery: true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );

      expect(outcome, RestoreOutcome.pendingRecoveryExists);
      // Внешняя UI-обёртка подтверждает до захвата lease; locked-ядро
      // перечитывает pending под lease и отказывает до auto-backup.
      expect(confirmCalled, isTrue);
      expect(reloadCalled, isFalse);
      expect(errors, hasLength(1));
      expect(errors.first, contains('pending'));
      expect(
        tempDir.listSync().whereType<File>()
            .any((f) => f.path.contains('backup_pre_restore_')),
        isFalse,
        reason: 'auto-backup не создаётся',
      );
    });

    test('hasPendingRecovery: false → restore идёт обычным путём '
        '(sanity)', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('[]');
      final zipPath = await _createZip(tempDir, _allKnownJsonFiles());
      BackupManager.extractZipToDocsProvider = (_, _) async => true;

      final outcome = await runRestore(
        zipPath: zipPath,
        archiveName: 'x.zip',
        reload: () async {},
        confirm: () async => true,
        hadData: true,
        hasPendingRecovery: false,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: (_) {},
      );

      expect(outcome, RestoreOutcome.success);
    });

    test('pendingRecoveryExists имеет приоритет над invalidBackup',
        () async {
      // ZIP вообще не наш (нет 10 JSON), но pending — первая проверка.
      final zipPath = await _createZip(tempDir, {'only.txt': [1]});
      final errors = <String>[];

      final outcome = await runRestore(
        zipPath: zipPath,
        archiveName: 'x.zip',
        reload: () async {},
        confirm: () async => true,
        hadData: false,
        hasPendingRecovery: true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );

      expect(outcome, RestoreOutcome.pendingRecoveryExists);
      expect(errors.first, contains('pending'));
    });
  });

  test('extractZipToDocs создаёт подпапку icons и распаковывает вложенные файлы',
      () async {
    // 1. ZIP в памяти: один файл внутри папки icons/
    final archive = Archive();
    final fileContent = [1, 2, 3, 4];
    archive.addFile(
      ArchiveFile('icons/icon_test.png', fileContent.length, fileContent),
    );
    final zipBytes = ZipEncoder().encode(archive);

    final zipFile = File('${tempDir.path}/test_backup.zip');
    await zipFile.writeAsBytes(zipBytes);

    // 2. Вызываем РЕАЛЬНУЮ распаковку через публичный провайдер.
    //    По умолчанию extractZipToDocsProvider == _extractZipToDocs.
    final result = await BackupManager.extractZipToDocsProvider(
      File(zipFile.path),
      tempDir,
    );

    // 3. Проверяем результат
    expect(result, isTrue, reason: 'Распаковка должна пройти успешно');

    final extractedFile = File('${tempDir.path}/icons/icon_test.png');
    expect(
      await extractedFile.exists(),
      isTrue,
      reason: 'Файл должен быть извлечён в подпапку icons/',
    );
    expect(await extractedFile.readAsBytes(), fileContent);
  });

  group('performRestoreLocked — tooLarge', () {
    /// Создаёт файл разреженного размера [bytes] — без записи байтов
    /// на диск (`truncate`), как в тесте «превышение лимита размера».
    Future<File> sparseFile(String name, int bytes) async {
      final file = File('${tempDir.path}/$name');
      final raf = await file.open(mode: FileMode.write);
      await raf.truncate(bytes);
      await raf.close();
      return file;
    }

    test('файл больше лимита → tooLarge, без auto-backup и reload',
        () async {
      final bigFile = await sparseFile(
        'big_backup.zip',
        kMaxImportFileSizeBytes + 1,
      );

      final errors = <String>[];
      var reloadCalled = false;

      final outcome = await runRestore(
        zipPath: bigFile.path,
        archiveName: 'big_backup.zip',
        reload: () async => reloadCalled = true,
        confirm: () async => true,
        hadData: true,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );

      expect(outcome, RestoreOutcome.tooLarge);
      expect(errors, hasLength(1));
      expect(errors.first, contains('слишком большой'));
      expect(errors.first, contains('Данные не изменены'));
      expect(reloadCalled, isFalse);
      // Отказ до авто-бэкапа: лишний backup_pre_restore_* не создан.
      expect(
        tempDir.listSync().where(
              (e) => e.path.contains('backup_pre_restore_'),
            ),
        isEmpty,
      );
    });

    test('файл ровно на границе лимита → не tooLarge (invalidBackup)',
        () async {
      final boundaryFile = await sparseFile(
        'boundary_backup.zip',
        kMaxImportFileSizeBytes,
      );

      final outcome = await runRestore(
        zipPath: boundaryFile.path,
        archiveName: 'boundary_backup.zip',
        reload: () async {},
        confirm: () async => true,
        hadData: false,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: (_) {},
      );

      // Не ZIP — отсекает _isDrBlackFitBackup, а не проверка размера.
      expect(outcome, RestoreOutcome.invalidBackup);
    });

    test('файл исчез (length() бросает) → invalidBackup, не падение',
        () async {
      final missing = File('${tempDir.path}/missing_backup.zip');

      final outcome = await runRestore(
        zipPath: missing.path,
        archiveName: 'missing_backup.zip',
        reload: () async {},
        confirm: () async => true,
        hadData: false,
        showInfo: (_) {},
        showWarning: (_) {},
        showError: (_) {},
      );

      // try/catch вокруг File.length() → падаем в прежнюю ветку
      // _isDrBlackFitBackup, которая тоже ловит ошибку и даёт false.
      expect(outcome, RestoreOutcome.invalidBackup);
    });
  });
}

/// Создаёт ZIP с заданными файлами в [dir] и возвращает путь.
Future<String> _createZip(
  Directory dir,
  Map<String, List<int>> files,
) async {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(
      ArchiveFile(entry.key, entry.value.length, entry.value),
    );
  }
  final bytes = ZipEncoder().encode(archive);
  final path = '${dir.path}/test_'
      '${DateTime.now().microsecondsSinceEpoch}.zip';
  await File(path).writeAsBytes(bytes);
  return path;
}

/// Пустые `[]` под всеми 10 именами из [kKnownJsonFiles] — валидный
/// «набор» для `_isDrBlackFitBackup` (проверяются только имена, не
/// содержимое).
Map<String, List<int>> _allKnownJsonFiles() => {
      for (final name in kKnownJsonFiles) name: utf8.encode('[]'),
    };