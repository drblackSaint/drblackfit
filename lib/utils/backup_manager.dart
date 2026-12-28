import 'dart:io';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'file_picker_provider.dart';

import 'package:path/path.dart' as p;

import '../constants.dart';
import '../data/storage_recovery_registry.dart';
import '../data/storage_write_gate.dart';
import '../repositories/app_data_store.dart';
import '../widgets/confirm_restore_dialog.dart';
import 'message_notifier.dart';
import 'zip_guard.dart';
import 'zip_signature.dart';
import 'timestamp.dart';

/// Итог выполнения тестируемого ядра `restore()`.
///
/// Введён для явной проверки в unit-тестах: каждая ветка
/// [BackupManager.performRestoreLocked] возвращает один из вариантов,
/// и тест проверяет и outcome, и вызванный колбэк (`showInfo` /
/// `showWarning` / `showError`).
enum RestoreOutcome {
  cancelled,
  success,

  /// **Устарел.** Раньше возвращался, когда `hadData: true`, а
  /// авто-бэкап создать не удалось, но restore всё равно прошёл.
  /// Теперь этот случай ловится **до** распаковки и возвращает
  /// [backupFailedBeforeRestore]. Оставлен для совместимости UI
  /// (switch по исходу), в коде не возвращается.
  successWithWarning,
  unpackFailedRolledBack,
  unpackFailedRollbackFailed,
  unpackFailedNoBackup,
  reloadFailed,

  /// `hadData: true`, авто-бэкап создать не удалось — restore
  /// отменён **до** распаковки. Данные не тронуты. Отдельный исход
  /// (а не `unpackFailedNoBackup`), потому что разное поведение
  /// (данные не тронуты vs. попытка распаковки была), разные
  /// сообщения, разные тесты.
  backupFailedBeforeRestore,

  /// Файл, выбранный пользователем, не является резервной копией
  /// DrBlackFit: в нём нет **всех** файлов из [kKnownJsonFiles].
  ///
  /// Возвращается **до** создания auto-backup и до распаковки.
  /// Данные не тронуты, `appDocDir` не модифицирован, лишний
  /// `backup_pre_restore_*` не создан. Текст ошибки показывается
  /// внутри `performRestoreLocked` — UI-обёртка `restore()` исход
  /// не разбирает.
  invalidBackup,

  /// У пользователя есть pending (`<file>.recovery-pending.json`):
  /// несохранённые изменения после повреждения. Restore загрузил бы
  /// pending вместо восстановленных данных — пользователь увидел бы
  /// «Восстановлено», а данные остались бы старые. Отказ до `confirm`,
  /// данные не тронуты, auto-backup не создаётся.
  pendingRecoveryExists,

  /// Файл, выбранный пользователем, больше [kMaxImportFileSizeBytes].
  ///
  /// Отдельно от [invalidBackup]: файл может быть валидной копией
  /// DrBlackFit, но не проходит лимит размера. Пользователю показывается
  /// «файл слишком большой», а не «это не наша копия». Отказ до
  /// auto-backup и до распаковки, данные не тронуты.
  tooLarge,

  /// Хранилище заблокировано барьером (cache/prepared) или каталог
  /// store не совпадает с фактическим — restore ничего не менял.
  storageBlocked,
}

/// Вид сообщения, которое locked-ядро restore возвращает как данные
/// (показывается внешней UI-обёрткой уже после освобождения lease).
enum RestoreMessageKind { info, warning, error }

final class RestoreMessage {
  final RestoreMessageKind kind;
  final String text;

  const RestoreMessage(this.kind, this.text);
}

/// Результат locked-ядра restore: исход + сообщения-данные.
final class RestoreExecution {
  final RestoreOutcome outcome;
  final List<RestoreMessage> messages;

  const RestoreExecution({
    required this.outcome,
    this.messages = const [],
  });
}

class BackupManager {
  static const int _maxAutoBackups = 3;

  /// Текст «пользователь отменил share». Единственный результат
  /// `backup()`, означающий отмену, а не ошибку и не успех.
  static const String kBackupCancelledMessage =
      'Сохранение отменено пользователем.';

  static const List<String> _dataFiles = [
    kWorkoutsFileName,
    kExercisesFileName,
    kCategoriesFileName,
    kSettingsFileName,
    kTrainingDayFileName,
    kMeasurementCategoriesFileName,
    kMeasurementsFileName,
    kDayCategoriesFileName,
    kProfilesFileName,
    kAppStateFileName,
  ];

  // ========== DI-провайдеры (для тестов) ==========

  @visibleForTesting
  static Future<Directory> Function() appDocDirProvider =
      getApplicationDocumentsDirectory;

  @visibleForTesting
  static Future<Directory> Function() tempDirProvider = getTemporaryDirectory;

  /// Тестовый hook: вызывается внутри lease во время сборки ZIP.
  @visibleForTesting
  static Future<void> Function()? debugOnBuild;

  @visibleForTesting
  static void reset() {
    appDocDirProvider = getApplicationDocumentsDirectory;
    tempDirProvider = getTemporaryDirectory;
    debugOnBuild = null;
    pickFileProvider = FilePicker.pickFile;
    shareProvider = (params) => SharePlus.instance.share(params);
    confirmRestoreProvider = showConfirmRestoreDialog;
  }

  @visibleForTesting
  static Future<PlatformFile?> Function() pickFileProvider = () =>
      FilePickerProvider.pickFile(
        dialogTitle: 'Выберите файл резервной копии',
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );

  @visibleForTesting
  static Future<ShareResult> Function(ShareParams) shareProvider = (params) =>
      SharePlus.instance.share(params);

  /// Провайдер подтверждения restore (по умолчанию — реальный диалог).
  /// Тестам позволяет удерживать «диалог» на Completer и проверять порядок
  /// confirm → lease → locked-ядро → сообщения.
  @visibleForTesting
  static Future<bool> Function({
    required BuildContext context,
    required String archiveName,
    required String currentProfileName,
    required int activeWorkoutsCount,
    required int activeMeasurementsCount,
    required int activeTrainingDaysCount,
    required int profilesCount,
    required int exercisesCount,
  }) confirmRestoreProvider = showConfirmRestoreDialog;

  /// Провайдер распаковки. По умолчанию — [_extractZipToDocs].
  /// Подменяется в тестах, когда нужно воспроизвести сбой распаковки
  /// (например, при проверке ветки отката).
  @visibleForTesting
  static Future<bool> Function(File zip, Directory dest)
  extractZipToDocsProvider = _extractZipToDocs;

  /// Фактический каталог документов для оркестраторов: явный (канонический
  /// store.storageDirectory) или провайдер по умолчанию.
  static Future<Directory> resolveAppDocDir({Directory? dir}) async =>
      dir ?? await appDocDirProvider();

  // ========== @visibleForTesting-обёртки ==========

  static void _checkLease(StorageLease lease) {
    if (!identical(lease.gate, StorageWriteGate.shared) || !lease.isActive) {
      throw StateError(
        'BackupManager: lease неактивен или не принадлежит shared gate',
      );
    }
  }

