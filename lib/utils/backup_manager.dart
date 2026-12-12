import 'dart:io';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'file_picker_provider.dart';

import 'package:path/path.dart' as p;

import '../constants.dart';
import '../repositories/app_data_store.dart';
import '../widgets/confirm_restore_dialog.dart';
import 'message_notifier.dart';
import 'zip_guard.dart';
import 'zip_signature.dart';
import 'timestamp.dart';

/// Итог выполнения тестируемого ядра `restore()`.
///
/// Введён для явной проверки в unit-тестах: каждая ветка
/// [BackupManager.performRestoreCore] возвращает один из вариантов,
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
  /// внутри `performRestoreCore` — UI-обёртка `restore()` исход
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

  @visibleForTesting
  static void reset() {
    appDocDirProvider = getApplicationDocumentsDirectory;
    tempDirProvider = getTemporaryDirectory;
    pickFileProvider = FilePicker.pickFile;
    shareProvider = (params) => SharePlus.instance.share(params);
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

  /// Провайдер распаковки. По умолчанию — [_extractZipToDocs].
  /// Подменяется в тестах, когда нужно воспроизвести сбой распаковки
  /// (например, при проверке ветки отката).
  @visibleForTesting
  static Future<bool> Function(File zip, Directory dest)
  extractZipToDocsProvider = _extractZipToDocs;

  // ========== @visibleForTesting-обёртки ==========

  @visibleForTesting
  static Future<List<int>?> buildZipBytesForTesting(Directory appDocDir) =>
      _buildZipBytes(appDocDir);

  @visibleForTesting
  static Future<File?> createAutoBackupForTesting(Directory appDocDir) =>
      _createAutoBackup(appDocDir);

  @visibleForTesting
  static Future<File?> createPreImportBackupForTesting(Directory appDocDir) =>
      _createAutoBackup(appDocDir, prefix: 'backup_pre_import_');

  /// Создаёт auto-backup перед импортом (`backup_pre_import_<ts>.zip`).
  ///
  /// Отдельный пул от `backup_pre_restore_*`: prune удаляет старые
  /// файлы только с этим префиксом (итого до 3 в каждом пуле).
  ///
  /// Возвращает абсолютный путь к созданному файлу или `null` при
  /// ошибке (нет данных / нет места / permission denied). `DataImporter`
  /// (PR4) на `null` возвращает `ImportResult.backupFailed` и
  /// **отменяет** импорт — backup обязателен для rollback.
  static Future<String?> createPreImportBackup() async {
    try {
      final appDocDir = await appDocDirProvider();
      final file = await _createAutoBackup(
        appDocDir,
        prefix: 'backup_pre_import_',
      );
      return file?.path;
    } catch (e) {
      debugPrint('BackupManager.createPreImportBackup failed: $e');
      return null;
    }
  }

  /// Откат импорта: пробует все бэкапы пула `backup_pre_import_*`,
  /// свежий первым. Возвращает путь успешного или `null`, если
  /// пул пуст или все битые.
  ///
  /// Не бросает — вызывающий (`DataImporter.applyImport`) на `null`
  /// уходит в `applyFailedRollbackFailed` и показывает путь к
  /// самому свежему (тот, что создан в начале `applyImport`).
  static Future<String?> restoreFromAnyImportBackup() async {
    try {
      final appDocDir = await appDocDirProvider();
      return await _tryRestoreFromAnyBackup(appDocDir, 'backup_pre_import_');
    } catch (e) {
      debugPrint('BackupManager.restoreFromAnyImportBackup failed: $e');
      return null;
    }
  }

  /// Распаковывает [zipPath] в `appDocDir`. Публичная обёртка над
  /// `extractZipToDocsProvider` — нужна `DataImporter` для rollback
  /// после сбоя apply (см. план v3 §3.4, фаза 2).
  ///
  /// Возвращает `true` при успехе, `false` при любой ошибке (не
  /// бросает — rollback не должен маскировать оригинальное исключение
  /// из apply).
  static Future<bool> restoreFromZip(String zipPath) async {
    try {
      final appDocDir = await appDocDirProvider();
      return await extractZipToDocsProvider(File(zipPath), appDocDir);
    } catch (e) {
      debugPrint('BackupManager.restoreFromZip failed: $e');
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

  /// Собирает ZIP-байты из `_dataFiles` + `icons/` в `appDocDir`.
  /// Возвращает `null`, если бэкапить нечего.
  ///
  /// **Все 10 JSON всегда.** Если файла нет, пишем пустой `[]`. Это
  /// нужно для `_isDrBlackFitBackup` (требует все 10 в ZIP) и для
  /// консистентного restore: отсутствовавший файл превращается в
  /// пустой — те же данные, что и до бэкапа (пустой список).
  ///
  /// «Бэкапить нечего» — нет ни одного реального файла данных и нет
  /// иконок. Пустые `[]` под отсутствующие файлы содержимым не
  /// считаются: `backup()` на пустом store по-прежнему возвращает
  /// null.
  static Future<List<int>?> _buildZipBytes(Directory appDocDir) async {
    // Есть ли хоть один реальный файл данных? Учитываем и pending:
    // если main пуст/отсутствует, а pending есть — store не пуст
    // (у пользователя данные в pending после карантина).
    var hasRealDataFile = false;
    for (final fileName in _dataFiles) {
      final file = File('${appDocDir.path}/$fileName');
      final pending = File('${appDocDir.path}/$fileName.recovery-pending.json');
      if (await file.exists() || await pending.exists()) {
        hasRealDataFile = true;
        break;
      }
    }

    final iconsDir = Directory('${appDocDir.path}/icons');
    final iconFiles = <File>[];
    if (await iconsDir.exists()) {
      await for (final entity in iconsDir.list()) {
        if (entity is File) iconFiles.add(entity);
      }
    }

    // Пустой store (нет ни данных, ни иконок) — нечего бэкапить.
    if (!hasRealDataFile && iconFiles.isEmpty) return null;

    final archive = Archive();

    // Все 10 JSON — всегда. Отсутствующие → `[]`.
    // Приоритет pending: если у файла есть `<name>.recovery-pending.json`,
    // упаковываем его вместо (возможно битого) main — иначе бэкап
    // содержал бы устаревшее/битое состояние, а pending-данные
    // потерялись бы при restore.
    for (final fileName in _dataFiles) {
      final mainFile = File('${appDocDir.path}/$fileName');
      final pendingFile = File(
        '${appDocDir.path}/$fileName.recovery-pending.json',
      );
      final source = await pendingFile.exists() ? pendingFile : mainFile;
      final bytes = await source.exists()
          ? await source.readAsBytes()
          : utf8.encode('[]');
      archive.addFile(ArchiveFile(fileName, bytes.length, bytes));
    }

    for (final file in iconFiles) {
      final bytes = await file.readAsBytes();
      final relativePath = file.path.replaceFirst('${appDocDir.path}/', '');
      archive.addFile(ArchiveFile(relativePath, bytes.length, bytes));
    }

    // Recovery-артефакты: переносимые снимки. Бюджет — чтобы бэкап
    // оставался в пределах 50 МБ и auto-backup rollback не ломался.
    var artifactBytes = 0;
    var totalBytes = archive.files.fold<int>(0, (s, f) => s + f.size);
    const artifactBudget = 8 * 1024 * 1024;
    const backupBudget = 45 * 1024 * 1024;
    final artifacts = <File>[];
    await for (final entity in appDocDir.list()) {
      if (entity is! File) continue;
      final name = entity.path.split(Platform.pathSeparator).last;
      if (_isRecoveryArtifact(name)) artifacts.add(entity);
    }
    artifacts.sort((a, b) => a.path.compareTo(b.path));
    for (final file in artifacts) {
      try {
        final bytes = await file.readAsBytes();
        if (artifactBytes + bytes.length > artifactBudget) continue;
        if (totalBytes + bytes.length > backupBudget) continue;
        final name = file.path.split(Platform.pathSeparator).last;
        archive.addFile(ArchiveFile(name, bytes.length, bytes));
        artifactBytes += bytes.length;
        totalBytes += bytes.length;
      } catch (e) {
        debugPrint('BackupManager._buildZipBytes: skip artifact: $e');
      }
    }

    return ZipEncoder().encode(archive);
  }

  static bool _isRecoveryArtifact(String name) {
    if (!name.endsWith('.json')) return false;
    return name.contains('.pre-skip-save-') ||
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
  /// (`performRestoreCore`) или backup-pre-import (`DataImporter`) —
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
    String prefix = 'backup_pre_restore_',
  }) async {
    try {
      final zipBytes = await _buildZipBytes(appDocDir);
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
    try {
      final appDocDir = await appDocDirProvider();
      final zipBytes = await _buildZipBytes(appDocDir);
      if (zipBytes == null) {
        return null;
      }
      final tempDir = await tempDirProvider();
      await _pruneOldBackupTempFiles(tempDir);
      final tempFile = File(
        '${tempDir.path}/drblackfit_backup_${DateTime.now().millisecondsSinceEpoch}.zip',
      );
      await tempFile.writeAsBytes(zipBytes);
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

  /// Публичный сценарий восстановления: выбор файла → ядро.
  ///
  /// Ядро — [performRestoreCore] — принимает колбэки для диалога и
  /// уведомлений, что делает его тестируемым в отрыве от UI.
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

    final hadData = restoreHadData(store);

    await performRestoreCore(
      zipPath: zipPath,
      archiveName: archiveName,
      reload: store.reloadAll,
      hadData: hadData,
      hasPendingRecovery: store.hasAnyPendingRecovery,
      confirm: () async {
        if (!context.mounted) return false;
        return showConfirmRestoreDialog(
          context: context,
          archiveName: archiveName,
          currentProfileName: store.currentProfile?.name ?? '—',
          activeWorkoutsCount: store.workouts.length,
          activeMeasurementsCount: store.measurements.length,
          activeTrainingDaysCount: store.trainingDays.length,
          profilesCount: store.profiles.length,
          exercisesCount: store.exercises.length,
        );
      },
      showInfo: (msg) {
        if (context.mounted) MessageNotifier.showInfo(msg, context);
      },
      showWarning: (msg) {
        if (context.mounted) MessageNotifier.showWarning(msg, context);
      },
      showError: (msg) {
        if (context.mounted) MessageNotifier.showError(msg, context);
      },
    );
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

  /// Тестируемое ядро `restore()`: подтверждение → авто-бэкап →
  /// распаковка → (при ошибке распаковки) откат → `reload` →
  /// уведомление. Вся UI-обвязка (диалог, SnackBar) передана
  /// колбэками.
  @visibleForTesting
  static Future<RestoreOutcome> performRestoreCore({
    required String zipPath,
    required String archiveName,
    required Future<void> Function() reload,
    required Future<bool> Function() confirm,
    required bool hadData,
    required void Function(String) showInfo,
    required void Function(String) showWarning,
    required void Function(String) showError,
    bool hasPendingRecovery = false,
  }) async {
    // Pending — данные пользователя (несохранённые изменения после
    // повреждения). Restore загрузит pending вместо восстановленных
    // данных. Отказ дешёвый (до confirm, до auto-backup, до распаковки).
    if (hasPendingRecovery) {
      showError(
        'Есть несохранённые изменения после повреждения (pending). '
        'Сначала разрешите карантин в диалоге восстановления, '
        'затем повторите восстановление.',
      );
      return RestoreOutcome.pendingRecoveryExists;
    }

    if (!await confirm()) return RestoreOutcome.cancelled;

    // Слишком большой файл — отдельный исход: это может быть валидная
    // копия DrBlackFit, поэтому «выберите файл из меню backup» было бы
    // ложной инструкцией. Проверка дешёвая и идёт до чтения байтов
    // внутри `_isDrBlackFitBackup`.
    int? sizeBytes;
    try {
      sizeBytes = await File(zipPath).length();
    } catch (e) {
      debugPrint('BackupManager.performRestoreCore: length failed: $e');
    }
    if (sizeBytes != null && sizeBytes > kMaxImportFileSizeBytes) {
      showError(
        'Файл слишком большой: '
        '${(sizeBytes / 1024 / 1024).toStringAsFixed(1)} МБ, '
        'лимит ${kMaxImportFileSizeBytes ~/ 1024 ~/ 1024} МБ. '
        'Данные не изменены.',
      );
      return RestoreOutcome.tooLarge;
    }

    // Валидация «это вообще backup DrBlackFit?» — ДО auto-backup и ДО
    // распаковки. Если файл не наш, отказ должен быть дешёвым:
    // никакого лишнего backup_pre_restore_*, никакого мусора в
    // appDocDir, никаких сообщений «Восстановлено» при фактически
    // нетронутых данных.
    if (!await _isDrBlackFitBackup(zipPath)) {
      showError(
        'Файл не является резервной копией DrBlackFit. '
        'Выберите файл, созданный через меню «Резервное копирование». '
        'Данные не изменены.',
      );
      return RestoreOutcome.invalidBackup;
    }

    final appDocDir = await appDocDirProvider();
    final autoBackup = await _createAutoBackup(appDocDir);
    final backupName = autoBackup?.path.split(Platform.pathSeparator).last;

    // NEW: блокировка до распаковки. `hadData` — не только
    // журнал/измерения/дни, а любое пользовательское состояние
    // (`AppDataStore.hasBackupWorthyData`: настройки, профили,
    // изменённые справочники, pending/карантин). Если данные были
    // (hadData: true), а авто-бэкап создать не удалось — restore может
    // их перезаписать без возможности отката. Не та операция, чтобы
    // «рискнуть». Пользователь может распаковать ZIP вручную, если
    // очень нужно.
    if (hadData && autoBackup == null) {
      showError(
        'Не удалось создать резервную копию перед восстановлением.\n'
        'Восстановление отменено, данные не тронуты.\n'
        'Если хотите восстановить вручную — распакуйте архив '
        'резервной копии в каталог приложения.',
      );
      return RestoreOutcome.backupFailedBeforeRestore;
    }

    final unpackOk = await extractZipToDocsProvider(File(zipPath), appDocDir);
    if (!unpackOk) {
      if (autoBackup != null) {
        // Multi-backup rollback: пробуем все бэкапы своего пула,
        // свежий первым. Если свежий повреждён — спасаемся старым.
        final restoredPath = await _tryRestoreFromAnyBackup(
          appDocDir,
          'backup_pre_restore_',
        );
        if (restoredPath != null) {
          showError(
            'Не удалось восстановить из $archiveName.\n'
            'Прежние данные восстановлены автоматически. '
            'Если приложение работает некорректно — перезапустите его.',
          );
          return RestoreOutcome.unpackFailedRolledBack;
        } else {
          // Все бэкапы пула битые (или не распаковались). Показываем
          // путь к самому свежему — тот, что создан в начале
          // performRestoreCore, он же первый в сортировке.
          showError(
            'Не удалось восстановить из $archiveName.\n'
            'Не удалось и откатить изменения.\n'
            'Резервная копия прежних данных: ${autoBackup.path}\n'
            'Перезапустите приложение.',
          );
          return RestoreOutcome.unpackFailedRollbackFailed;
        }
      } else {
        showError('Не удалось восстановить из $archiveName.');
        return RestoreOutcome.unpackFailedNoBackup;
      }
    }

    try {
      await reload();
      if (backupName != null) {
        showInfo(
          'Восстановлено из $archiveName.\n'
          'Копия прежних данных: $backupName',
        );
        return RestoreOutcome.success;
      }
      // Сюда попадаем только при hadData: false — блокировка выше
      // уже отсекла hadData: true без бэкапа.
      showInfo('Восстановлено из $archiveName.');
      return RestoreOutcome.success;
    } catch (e) {
      debugPrint('BackupManager.performRestoreCore: reload failed: $e');
      showError(
        'Данные заменены, но приложение не смогло их прочитать.\n'
        'Перезапустите приложение.\n'
        'Копия прежних данных: ${autoBackup?.path ?? '—'}',
      );
      return RestoreOutcome.reloadFailed;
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
