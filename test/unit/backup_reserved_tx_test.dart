import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/utils/backup_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Future<Directory> Function() originalProvider;

  setUp(() async {
    originalProvider = BackupManager.appDocDirProvider;
    BackupManager.reset();
    BackupManager.appDocDirProvider = () async => tempDir;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_zip_tx_');
    BackupManager.appDocDirProvider = () async => tempDir;
  });

  tearDown(() async {
    BackupManager.reset();
    BackupManager.appDocDirProvider = originalProvider;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<String> makeZip(List<String> extraNames) async {
    final archive = Archive();
    for (final name in kKnownJsonFiles) {
      final bytes = utf8.encode('[]');
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }
    for (final name in extraNames) {
      final bytes = utf8.encode('{}');
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }
    final bytes = ZipEncoder().encode(archive);
    final path = '${tempDir.path}/archive_${extraNames.length}.zip';
    await File(path).writeAsBytes(bytes);
    return path;
  }

  test('чистая функция: алиасы .drblackfit_tx', () {
    const reservedAlways = [
      '.drblackfit_tx/tx-evil/manifest.json',
      './.drblackfit_tx/tx-evil/manifest.json',
      '.DrBlackFit_Tx/tx-evil/manifest.json',
      '.drblackfit_tx\\tx-evil\\manifest.json',
      '.drblackfit_tx/',
    ];
    for (final name in reservedAlways) {
      expect(
        BackupManager.isReservedTxNameForTesting(name, isWindows: true),
        isTrue,
        reason: 'windows: $name',
      );
      expect(
        BackupManager.isReservedTxNameForTesting(name, isWindows: false),
        isTrue,
        reason: 'posix: $name',
      );
    }
    const windowsOnly = [
      '.drblackfit_tx./tx-evil/manifest.json',
      '.drblackfit_tx /tx-evil/manifest.json',
      'nested/.drblackfit_tx./x',
      '.drblackfit_tx:stream/x',
      'ordinary/ad:x',
    ];
    for (final name in windowsOnly) {
      expect(
        BackupManager.isReservedTxNameForTesting(name, isWindows: true),
        isTrue,
        reason: 'windows alias: $name',
      );
    }
    expect(
      BackupManager.isReservedTxNameForTesting(
        '.drblackfit_tx./x',
        isWindows: false,
      ),
      isFalse,
    );
    expect(
      BackupManager.isReservedTxNameForTesting(
        'workouts.json',
        isWindows: true,
      ),
      isFalse,
    );
    expect(
      BackupManager.isReservedTxNameForTesting(
        'icons/x.png',
        isWindows: false,
      ),
      isFalse,
    );
  });

  test('архив с любым алиасом отклоняется целиком до распаковки', () async {
    // Исходные данные на диске — не должны измениться.
    await File('${tempDir.path}/$kWorkoutsFileName')
        .writeAsString('[{"id":1}]');
    final before = await File(
      '${tempDir.path}/$kWorkoutsFileName',
    ).readAsBytes();
    final extras = <String>[
      '.drblackfit_tx/tx-evil/manifest.json',
      './.drblackfit_tx/tx-evil/manifest.json',
      '.DrBlackFit_Tx/tx-evil/manifest.json',
      '.drblackfit_tx\\tx-evil\\manifest.json',
      '.drblackfit_tx./tx-evil/manifest.json',
      '.drblackfit_tx /tx-evil/manifest.json',
    ];
    for (final extra in extras) {
      final zip = await makeZip([extra]);
      expect(
        await BackupManager.isDrBlackFitBackupForTesting(zip),
        isFalse,
        reason: extra,
      );
      expect(
        await BackupManager.restoreFromZip(zip),
        isFalse,
        reason: 'extract: $extra',
      );
      expect(
        await File('${tempDir.path}/$kWorkoutsFileName').readAsBytes(),
        before,
        reason: 'данные не изменены: $extra',
      );
      expect(await Directory('${tempDir.path}/.drblackfit_tx').exists(), isFalse);
      final staging = tempDir
          .listSync()
          .where((e) => e.path.contains('.staging_extract_'))
          .toList();
      expect(staging, isEmpty, reason: 'staging убран: $extra');
    }
  });

  test('обычный валидный архив по-прежнему валиден и распаковывается',
      () async {
    final zip = await makeZip(const []);
    expect(await BackupManager.isDrBlackFitBackupForTesting(zip), isTrue);
    await File('${tempDir.path}/$kWorkoutsFileName').writeAsString('[old]');
    expect(await BackupManager.restoreFromZip(zip), isTrue);
    expect(
      await File('${tempDir.path}/$kWorkoutsFileName').readAsString(),
      '[]',
    );
  });

  test('собранный приложением backup не содержит .drblackfit_tx', () async {
    await File('${tempDir.path}/$kWorkoutsFileName').writeAsString('[]');
    final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
    expect(bytes, isNotNull);
    final archive = ZipDecoder().decodeBytes(bytes!);
    for (final file in archive) {
      expect(
        BackupManager.isReservedTxNameForTesting(
          file.name,
          isWindows: true,
        ),
        isFalse,
        reason: file.name,
      );
      expect(
        BackupManager.isReservedTxNameForTesting(
          file.name,
          isWindows: false,
        ),
        isFalse,
        reason: file.name,
      );
    }
  });
}