  /// Барьер по фактическому каноническому каталогу: cache + prepared.
  static Future<bool> _storageBlocked(Directory dir) async {
    final key = await StorageRecoveryRegistry.canonicalize(dir);
    if (StorageRecoveryRegistry.isBlocked(key)) return true;
    return StorageRecoveryRegistry.hasPreparedJournal(Directory(key));
  }

  @visibleForTesting
  static Future<List<int>?> buildZipBytesForTesting(Directory appDocDir) =>
      StorageWriteGate.shared.run(
        (lease) => _buildZipBytes(appDocDir, lease: lease),
      );

  @visibleForTesting
  static Future<File?> createAutoBackupForTesting(Directory appDocDir) =>
      StorageWriteGate.shared.run(
        (lease) => _createAutoBackup(appDocDir, lease: lease),
      );

  @visibleForTesting
  static Future<File?> createPreImportBackupForTesting(Directory appDocDir) =>
      StorageWriteGate.shared.run(
        (lease) => _createAutoBackup(
          appDocDir,
          lease: lease,
          prefix: 'backup_pre_import_',
        ),
      );

  @visibleForTesting
  static Future<bool> isDrBlackFitBackupForTesting(String zipPath) =>
      _isDrBlackFitBackup(zipPath);

  @visibleForTesting
  static bool isReservedTxNameForTesting(
    String name, {
    required bool isWindows,
  }) => _isReservedTxEntryName(name, isWindows: isWindows);

  /// Создаёт auto-backup перед импортом (`backup_pre_import_<ts>.zip`).
  ///
  /// Отдельный пул от `backup_pre_restore_*`: prune удаляет старые
  /// файлы только с этим префиксом (итого до 3 в каждом пуле).
  ///
  /// Возвращает абсолютный путь к созданному файлу или `null` при
  /// ошибке/барьере. `DataImporter` на `null` возвращает
  /// `ImportResult.backupFailed` и **отменяет** импорт.
  static Future<String?> createPreImportBackup({
    StorageLease? lease,
    Directory? appDocDir,
  }) async {
    if (lease == null) {
      return StorageWriteGate.shared.run(
        (l) => createPreImportBackup(lease: l, appDocDir: appDocDir),
      );
    }
    _checkLease(lease);
    try {
      final dir = appDocDir ?? await appDocDirProvider();
      final file = await _createAutoBackup(
        dir,
        lease: lease,
        prefix: 'backup_pre_import_',
      );
      return file?.path;
    } catch (e) {
      debugPrint('BackupManager.createPreImportBackup failed: $e');
      return null;
    }
  }

  /// Откат импорта: пробует все бэкапы пула `backup_pre_import_*`,
  /// свежий первым. Возвращает путь успешного или `null`.
  ///
  /// Публичная обёртка проверяет барьер по фактическому каталогу и при
  /// барьере отказывает. Внутренний locked-вариант (`...Locked`) нужен
  /// для rollback после уже начатых изменений и барьер не проверяет.
  static Future<String?> restoreFromAnyImportBackup({
    StorageLease? lease,
    Directory? appDocDir,
  }) async {
    if (lease == null) {
      return StorageWriteGate.shared.run(
        (l) => restoreFromAnyImportBackup(lease: l, appDocDir: appDocDir),
      );
    }
    _checkLease(lease);
    try {
      final dir = appDocDir ?? await appDocDirProvider();
      if (await _storageBlocked(dir)) return null;
      return await _tryRestoreFromAnyBackup(dir, 'backup_pre_import_');
    } catch (e) {
      debugPrint('BackupManager.restoreFromAnyImportBackup failed: $e');
      return null;
    }
  }

  /// Locked-вариант отката импорта: без gate и без проверки барьера.
  static Future<String?> restoreFromAnyImportBackupLocked({
    required StorageLease lease,
    required Directory appDocDir,
  }) async {
    _checkLease(lease);
    try {
      return await _tryRestoreFromAnyBackup(appDocDir, 'backup_pre_import_');
    } catch (e) {
      debugPrint(
        'BackupManager.restoreFromAnyImportBackupLocked failed: $e',
      );
      return null;
    }
  }

  /// Распаковывает [zipPath] в каталог. Публичная обёртка над
  /// `extractZipToDocsProvider`; при барьере отказывает.
  static Future<bool> restoreFromZip(
    String zipPath, {
    StorageLease? lease,
    Directory? appDocDir,
  }) async {
    if (lease == null) {
      return StorageWriteGate.shared.run(
        (l) => restoreFromZip(zipPath, lease: l, appDocDir: appDocDir),
      );
    }
    _checkLease(lease);
    try {
      final dir = appDocDir ?? await appDocDirProvider();
      if (await _storageBlocked(dir)) return false;
      return await extractZipToDocsProvider(File(zipPath), dir);
    } catch (e) {
      debugPrint('BackupManager.restoreFromZip failed: $e');
      return false;
    }
  }

  /// Locked-вариант распаковки: без gate и без проверки барьера.
  static Future<bool> restoreFromZipLocked({
    required String zipPath,
    required Directory appDocDir,
    required StorageLease lease,
  }) async {
    _checkLease(lease);
    try {
      return await extractZipToDocsProvider(File(zipPath), appDocDir);
    } catch (e) {
      debugPrint('BackupManager.restoreFromZipLocked failed: $e');
      return false;
    }
  }

  @visibleForTesting
  static Future<void> pruneOldPreImportBackupsForTesting(Directory appDocDir) =>
      _pruneOldAutoBackups(appDocDir, prefix: 'backup_pre_import_');

  @visibleForTesting
  static Future<void> pruneOldAutoBackupsForTesting(Directory appDocDir) =>
      _pruneOldAutoBackups(appDocDir);

  // ========== Внутренние реализации ==========

  /// Проверяет, что ZIP — резервная копия DrBlackFit.
  ///
  /// Условия:
  ///  1. Размер ≤ [kMaxImportFileSizeBytes] — симметрично
  ///     `_extractZipToDocs`. Отсекаем до auto-backup, иначе для
  ///     слишком большого архива создали бы лишний
  ///     `backup_pre_restore_*` и только потом отказали.
  ///  2. Валидная ZIP-сигнатура ([hasValidZipSignature]).
  ///  3. ZIP декодируется без ошибок.
  ///  4. Внутри присутствуют **все** файлы из [kKnownJsonFiles].
  ///     `_populateIfNeeded` при первом запуске создаёт отсутствующие,
  ///     поэтому любой backup, сделанный этим приложением, содержит
  ///     все 10. Чужой архив (книга, фото, ZIP другого приложения) —
  ///     нет.
  ///
  /// Не валидирует содержимое JSON и не проверяет path traversal —
  /// это работа `_extractZipToDocs` + карантина `DataManager`.
  /// Метод отвечает только на вопрос «наш формат?».
  ///
  /// Не бросает — любая ошибка → `false`.
  static Future<bool> _isDrBlackFitBackup(String zipPath) async {
    try {
      final file = File(zipPath);
      final length = await file.length();
      if (length > kMaxImportFileSizeBytes) return false;

      final bytes = await file.readAsBytes();
      if (!hasValidZipSignature(bytes)) return false;

      final Archive archive;
      try {
        archive = ZipGuard.decode(bytes, limits: ArchiveLimits.restore);
      } catch (e) {
        debugPrint('BackupManager._isDrBlackFitBackup: decode failed: $e');
        return false;
      }

      // Сервисный каталог журнала не может быть внесён архивом.
      for (final entry in archive) {
        if (_isReservedTxEntryName(
          entry.name,
          isWindows: Platform.isWindows,
        )) {
          debugPrint(
            'BackupManager._isDrBlackFitBackup: reserved tx entry: '
            '${entry.name}',
          );
          return false;
        }
      }

      final presentNames = archive.files
          .where((f) => f.isFile)
          .map((f) => f.name)
          .toSet();

      return kKnownJsonFiles.every(presentNames.contains);
    } catch (e) {
      debugPrint('BackupManager._isDrBlackFitBackup failed: $e');
      return false;
    }
  }

  /// Собирает ZIP-байты из `_dataFiles` + `icons/` + recovery-артефактов
  /// в `appDocDir`. Возвращает `null`, если бэкапить нечего.
  ///
  /// **Все 10 JSON всегда.** Источник штатного слота `<fileName>` —
  /// `pending > main > самая свежая mainCorrupt > самая свежая
  /// pendingCorrupt > []`. «Свежесть» копий — по `(timestamp, path)`,
  /// как в `DataManager.listCorruptFiles` (не полное имя: `_10` vs `_2`).
  /// Отсутствующий файл → `[]`.
  ///
  /// «Бэкапить нечего» — нет ни одного main/pending/corrupt-файла, ни
  /// любого recovery-артефакта ([_isRecoveryArtifact]), ни иконок.
  ///
  /// **Fail-closed подтверждение старого источника (D4):**
  ///  * main существует, но битый (невалидный UTF-8/JSON/не-список), а
  ///    штатный слот занят pending → исходные байты main обязаны быть
  ///    отдельным **same-base** recovery-артефактом (имя начинается с
  ///    `$base.` и имеет допустимый recovery-префикс) с теми же байтами;
  ///  * main отсутствует, pending есть и рядом есть corrupt-копии →
  ///    выбранная самая свежая `mainCorrupt` (или `pendingCorrupt`)
  ///    обязана быть отдельным entry с тем же basename/base и байтами;
  ///  * иначе — `StateError` (`backup()` → строка ошибки, auto-backup →
  ///    `null`, restore/import отменяются защитно).
  ///
  /// Свежий pending без старых копий и валидный main при pending
  /// подтверждения не требуют: backup не отказывает просто из-за карантина.
  /// Формат/бюджеты не меняются (артефакты — 8 МБ, архив — 45 МБ).
  static Future<List<int>?> _buildZipBytes(
    Directory appDocDir, {
    StorageLease? lease,
  }) async {
    // Guard по фактическому каноническому каталогу до листинга/чтения
    // data-файлов. Возвращает null (бэкап не создаётся). Только
    // @visibleForTesting-совместимый legacy-путь вызывает без lease.
    if (lease != null && await _storageBlocked(appDocDir)) {
      debugPrint('BackupManager._buildZipBytes: storage blocked');
      return null;
    }
    final hook = debugOnBuild;
    if (hook != null) await hook();

    // Один листинг верхнего уровня: main/pending/corrupt/recovery-артефакты.
    final topLevelFiles = <File>[];
    try {
      await for (final entity in appDocDir.list()) {
        if (entity is File) topLevelFiles.add(entity);
      }
    } catch (e) {
      debugPrint('BackupManager._buildZipBytes: list failed: $e');
    }
    final filesByName = <String, File>{
      for (final f in topLevelFiles) _lastSegment(f): f,
    };

    var hasRealDataFile = false;
    for (final fileName in _dataFiles) {
      final base = _baseOf(fileName);
      if (filesByName.containsKey(fileName) ||
          filesByName.containsKey('$fileName.recovery-pending.json') ||
          _corruptCopies(topLevelFiles, base).isNotEmpty ||
          _pendingCorruptCopies(topLevelFiles, base).isNotEmpty) {
        hasRealDataFile = true;
      }
    }
    if (!hasRealDataFile) {
      hasRealDataFile = topLevelFiles
          .any((f) => _isRecoveryArtifact(_lastSegment(f)));
    }

    final iconsDir = Directory('${appDocDir.path}/icons');
    final iconFiles = <File>[];
    if (await iconsDir.exists()) {
      await for (final entity in iconsDir.list()) {
        if (entity is File) iconFiles.add(entity);
      }
    }

    // Пустой store (нет ни данных/карантинов/артефактов, ни иконок).
    if (!hasRealDataFile && iconFiles.isEmpty) return null;

    final archive = Archive();

    // Требования D4 для каждого base (проверяются после сборки ZIP).
    final rawMainRequirements = <String, List<int>>{};
    final legacyCopyRequirements =
        <String, ({String name, List<int> bytes})>{};

    for (final fileName in _dataFiles) {
      final base = _baseOf(fileName);
      final mainFile = filesByName[fileName];
      final pendingFile = filesByName['$fileName.recovery-pending.json'];
      final mainCorrupts = _corruptCopies(topLevelFiles, base);
      final pendingCorrupts = _pendingCorruptCopies(topLevelFiles, base);

      List<int>? mainBytes;
      var mainIsCorrupt = false;
      if (mainFile != null) {
        try {
          mainBytes = await mainFile.readAsBytes();
        } catch (e) {
          throw StateError(
            'Не удалось прочитать основной файл $base для подтверждения '
            'резервной копии',
          );
        }
        mainIsCorrupt = _isCorruptMainBytes(mainBytes);
      }

      // Источник штатного слота.
      final File? source;
      if (pendingFile != null) {
        source = pendingFile;
      } else if (mainFile != null) {
        source = mainFile;
      } else {
        source = _pickLatestCorrupt(mainCorrupts, prefix: '$base.corrupt-') ??
            _pickLatestCorrupt(
              pendingCorrupts,
              prefix: '$base.recovery-pending.corrupt-',
            );
      }
      final bytes = source != null
          ? await source.readAsBytes()
          : utf8.encode('[]');
      archive.addFile(ArchiveFile(fileName, bytes.length, bytes));

      if (mainFile != null && mainIsCorrupt && pendingFile != null) {
        // Слот занят pending — raw main обязан быть подтверждён
        // отдельным same-base recovery-артефактом.
        rawMainRequirements[base] = mainBytes!;
      } else if (mainFile == null &&
          pendingFile != null &&
          (mainCorrupts.isNotEmpty || pendingCorrupts.isNotEmpty)) {
        // Legacy-сирота с pending: выбранная самая свежая копия обязана
        // быть добавлена отдельным entry тем же basename/base/байтами.
        final chosen =
            _pickLatestCorrupt(mainCorrupts, prefix: '$base.corrupt-') ??
                _pickLatestCorrupt(
                  pendingCorrupts,
                  prefix: '$base.recovery-pending.corrupt-',
                );
        if (chosen != null) {
          final name = _lastSegment(chosen);
          List<int> chosenBytes;
          try {
            chosenBytes = await chosen.readAsBytes();
          } catch (e) {
            throw StateError(
              'Не удалось подтвердить сохранение исходных байт '
              'повреждённого main/карантинной копии: $base',
            );
          }
          legacyCopyRequirements[base] = (name: name, bytes: chosenBytes);
        }
      }
    }

    for (final file in iconFiles) {
      final bytes = await file.readAsBytes();
      final relativePath = file.path.replaceFirst('${appDocDir.path}/', '');
      archive.addFile(ArchiveFile(relativePath, bytes.length, bytes));
    }

    // Recovery-артефакты: переносимые снимки и corrupt-копии. Бюджет —
    // чтобы бэкап оставался в пределах 50 МБ и auto-backup rollback не
    // ломался. Фактически добавленные `(basename, bytes)` — для
    // fail-closed проверки D4 (иконки и 10 data-слотов не считаются).
    var artifactBytes = 0;
    var totalBytes = archive.files.fold<int>(0, (s, f) => s + f.size);
    const artifactBudget = 8 * 1024 * 1024;
    const backupBudget = 45 * 1024 * 1024;
    final addedArtifacts = <({String name, List<int> bytes})>[];
    final artifacts = topLevelFiles
        .where((f) => _isRecoveryArtifact(_lastSegment(f)))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in artifacts) {
      try {
        final bytes = await file.readAsBytes();
        if (artifactBytes + bytes.length > artifactBudget) continue;
        if (totalBytes + bytes.length > backupBudget) continue;
        final name = _lastSegment(file);
        archive.addFile(ArchiveFile(name, bytes.length, bytes));
        addedArtifacts.add((name: name, bytes: bytes));
        artifactBytes += bytes.length;
        totalBytes += bytes.length;
      } catch (e) {
        debugPrint('BackupManager._buildZipBytes: skip artifact: $e');
      }
    }

    // D4: подтверждение старого источника, привязанное к base/имени.
    for (final entry in rawMainRequirements.entries) {
      final base = entry.key;
      final requiredBytes = entry.value;
      final confirmed = addedArtifacts.any(
        (a) =>
            _isSameBaseRecoveryArtifactName(a.name, base) &&
            listEquals(a.bytes, requiredBytes),
      );
      if (!confirmed) {
        throw StateError(
          'Не удалось подтвердить сохранение исходных байт повреждённого '
          'main/карантинной копии: $base',
        );
      }
    }
    for (final entry in legacyCopyRequirements.entries) {
      final base = entry.key;
      final req = entry.value;
      final confirmed = addedArtifacts.any(
        (a) => a.name == req.name && listEquals(a.bytes, req.bytes),
      );
      if (!confirmed) {
        throw StateError(
          'Не удалось подтвердить сохранение исходных байт повреждённого '
          'main/карантинной копии: $base',
        );
      }
    }

    return ZipEncoder().encode(archive);
  }

  static String _lastSegment(File file) =>
      file.path.split(RegExp(r'[\\/]')).last;

  static String _baseOf(String fileName) => fileName.endsWith('.json')
      ? fileName.substring(0, fileName.length - 5)
      : fileName;

  static List<File> _corruptCopies(List<File> files, String base) => files
      .where((f) {
        final n = _lastSegment(f);
        return n.startsWith('$base.corrupt-') && n.endsWith('.json');
      })
      .toList();

  static List<File> _pendingCorruptCopies(List<File> files, String base) =>
      files.where((f) {
        final n = _lastSegment(f);
        return n.startsWith('$base.recovery-pending.corrupt-') &&
            n.endsWith('.json');
      }).toList();

  /// Та же проверка «main целиком валиден», что у `DataManager`:
  /// `utf8.decode` + `jsonDecode` (BOM снимается) дал `List`. Валидность
  /// отдельных записей не проверяется.
  static bool _isCorruptMainBytes(List<int> bytes) {
    try {
      final contents = utf8.decode(bytes);
      final stripped = contents.startsWith('\uFEFF')
          ? contents.substring(1)
          : contents;
      final decoded = jsonDecode(stripped);
      return decoded is! List;
    } catch (_) {
      return true;
    }
  }

  /// `<ts>[_N]` из `<prefix><ts>[_N].json`; правила совпадают с
  /// `DataManager._parseCorruptTimestamp`. Невалидный timestamp → epoch 0.
  static DateTime _parseCorruptTimestampName(
    String name, {
    required String prefix,
  }) {
    if (!name.startsWith(prefix) || !name.endsWith('.json')) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
    var ts = name.substring(prefix.length, name.length - 5);
    final underscore = ts.lastIndexOf('_');
    if (underscore > 0) {
      ts = ts.substring(0, underscore);
    }
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})T(\d{2})-(\d{2})-(\d{2})$')
        .firstMatch(ts);
    if (m == null) return DateTime.fromMillisecondsSinceEpoch(0);
    return DateTime(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3]!),
      int.parse(m[4]!),
      int.parse(m[5]!),
      int.parse(m[6]!),
    );
  }

  /// Самая свежая копия по `(timestamp, path)` (как
  /// `DataManager.listCorruptFiles`).
  static File? _pickLatestCorrupt(
    List<File> files, {
    required String prefix,
  }) {
    if (files.isEmpty) return null;
    final sorted = List<File>.of(files)
      ..sort((a, b) {
        final byTs = _parseCorruptTimestampName(
          _lastSegment(a),
          prefix: prefix,
        ).compareTo(
          _parseCorruptTimestampName(_lastSegment(b), prefix: prefix),
        );
        if (byTs != 0) return byTs;
        return a.path.compareTo(b.path);
      });
    return sorted.last;
  }

  /// Same-base recovery-артефакт для подтверждения raw main: имя
  /// начинается с `$base.` и имеет допустимый recovery-префикс.
  static bool _isSameBaseRecoveryArtifactName(String name, String base) {
    if (!name.startsWith('$base.')) return false;
    return name.startsWith('$base.corrupt-') ||
        name.startsWith('$base.recovery-pending.corrupt-') ||
        name.startsWith('$base.pre-skip-save-') ||
        name.startsWith('$base.pre-recovery-') ||
        name.startsWith('$base.pre-dismiss-') ||
        name.startsWith('$base.resolved-') ||
        name.startsWith('$base.pending-dismiss-') ||
        name.startsWith('$base.pending-recovery-');
  }

  static bool _isRecoveryArtifact(String name) {
    if (!name.endsWith('.json')) return false;
    return name.contains('.corrupt-') ||
        name.contains('.pre-skip-save-') ||
        name.contains('.pre-recovery-') ||
        name.contains('.pre-dismiss-') ||
        name.contains('.resolved-') ||
        name.contains('.pending-dismiss-') ||
        name.contains('.pending-recovery-');
  }

  static String _formatTimestamp(DateTime d) => formatTimestamp(d);

  /// Распаковывает ZIP в `appDocDir` через staging-каталог.
  ///
  /// Защита (план «Безопасность backup/restore», шаги 1a–1b):
  ///  * 4-байтовая ZIP-сигнатура ([hasValidZipSignature]);
  ///  * лимит [kMaxImportFileSizeBytes] (50 МБ);
  ///  * path traversal: `..` как сегмент, absolute/UNC/drive-letter,
  ///    `\` и `/` — равнозначные разделители (кроссплатформенно);
  ///  * дубликаты имён после нормализации — отклоняются;
  ///  * архив без файлов (только директории) → `false`.
  ///
  /// Атомарность (схема «staging»):
  ///  1. Pass 1 — валидация всех записей, ничего не пишется;
  ///  2. Pass 2 — распаковка во временный каталог
  ///     `.staging_extract_<ts>/`;
  ///  3. Pass 3 — перенос из staging в `appDocDir`.
  ///
  /// Если ошибка на Pass 1 / Pass 2 — `appDocDir` не тронут,
  /// staging удаляется в `finally`. Если ошибка на Pass 3 (`rename`
  /// упал в середине) — возможно частичное состояние; оно
  /// восстанавливается вызывающим кодом через auto-backup
  /// (`performRestoreLocked`) или backup-pre-import (`DataImporter`) —
  /// оба flow backup-first.
  ///
  /// Возвращает `true` при успехе, `false` при любой ошибке
  /// (не бросает).
  static Future<bool> _extractZipToDocs(
    File zipFile,
    Directory appDocDir,
  ) async {
    Directory? staging;
    try {
      // === Pass 0: лимит размера и сигнатура ===
      final fileLength = await zipFile.length();
      if (fileLength > kMaxImportFileSizeBytes) {
        debugPrint(
          'BackupManager._extractZipToDocs: file too large '
          '($fileLength > $kMaxImportFileSizeBytes)',
        );
        return false;
      }

      final bytes = await zipFile.readAsBytes();
      if (!hasValidZipSignature(bytes)) {
        debugPrint('BackupManager._extractZipToDocs: not a ZIP (bad magic)');
        return false;
      }

      // === Pass 0.5: декодирование ===
      final Archive archive;
      try {
        archive = ZipGuard.decode(bytes, limits: ArchiveLimits.restore);
      } catch (e) {
        debugPrint('BackupManager._extractZipToDocs: decode failed: $e');
        return false;
      }

      // === Pass 1: валидация всех записей, ничего не пишется ===
      final normalizedDocsPath = p.normalize(p.absolute(appDocDir.path));
      final entries = <_ExtractEntry>[];
      final seenTargets = <String>{};

      for (final archiveFile in archive) {
        // Проверяем ВСЕ записи (включая директории) на зарезервированный
        // сервисный каталог: архив отклоняется целиком до staging.
        if (_isReservedTxEntryName(
          archiveFile.name,
          isWindows: Platform.isWindows,
        )) {
          debugPrint(
            'BackupManager._extractZipToDocs: '
            'reserved tx entry: "${archiveFile.name}"',
          );
          return false;
        }
        if (!archiveFile.isFile) continue;
        final name = archiveFile.name;

        if (!_isSafeArchiveEntryName(name)) {
          debugPrint(
            'BackupManager._extractZipToDocs: '
            'unsafe entry name: "$name"',
          );
          return false;
        }

        // `\` → `/` до join: ZIP-spec требует `/`, но недобросовестные
        // архивы используют `\` (это path traversal на Windows).
        final safeName = name.replaceAll('\\', '/');
        final destPath = p.normalize(p.join(normalizedDocsPath, safeName));

        // Defense-in-depth: даже если сегментный чек пропустил что-то,
        // нормализованный путь должен лежать под docsDir.
        if (destPath == normalizedDocsPath ||
            !destPath.startsWith(normalizedDocsPath + p.separator)) {
          debugPrint(
            'BackupManager._extractZipToDocs: '
            'entry escapes docs dir: "$name" → "$destPath"',
          );
          return false;
        }

        if (!seenTargets.add(destPath)) {
          debugPrint(
            'BackupManager._extractZipToDocs: '
            'duplicate target: "$destPath"',
          );
          return false;
        }

        // Цель не должна быть директорией — иначе `File.rename`
        // упадёт в Pass 3.
        final destType = await FileSystemEntity.type(destPath);
        if (destType == FileSystemEntityType.directory) {
          debugPrint(
            'BackupManager._extractZipToDocs: '
            'target is a directory: "$destPath"',
          );
          return false;
        }

        entries.add(
          _ExtractEntry(
            safeName: safeName,
            content: archiveFile.content as List<int>,
            destPath: destPath,
          ),
        );
      }

      // Пустой ZIP (нет файлов) — не даём уйти в ложный success.
      if (entries.isEmpty) {
        debugPrint(
          'BackupManager._extractZipToDocs: archive contains no files',
        );
        return false;
      }

      // === Pass 2: распаковка во staging ===
      final stagingPath =
          '${appDocDir.path}/.staging_extract_'
          '${DateTime.now().microsecondsSinceEpoch}';
      staging = Directory(stagingPath);
      await staging.create(recursive: true);

      for (final entry in entries) {
        final stagingFile = File(p.join(staging.path, entry.safeName));
        await stagingFile.parent.create(recursive: true);
        await stagingFile.writeAsBytes(entry.content, flush: true);
      }

      // === Pass 3: перенос staging → финальные пути ===
      // Если здесь что-то упадёт после частичного переноса —
      // частичное состояние. Восстанавливается auto-backup'ом
      // (restore) или backup_pre_import (import).
      for (final entry in entries) {
        final stagingFile = File(p.join(staging.path, entry.safeName));
        final destFile = File(entry.destPath);
        await destFile.parent.create(recursive: true);
        // `File.rename` заменяет существующий файл: атомарно на
        // POSIX (`rename(2)`), атомарно на Windows для same-volume
        // (`MoveFileEx` + `MOVEFILE_REPLACE_EXISTING`).
        await stagingFile.rename(destFile.path);
      }

      return true;
    } catch (e) {
      debugPrint('BackupManager._extractZipToDocs failed: $e');
      return false;
    } finally {
      if (staging != null) {
        try {
          if (await staging.exists()) {
            await staging.delete(recursive: true);
          }
        } catch (e) {
          debugPrint(
            'BackupManager._extractZipToDocs: '
            'staging cleanup failed: $e',
          );
        }
      }
    }
  }

  /// Кроссплатформенная проверка имени записи архива на path traversal.
  ///
  /// Правила:
  ///  * пустое имя → `false`;
  ///  * содержит NUL-байт → `false`;
  ///  * абсолютный путь (`/` или `\` в начале) → `false`;
  ///  * Windows drive letter (`C:`, `c:`) → `false`;
  ///  * UNC path (`\\server\share`) → `false` (покрыт absolute);
  ///  * сегмент `..` после нормализации `\` → `/` → `false`;
  ///  * сегмент `.` — разрешён (нормализуется `p.normalize`).
  ///
  /// `\` и `/` трактуются как разделители независимо от платформы:
  /// ZIP-spec требует `/`, но недобросовестные архивы могут
  /// использовать `\` (это path traversal на Windows).
  /// Чистое правило: имя записи архива указывает на зарезервированный
  /// сервисный каталог `.drblackfit_tx` (включая алиасы Windows).
  static bool _isReservedTxEntryName(
    String name, {
    required bool isWindows,
  }) {
    var normalized = name.replaceAll('\\', '/');
    normalized = p.posix.normalize(normalized);
    while (normalized.startsWith('./')) {
      normalized = normalized.substring(2);
    }
    if (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    if (normalized.isEmpty) return false;
    final segments = normalized.split('/');
    const reserved = '.drblackfit_tx';
    if (segments.first.toLowerCase() == reserved) return true;
    if (isWindows) {
      for (final segment in segments) {
        // ADS/colon-алиас (в т.ч. `dir:stream`).
        if (segment.contains(':')) return true;
        var trimmed = segment;
        while (trimmed.isNotEmpty &&
            (trimmed.endsWith(' ') || trimmed.endsWith('.'))) {
          trimmed = trimmed.substring(0, trimmed.length - 1);
        }
        if (trimmed.toLowerCase() == reserved) return true;
      }
    }
    return false;
  }

  static bool _isSafeArchiveEntryName(String name) {
    if (name.isEmpty) return false;
    if (name.contains('\x00')) return false;

    if (name.startsWith('/') || name.startsWith('\\')) return false;
    if (RegExp(r'^[A-Za-z]:').hasMatch(name)) return false;

    final segments = name.replaceAll('\\', '/').split('/');
    for (final seg in segments) {
      if (seg == '..') return false;
    }
    return true;
  }

  /// Создаёт авто-бэкап в `appDocDir` (`backup_pre_restore_<ts>.zip`).
  /// Чистит старые **до** создания нового: если создание упадёт,
  /// количество останется в пределах `_maxAutoBackups`.
  /// `null` — если бэкапить нечего или произошла ошибка.
  static Future<File?> _createAutoBackup(
    Directory appDocDir, {
    StorageLease? lease,
    String prefix = 'backup_pre_restore_',
  }) async {
    try {
      final zipBytes = await _buildZipBytes(appDocDir, lease: lease);
      if (zipBytes == null) return null;

      await _pruneOldAutoBackups(appDocDir, prefix: prefix);

      // Уникальность имени: `_formatTimestamp` даёт секундную точность,
      // а серия импортов/restore может произойти в одну секунду. Без
      // суффикса файлы перезапишут друг друга, и prune не сработает
      // (в пуле всегда будет 1 файл). Суффикс `_1`, `_2`, … —
      // лексикографический порядок сохраняется (`.` < `_`), и старые
      // бэкапы по-прежнему удаляются первыми.
      final ts = _formatTimestamp(DateTime.now());
      File file = File('${appDocDir.path}/$prefix$ts.zip');
      var suffix = 1;
      while (await file.exists()) {
        file = File('${appDocDir.path}/$prefix${ts}_$suffix.zip');
        suffix++;
      }
      await file.writeAsBytes(zipBytes, flush: true);
      return file;
    } catch (e) {
      debugPrint('BackupManager._createAutoBackup failed: $e');
      return null;
    }
  }

  /// Удаляет старые авто-бэкапы, оставляя не более `_maxAutoBackups - 1`
  /// перед созданием нового (итого — ровно `_maxAutoBackups` после).
  /// Сортировка по имени = хронологическая (формат `YYYY-MM-DDTHH-mm-ss`).
  static Future<void> _pruneOldAutoBackups(
    Directory appDocDir, {
    String prefix = 'backup_pre_restore_',
  }) async {
    try {
      final entries = <File>[];
      await for (final entity in appDocDir.list()) {
        if (entity is File) {
          final name = entity.path.split(Platform.pathSeparator).last;
          if (name.startsWith(prefix) && name.endsWith('.zip')) {
            entries.add(entity);
          }
        }
      }
      final keep = _maxAutoBackups - 1;
      if (entries.length <= keep) return;
      entries.sort((a, b) => a.path.compareTo(b.path));
      final toDelete = entries.length - keep;
      for (var i = 0; i < toDelete; i++) {
        try {
          await entries[i].delete();
        } catch (e) {
          debugPrint('BackupManager._pruneOldAutoBackups: delete failed: $e');
        }
      }
    } catch (e) {
      debugPrint('BackupManager._pruneOldAutoBackups failed: $e');
    }
  }

  /// Пробует откатить данные из **любого** бэкапа пула [prefix]
  /// (свежий первым). Сортировка по имени — лексикографическая,
  /// совпадает с хронологической (`_formatTimestamp` даёт
  /// `YYYY-MM-DDTHH-mm-ss`, суффикс `_1`, `_2`… нарастает).
  ///
  /// Возвращает путь успешного бэкапа или `null`, если пул пуст
  /// или все бэкапы не удалось распаковать.
  ///
  /// **Только свой пул.** `backup_pre_import_*` для импорта,
  /// `backup_pre_restore_*` для restore. Cross-pool не делаем:
  /// backup_pre_restore может быть старше текущей сессии и откатить
  /// на дни назад.
  ///
  /// Не бросает: любое исключение в отдельном бэкапе — пропуск,
  /// идём к следующему.
  static Future<String?> _tryRestoreFromAnyBackup(
    Directory docsDir,
    String prefix,
  ) async {
    try {
      final backups = <File>[];
      await for (final entity in docsDir.list()) {
        if (entity is File) {
          final name = entity.path.split(Platform.pathSeparator).last;
          if (name.startsWith(prefix) && name.endsWith('.zip')) {
            backups.add(entity);
          }
        }
      }
      if (backups.isEmpty) return null;
      // Свежий первым: имя содержит timestamp, лексикографический
      // порядок = хронологический.
      backups.sort((a, b) => b.path.compareTo(a.path));
      for (final backup in backups) {
        final ok = await extractZipToDocsProvider(backup, docsDir);
        if (ok) return backup.path;
      }
      return null;
    } catch (e) {
      debugPrint('BackupManager._tryRestoreFromAnyBackup failed: $e');
      return null;
    }
  }

  // ========== Публичные методы ==========

  /// `true`, если `backup()` вернул «отмену» пользователем (не ошибка).
  ///
  /// Одна точка правды для всех потребителей (`main.dart` меню,
  /// `SkippedRecordsDialog`): раньше каждый сравнивал строку сам, и
  /// тексты расходились.
  static bool isBackupCancelled(String? result) =>
      result == kBackupCancelledMessage;

  /// Чистит старые temp-файлы бэкапа (`drblackfit_backup_*.zip` старше
  /// 24 ч) в [tempDir].
  ///
  /// Нужна потому, что при `ShareResultStatus.unavailable` (Windows ≥ 10
  /// 1809) temp-файл **не удаляется**: ОС может читать его после
  /// возврата `share()`, и удаление «сразу» дало бы пустой share.
  /// Best-effort: ошибки листинга/удаления только логируются.
  static Future<void> _pruneOldBackupTempFiles(Directory tempDir) async {
    try {
      final now = DateTime.now();
      await for (final entity in tempDir.list()) {
        if (entity is! File) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        if (!name.startsWith('drblackfit_backup_') || !name.endsWith('.zip')) {
          continue;
        }
        try {
          final modified = (await entity.stat()).modified;
          if (now.difference(modified) < const Duration(hours: 24)) continue;
          await entity.delete();
        } catch (e) {
          debugPrint('BackupManager._pruneOldBackupTempFiles: skip $name: $e');
        }
      }
    } catch (e) {
      debugPrint('BackupManager._pruneOldBackupTempFiles failed: $e');
    }
  }

  /// Удаляет temp-файл бэкапа best-effort (сбой на Windows, когда файл
  /// ещё занят шарингом, не должен превращать успех в ошибку).
  static Future<void> _deleteBackupTempFile(File file) async {
    try {
      await file.delete();
    } on FileSystemException catch (e) {
      debugPrint('BackupManager.backup: tempFile.delete failed: $e');
    }
  }

  /// Создаёт ZIP и отдаёт его через системный Share.
  ///
  /// Возвращает:
  ///  * `null` — успех, в т.ч. `ShareResultStatus.unavailable`
  ///    (Windows ≥ 10 1809: результат недоступен, но share-UI показан —
  ///    не ошибка и не отмена) и «бэкапить нечего»;
  ///  * [kBackupCancelledMessage] — только `dismissed` (пользователь
  ///    закрыл share-шит);
  ///  * строку «Ошибка…» — исключение при создании файла или вызове
  ///    share (в т.ч. `UnimplementedError` на Linux/старой Windows,
  ///    где файлы не шарятся).
  ///
  /// Temp-файл удаляется при `success`/`dismissed`; при `unavailable`
  /// остаётся (ОС может читать его позже) и чистится в начале
  /// следующего `backup()` по возрасту (> 24 ч).
  static Future<String?> backup() async {
    File? tempFile;
    try {
      // Держим lease только на проверку/сборку/запись temp. Долгий
      // share — уже вне замка.
      tempFile = await StorageWriteGate.shared.run((lease) async {
        final appDocDir = await appDocDirProvider();
        if (await _storageBlocked(appDocDir)) {
          throw StateError('хранилище заблокировано (журнал/барьер)');
        }
        final zipBytes = await _buildZipBytes(appDocDir, lease: lease);
        if (zipBytes == null) {
          return null;
        }
        final tempDir = await tempDirProvider();
        await _pruneOldBackupTempFiles(tempDir);
        final file = File(
          '${tempDir.path}/drblackfit_backup_'
          '${DateTime.now().millisecondsSinceEpoch}.zip',
        );
        await file.writeAsBytes(zipBytes, flush: true);
        return file;
      });
      if (tempFile == null) return null;
    } catch (e) {
      return 'Ошибка при создании резервной копии: $e';
    }
    try {
      final result = await shareProvider(
        ShareParams(
          files: [XFile(tempFile.path)],
          text: 'Резервная копия DrBlackFit',
        ),
      );
      switch (result.status) {
        case ShareResultStatus.success:
          await _deleteBackupTempFile(tempFile);
          return null;
        case ShareResultStatus.dismissed:
          await _deleteBackupTempFile(tempFile);
          return kBackupCancelledMessage;
        case ShareResultStatus.unavailable:
          // Windows >= 10 1809 присылает это всегда: результат не
          // доступен, но share-UI показан. Файл НЕ удаляем — система
          // может читать его после возврата share().
          return null;
      }
    } catch (e) {
      return 'Ошибка при создании резервной копии: $e';
    }
  }

  /// Публичный сценарий восстановления: выбор файла и подтверждение —
  /// **до** захвата lease; затем locked-ядро под lease; сообщения —
  /// после освобождения lease.
  static Future<void> restore({
    required AppDataStore store,
    required BuildContext context,
  }) async {
    PlatformFile? pickResult;
    try {
      pickResult = await pickFileProvider();
    } catch (e) {
      if (context.mounted) {
        MessageNotifier.showError(
          'Не удалось открыть выбор файла: $e',
          context,
        );
      }
      return;
    }
    if (pickResult == null || pickResult.path == null) {
      return; // пользователь отменил выбор
    }
    final zipPath = pickResult.path!;
    final archiveName = zipPath.split(Platform.pathSeparator).last;

    if (!context.mounted) return;
    final bool confirmed;
    try {
      confirmed = await confirmRestoreProvider(
        context: context,
        archiveName: archiveName,
        currentProfileName: store.currentProfile?.name ?? '—',
        activeWorkoutsCount: store.workouts.length,
        activeMeasurementsCount: store.measurements.length,
        activeTrainingDaysCount: store.trainingDays.length,
        profilesCount: store.profiles.length,
        exercisesCount: store.exercises.length,
      );
    } catch (e) {
      if (context.mounted) {
        MessageNotifier.showError(
          'Не удалось открыть подтверждение восстановления: $e',
          context,
        );
      }
      return;
    }
    // Отказ пользователя: lease не брался, cancelled формирует только
    // внешняя UI-обёртка.
    if (!confirmed) return;

    RestoreExecution? execution;
    Object? failure;
    try {
      execution = await StorageWriteGate.shared.run((lease) async {
        final appDocDir =
            store.storageDirectory ?? await appDocDirProvider();
        return performRestoreLocked(
          store: store,
          appDocDir: appDocDir,
          zipPath: zipPath,
          archiveName: archiveName,
          lease: lease,
        );
      });
    } catch (e, st) {
      failure = e;
      debugPrint('BackupManager.restore failed: $e\n$st');
    }

    if (!context.mounted) return;
    if (failure != null || execution == null) {
      MessageNotifier.showError(
        'Не удалось восстановить данные: ${failure ?? 'неизвестная ошибка'}',
        context,
      );
      return;
    }
    for (final message in execution.messages) {
      switch (message.kind) {
        case RestoreMessageKind.info:
          MessageNotifier.showInfo(message.text, context);
          break;
        case RestoreMessageKind.warning:
          MessageNotifier.showWarning(message.text, context);
          break;
        case RestoreMessageKind.error:
          MessageNotifier.showError(message.text, context);
          break;
      }
    }
  }

  /// Seam для unit-теста проводки `restore()`: `hadData` — «есть
  /// пользовательское состояние, которое restore может затереть»
  /// (`AppDataStore.hasBackupWorthyData`: журнал/измерения/дни,
  /// настройки, профили, изменённые справочники, day-категории,
  /// pending/карантин).
  ///
  /// `restore()` — тонкая UI-обёртка без собственного теста, поэтому
  /// инверсия/опечатка в этой строке иначе прошла бы незамеченной.
  @visibleForTesting
  static bool restoreHadData(AppDataStore store) => store.hasBackupWorthyData;

  @visibleForTesting
  static Future<String?> tryRestoreFromAnyBackupForTesting(
    Directory docsDir,
    String prefix,
  ) => _tryRestoreFromAnyBackup(docsDir, prefix);

  /// Locked-ядро restore: только под активным lease, без gate/UI/confirm.
  ///
  /// Повторно вычисляет pending/hadData под lease, проверяет барьер по
  /// каноническому фактическому каталогу и сверяет его с
  /// `store.storageDirectory`. Возвращает исход + сообщения-данные.
  static Future<RestoreExecution> performRestoreLocked({
    required AppDataStore store,
    required Directory appDocDir,
    required String zipPath,
    required String archiveName,
    required StorageLease lease,
  }) async {
    _checkLease(lease);

    final String actualKey;
    try {
      actualKey = await StorageRecoveryRegistry.canonicalize(appDocDir);
    } catch (e) {
      return RestoreExecution(
        outcome: RestoreOutcome.storageBlocked,
        messages: [
          RestoreMessage(
            RestoreMessageKind.error,
            'Каталог восстановления недоступен: $e. Данные не изменены.',
          ),
        ],
      );
    }

    final rawStored = store.storageDirectory;
    if (rawStored == null) {
      return const RestoreExecution(
        outcome: RestoreOutcome.storageBlocked,
        messages: [
          RestoreMessage(
            RestoreMessageKind.error,
            'Восстановление недоступно: store не привязан к каталогу '
            'документов. Данные не изменены.',
          ),
        ],
      );
    }
    String storedKey;
    try {
      storedKey = await StorageRecoveryRegistry.canonicalize(rawStored);
    } catch (e) {
      return RestoreExecution(
        outcome: RestoreOutcome.storageBlocked,
        messages: [
          RestoreMessage(
            RestoreMessageKind.error,
            'Каталог store недоступен: $e. Данные не изменены.',
          ),
        ],
      );
    }
    if (actualKey != storedKey) {
      return const RestoreExecution(
        outcome: RestoreOutcome.storageBlocked,
        messages: [
          RestoreMessage(
            RestoreMessageKind.error,
            'Каталог восстановления не совпадает с каталогом store. '
            'Данные не изменены.',
          ),
        ],
      );
    }

    // Барьер: только registry/prepared/флаг store; canMutate* не
    // участвуют (он false и при карантине/отсутствии профиля).
    final blocked =
        store.storageNeedsResync ||
        StorageRecoveryRegistry.cacheNeedsResync(actualKey) ||
        await StorageRecoveryRegistry.hasPreparedJournal(
          Directory(actualKey),
        );
    if (blocked) {
      return const RestoreExecution(
        outcome: RestoreOutcome.storageBlocked,
        messages: [
          RestoreMessage(
            RestoreMessageKind.error,
            'Хранилище заблокировано незавершённой операцией или '
            'барьером. Данные не изменены.',
          ),
        ],
      );
    }

    // Повторно под lease: pending мог появиться, пока читали диалог.
    if (store.hasAnyPendingRecovery) {
      return const RestoreExecution(
        outcome: RestoreOutcome.pendingRecoveryExists,
        messages: [
          RestoreMessage(
            RestoreMessageKind.error,
            'Есть несохранённые изменения после повреждения (pending). '
            'Сначала разрешите карантин в диалоге восстановления, '
            'затем повторите восстановление.',
          ),
        ],
      );
    }

    int? sizeBytes;
    try {
      sizeBytes = await File(zipPath).length();
    } catch (e) {
      debugPrint('BackupManager.performRestoreLocked: length failed: $e');
    }
    if (sizeBytes != null && sizeBytes > kMaxImportFileSizeBytes) {
      return RestoreExecution(
        outcome: RestoreOutcome.tooLarge,
        messages: [
          RestoreMessage(
            RestoreMessageKind.error,
            'Файл слишком большой: '
            '${(sizeBytes / 1024 / 1024).toStringAsFixed(1)} МБ, '
            'лимит ${kMaxImportFileSizeBytes ~/ 1024 ~/ 1024} МБ. '
            'Данные не изменены.',
          ),
        ],
      );
    }

    if (!await _isDrBlackFitBackup(zipPath)) {
      return const RestoreExecution(
        outcome: RestoreOutcome.invalidBackup,
        messages: [
          RestoreMessage(
            RestoreMessageKind.error,
            'Файл не является резервной копией DrBlackFit. '
            'Выберите файл, созданный через меню «Резервное копирование». '
            'Данные не изменены.',
          ),
        ],
      );
    }

    final docsDir = Directory(actualKey);
    final autoBackup = await _createAutoBackup(docsDir, lease: lease);
    final backupName = autoBackup?.path.split(Platform.pathSeparator).last;
    // HadData пересчитывается под lease; сводка до диалога —
    // информационная.
    final hadData = store.hasBackupWorthyData;
    if (hadData && autoBackup == null) {
      return const RestoreExecution(
        outcome: RestoreOutcome.backupFailedBeforeRestore,
        messages: [
          RestoreMessage(
            RestoreMessageKind.error,
            'Не удалось создать резервную копию перед восстановлением.\n'
            'Восстановление отменено, данные не тронуты.\n'
            'Если хотите восстановить вручную — распакуйте архив '
            'резервной копии в каталог приложения.',
          ),
        ],
      );
    }

    final unpackOk = await extractZipToDocsProvider(File(zipPath), docsDir);
    if (!unpackOk) {
      if (autoBackup != null) {
        final restoredPath = await _tryRestoreFromAnyBackup(
          docsDir,
          'backup_pre_restore_',
        );
        if (restoredPath != null) {
          return RestoreExecution(
            outcome: RestoreOutcome.unpackFailedRolledBack,
            messages: [
              RestoreMessage(
                RestoreMessageKind.error,
                'Не удалось восстановить из $archiveName.\n'
                'Прежние данные восстановлены автоматически. '
                'Если приложение работает некорректно — перезапустите его.',
              ),
            ],
          );
        }
        // Откат не удался: барьер до освобождения lease.
        StorageRecoveryRegistry.setCacheNeedsResync(actualKey, true);
        return RestoreExecution(
          outcome: RestoreOutcome.unpackFailedRollbackFailed,
          messages: [
            RestoreMessage(
              RestoreMessageKind.error,
              'Не удалось восстановить из $archiveName.\n'
              'Не удалось и откатить изменения.\n'
              'Резервная копия прежних данных: ${autoBackup.path}\n'
              'Перезапустите приложение.',
            ),
          ],
        );
      }
      return RestoreExecution(
        outcome: RestoreOutcome.unpackFailedNoBackup,
        messages: [
          RestoreMessage(
            RestoreMessageKind.error,
            'Не удалось восстановить из $archiveName.',
          ),
        ],
      );
    }

    try {
      await store.reloadAll(lease: lease);
      if (backupName != null) {
        return RestoreExecution(
          outcome: RestoreOutcome.success,
          messages: [
            RestoreMessage(
              RestoreMessageKind.info,
              'Восстановлено из $archiveName.\n'
              'Копия прежних данных: $backupName',
            ),
          ],
        );
      }
      return RestoreExecution(
        outcome: RestoreOutcome.success,
        messages: [
          RestoreMessage(
            RestoreMessageKind.info,
            'Восстановлено из $archiveName.',
          ),
        ],
      );
    } catch (e) {
      debugPrint('BackupManager.performRestoreLocked: reload failed: $e');
      // Файлы заменены, но память не подтверждена — барьер до
      // освобождения lease.
      StorageRecoveryRegistry.setCacheNeedsResync(actualKey, true);
      return RestoreExecution(
        outcome: RestoreOutcome.reloadFailed,
        messages: [
          RestoreMessage(
            RestoreMessageKind.error,
            'Данные заменены, но приложение не смогло их прочитать.\n'
            'Перезапустите приложение.\n'
            'Копия прежних данных: ${autoBackup?.path ?? '—'}',
          ),
        ],
      );
    }
  }

}

class _ExtractEntry {
  final String safeName; // `\` нормализован в `/`, для join в staging
  final List<int> content;
  final String destPath; // абсолютный, под appDocDir

  const _ExtractEntry({
    required this.safeName,
    required this.content,
    required this.destPath,
  });
}
