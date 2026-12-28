import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/base_entry.dart';
import '../../data/workout_entry.dart';
import '../../repositories/app_data_store.dart';
import '../../utils/backup_manager.dart';
import '../../data/entity_repository.dart';
import '../../data/leased_entity_repository.dart';
import '../../data/storage_recovery_registry.dart';
import '../../data/storage_write_gate.dart';
import 'csv_helpers.dart';
import 'entities/training_day_sheet.dart';
import 'export_format.dart';
import 'import_preview.dart';
import 'import_result.dart';
import 'payload_reader.dart';
import 'sheet_entity.dart';
import 'sheet_payload.dart';
import 'sheet_registry.dart';
import 'xlsx_reader.dart';
import 'zip_csv_reader.dart';
import '../../constants.dart';
import '../../data/profile_owned_entry.dart';

/// Единый текст отказа `import` при неразрешённом карантине.
///
/// `pending` имеет отдельную семантику (`pendingRecoveryExists`) и
/// проверяется раньше; этот текст — для активного карантина без pending
/// (битый main/legacy-сирота).
const String _kQuarantineImportMessage =
    'Есть неразрешённый карантин. Импорт отменён, данные не изменены. '
    'Сначала разрешите карантин в диалоге «Повреждённые файлы» '
    '(для справочников — выгрузите файл и восстановите вручную или '
    'восстановите данные из резервной копии), затем повторите импорт.';

/// Двухфазный импорт (план v3 §3.4).
///
/// **PR4.1** — `previewImport` (без записи в БД, см. `import_preview.dart`).
/// **PR4.2** — `applyImport` (backup-first + batch + rollback).
class DataImporter {
  final AppDataStore store;
  final SheetRegistry registry;
  final PayloadReader Function(ExportFormat) _readerFactory;

  /// Резолвер репозитория по имени секции. Дефолт — геттеры
  /// `AppDataStore.xxxRepository` (`@visibleForTesting`-точка в
  /// конструкторе нужна только для теста «apply падает → rollback
  /// успешен»; в проде всегда дефолт).
  final EntityRepository<dynamic> Function(String sectionName) _repoResolver;

  DataImporter({
    required this.store,
    required this.registry,
    PayloadReader Function(ExportFormat)? readerFactory,
    EntityRepository<dynamic> Function(String sectionName)? repoResolver,
  })  : _readerFactory = readerFactory ?? _defaultReaderFactory,
        _repoResolver = repoResolver ?? _defaultRepoResolver(store);

  static PayloadReader _defaultReaderFactory(ExportFormat format) {
    switch (format) {
      case ExportFormat.zipCsv:
        return ZipCsvReader();
      case ExportFormat.xlsx:
        return XlsxReader();
    }
  }

  static EntityRepository<dynamic> Function(String) _defaultRepoResolver(
    AppDataStore store,
  ) =>
      (section) {
        switch (section) {
          case 'categories':
            return store.categoriesRepository;
          case 'day_categories':
            return store.dayCategoriesRepository;
          case 'measurement_categories':
            return store.measurementCategoriesRepository;
          case 'exercises':
            return store.exercisesRepository;
          case 'trainingdays':
            return store.trainingDaysRepository;
          case 'workouts':
            return store.workoutsRepository;
          case 'measurements':
            return store.measurementsRepository;
          default:
            throw StateError('Unknown section: $section');
        }
      };

  // ==================== Фаза 1: preview ====================

  /// Разбирает и валидирует `bytes` **без записи в БД**.
  ///
  /// Возвращает [ImportPreview] с обоими сценариями counts, списком
  /// удаляемых (для variant C), счётчиком «isExec изменится у N»,
  /// `errors` (severity = error) и `warnings` (не блокируют).
  Future<ImportPreview> previewImport(
    List<int> bytes,
    ExportFormat format,
  ) async {
    // Pending — данные пользователя. `applyImport` → `reloadAll`
    // загрузит pending, а не импортированные данные. Отказ ранний:
    // пользователь ещё не подтвердил импорт.
    if (store.hasAnyPendingRecovery) {
      return ImportPreview.failed([
        ImportError.error(
          'pending',
          'Есть несохранённые изменения после повреждения (pending). '
          'Сначала разрешите карантин в диалоге восстановления, '
          'затем повторите импорт.',
        ),
      ]);
    }

    // Активный карантин/pending: import писал бы через менеджеры в
    // pending, а откат не удалил бы созданные pending-файлы. Отказ до
    // парсинга/валидации и любых записей; `pending` выше сохраняет свою
    // отдельную семантику.
    if (store.hasAnyUnresolvedQuarantine) {
      return ImportPreview.failed([
        ImportError.error('quarantine', _kQuarantineImportMessage),
      ]);
    }

    final parse = await _parseAndValidate(bytes, format);
    if (parse.hasErrors) {
      return ImportPreview.failed(parse.errors, warnings: parse.warnings);
    }
    final payload = parse.payload!;
    final ctx = parse.ctx!;

    final (added, updated, isExecChangeCount) =
        _countChanges(payload, ctx);
    final deletions = _computeDeletions(payload, ctx);

    return ImportPreview.ready(
      withDelete: ImportCounts(
        added: added,
        updated: updated,
        deleted: deletions.length,
      ),
      withoutDelete: ImportCounts(added: added, updated: updated),
      warnings: parse.warnings,
      deletions: deletions,
      isExecChangeCount: isExecChangeCount,
    );
  }

  // ==================== Фаза 2: apply ====================

  /// Применяет импорт: повторно валидирует (защита от гонки), создаёт
  /// auto-backup `backup_pre_import_<ts>.zip`, применяет секции по
  /// `importOrder` с batch-операциями, затем — один `reloadAll()`.
  ///
  /// **Backup обязателен** (A–E §4.3): rollback работает только при
  /// наличии backup. Если backup создать не удалось — импорт отменяется
  /// **до** любых мутаций (`ImportOutcome.backupFailed`).
  ///
  /// При сбое применения — попытка восстановления из backup:
  /// - откат удался → `applyFailedRolledBack`;
  /// - откат упал → `applyFailedRollbackFailed` (с путём к backup для
  ///   ручного восстановления).
  Future<ImportResult> applyImport(
    List<int> bytes,
    ExportFormat format, {
    required bool deleteMissing,
  }) {
    return StorageWriteGate.shared.run(
      (lease) => _applyImportSerialized(
        lease,
        bytes,
        format,
        deleteMissing: deleteMissing,
      ),
    );
  }

  Future<ImportResult> _applyImportSerialized(
    StorageLease lease,
    List<int> bytes,
    ExportFormat format, {
    required bool deleteMissing,
  }) async {
    // Барьер по фактическому каноническому каталогу store. canMutate*
    // не участвуют. Для in-memory withManagers (storageDirectory == null)
    // disk-барьер не проверяется.
    final storedDir = store.storageDirectory;
    String? canonicalDirKey;
    if (storedDir != null) {
      try {
        final key = await StorageRecoveryRegistry.canonicalize(storedDir);
        canonicalDirKey = key;
        final blocked =
            store.storageNeedsResync ||
            StorageRecoveryRegistry.cacheNeedsResync(key) ||
            await StorageRecoveryRegistry.hasPreparedJournal(
              Directory(key),
            );
        if (blocked) {
          return ImportResult.failed([
            ImportError.error(
              'storage',
              'Хранилище заблокировано незавершённой операцией или '
              'барьером. Импорт отменён, данные не изменены.',
            ),
          ]);
        }
      } catch (e) {
        return ImportResult.failed([
          ImportError.error('storage', 'Хранилище недоступно: $e'),
        ]);
      }
    }

    // Защита от гонки: preview прошёл, но pending появился между
    // preview и apply.
    if (store.hasAnyPendingRecovery) {
      return ImportResult.pendingRecoveryExists();
    }
    // Активный карантин (битый main/legacy-сирота): отказ до backup,
    // парсинга и любых записей — import не должен создавать pending.
    if (store.hasAnyUnresolvedQuarantine) {
      return ImportResult.failed([
        ImportError.error('quarantine', _kQuarantineImportMessage),
      ]);
    }

    // 1. Повторная валидация (защита от гонки).
    final parse = await _parseAndValidate(bytes, format);
    if (parse.hasErrors) {
      return ImportResult.failed(parse.errors, warnings: parse.warnings);
    }
    final payload = parse.payload!;
    final ctx = parse.ctx!;

    // 2. Auto-backup — ОБЯЗАТЕЛЕН (backup-first), в фактическом
    // каталоге store под тем же lease.
    final backupPath = await BackupManager.createPreImportBackup(
      lease: lease,
      appDocDir: storedDir,
    );
    if (backupPath == null) {
      return ImportResult.backupFailed(
        'Не удалось создать резервную копию перед импортом. '
        'Импорт отменён. Освободите место на диске и повторите.',
      );
    }

    final backupDir =
        await BackupManager.resolveAppDocDir(dir: storedDir);

    // 3. Применение с rollback при сбое.
    try {
      final (added, updated, deleted) = await _applySections(
        payload,
        ctx,
        deleteMissing: deleteMissing,
        lease: lease,
      );
      await store.reloadAll(lease: lease);
      return ImportResult.success(
        added: added,
        updated: updated,
        deleted: deleted,
        warnings: parse.warnings,
      );
    } catch (e, st) {
      debugPrint('DataImporter.applyImport: apply failed: $e\n$st');
      // Multi-backup rollback locked-вариантом: без gate и без проверки
      // барьера (после уже начатых изменений).
      final restoredPath =
          await BackupManager.restoreFromAnyImportBackupLocked(
            lease: lease,
            appDocDir: backupDir,
          );
      if (restoredPath == null) {
        if (canonicalDirKey != null) {
          StorageRecoveryRegistry.setCacheNeedsResync(
            canonicalDirKey,
            true,
          );
        }
        return ImportResult.applyFailedRollbackFailed(
          backupPath: backupPath, // самый свежий, создан в начале
          exception: e,
          warnings: parse.warnings,
        );
      }
      try {
        await store.reloadAll(lease: lease);
        return ImportResult.applyFailedRolledBack(
          backupPath: restoredPath, // тот, из которого реально откатились
          exception: e,
          warnings: parse.warnings,
        );
      } catch (reloadError, reloadSt) {
        debugPrint(
          'DataImporter.applyImport: reload after rollback failed: '
          '$reloadError\n$reloadSt',
        );
        // Файлы могут быть восстановлены, но память не подтверждена —
        // барьер до освобождения lease.
        if (canonicalDirKey != null) {
          StorageRecoveryRegistry.setCacheNeedsResync(
            canonicalDirKey,
            true,
          );
        }
        return ImportResult.applyFailedRollbackFailed(
          backupPath: restoredPath,
          exception: e,
          warnings: parse.warnings,
        );
      }
    }
  }

  // ==================== Применение секций ====================

  Future<void> _repoInsertAll(
    EntityRepository<dynamic> repo,
    List<dynamic> entries,
    StorageLease lease,
  ) async {
    if (repo is LeasedEntityRepository) {
      await (repo as LeasedEntityRepository<dynamic>).insertAllLeased(
        entries,
        lease,
      );
      return;
    }
    await repo.insertAll(entries);
  }

  Future<void> _repoUpdateAll(
    EntityRepository<dynamic> repo,
    Map<int, dynamic> entries,
    StorageLease lease,
  ) async {
    if (repo is LeasedEntityRepository) {
      await (repo as LeasedEntityRepository<dynamic>).updateAllLeased(
        entries,
        lease,
      );
      return;
    }
    await repo.updateAll(entries);
  }

  Future<void> _repoDeleteAll(
    EntityRepository<dynamic> repo,
    List<int> ids,
    StorageLease lease,
  ) async {
    if (repo is LeasedEntityRepository) {
      await (repo as LeasedEntityRepository<dynamic>).deleteAllLeased(
        ids,
        lease,
      );
      return;
    }
    await repo.deleteAll(ids);
  }

  Future<(int added, int updated, int deleted)> _applySections(
    SheetPayload payload,
    SheetResolveContext ctx, {
    required bool deleteMissing,
    required StorageLease lease,
  }) async {
    var added = 0;
    var updated = 0;
    var deleted = 0;

    for (final entity in registry.inImportOrder) {
      if (entity.sectionName == 'profiles') continue;
      final rows = payload[entity.sectionName];
      if (rows == null) continue;

            final toCreate = <dynamic>[];
      final toUpdate = <int, dynamic>{};

      for (final (group, startIdx) in _groupRowsWithIndex(entity, rows)) {
        final parsed = entity.fromRows(group, ctx, startIdx + 2);
        // Defensive: в проде ctx.currentProfileId всегда > 0, и
        // профиль-владеющая запись обязана нести этот id. Если новая
        // SheetEntity забудет — лучше упасть, чем дать -1 утечь в
        // updateAll/insertAll и превратиться в первый профиль через
        // _migrateProfilesIfNeeded при reloadAll.
        if (parsed is ProfileOwnedEntry &&
            ctx.currentProfileId > 0 &&
            parsed.profileId != ctx.currentProfileId) {
          throw StateError(
            '${entity.sectionName}: fromRows вернул '
            'profileId=${parsed.profileId}, ожидался '
            '${ctx.currentProfileId}',
          );
        }
        final id = parsed.id;
        final existing =
            id > 0 ? _findExisting(entity, id) : null;
        if (existing != null) {
          toUpdate[id] = parsed;
        } else {
          toCreate.add(parsed);
        }
      }

      final repo = _repositoryFor(entity.sectionName);
      if (toCreate.isNotEmpty) {
        await _repoInsertAll(repo, toCreate, lease);
        added += toCreate.length;
      }
      if (toUpdate.isNotEmpty) {
        await _repoUpdateAll(repo, toUpdate, lease);
        updated += toUpdate.length;
      }
    }

    if (deleteMissing) {
      for (final section in const [
        'workouts',
        'measurements',
        'trainingdays',
      ]) {
        if (!payload.hasSection(section)) continue;
        final ids = _computeDeletionsForSection(payload, ctx, section);
        if (ids.isEmpty) continue;
        await _repoDeleteAll(_repositoryFor(section), ids, lease);
        deleted += ids.length;
      }
    }

    return (added, updated, deleted);
  }

  EntityRepository<dynamic> _repositoryFor(String sectionName) =>
      _repoResolver(sectionName);

  BaseEntry? _findExisting(SheetEntity<BaseEntry> entity, int id) {
    for (final e in entity.getEntries(store)) {
      if (e.id == id) return e;
    }
    return null;
  }

  // ==================== Разбор + валидация (общая часть) ====================

  /// `_parseAndValidate` — единая точка чтения файла, построения
  /// контекста и валидации, используемая и `previewImport`, и
  /// `applyImport`. Защита от гонки: `applyImport` повторно вызывает
  /// её после `previewImport`.
  Future<_ParseResult> _parseAndValidate(
    List<int> bytes,
    ExportFormat format,
  ) async {
    // Защита от zip bomb на уровне data exchange (см. план,
    // проблема #3, решение «лимит — везде»). Файл, который
    // пользователь выбрал для импорта, может быть произвольного
    // размера; 50 МБ — верхний предел для реальных данных
    // (тысячи записей за годы — единицы МБ).
    if (bytes.length > kMaxImportFileSizeBytes) {
      return _ParseResult.errors([
        ImportError.error(
          'file',
          'Файл слишком большой: '
          '${(bytes.length / 1024 / 1024).toStringAsFixed(1)} МБ, '
          'лимит ${kMaxImportFileSizeBytes ~/ 1024 ~/ 1024} МБ.',
        ),
      ]);
    }

    final SheetPayload payload;
    try {
      payload = await _readerFactory(format).read(bytes);
    } on SheetParseException catch (e) {
      return _ParseResult.errors([ImportError.error('file', e.message)]);
    } catch (e) {
      return _ParseResult.errors([
        ImportError.error('file', 'Не удалось прочитать файл: $e'),
      ]);
    }

    final SheetResolveContext ctx;
    try {
      ctx = _buildContext(payload);
    } on SheetParseException catch (e) {
      return _ParseResult.errors([ImportError.error('file', e.message)]);
    }

    // Пустой payload — no-op (текущее поведение). Непустой, но без
    // единой известной секции — почти наверняка выбран не тот файл
    // (документ Word, картинка, чужой архив). Раньше такой файл
    // проходил в `success` с нулевыми счётчиками — пользователь
    // видел «Импортировано 0», хотя реально ничего не произошло.
    if (payload.sectionNames.isNotEmpty) {
      final knownSections =
          registry.inImportOrder.map((e) => e.sectionName).toSet();
      final hasKnown = payload.sectionNames.any(knownSections.contains);
      if (!hasKnown) {
        return _ParseResult.errors([
          ImportError.error(
            'file',
            'Файл не содержит известных секций. Похоже, это не файл '
            'экспорта DrBlackFit.',
          ),
        ]);
      }
    }

    final errors = <ImportError>[];
    final warnings = <ImportError>[];

    for (final entity in registry.inImportOrder) {
      if (entity.sectionName == 'profiles') continue;
      final rows = payload[entity.sectionName];
      if (rows == null) continue;

      // Дубли id внутри секции. Для `TrainingDaySheet` (одна сущность
      // = N строк, все с одинаковым `day_id`) это by design — пропускаем,
      // группировка `_groupRowsWithIndex` их склеит.
      if (entity is! TrainingDaySheet) {
        final seenIds = <int>{};
        for (var i = 0; i < rows.length; i++) {
          final id =
              int.tryParse((rows[i][entity.idColumn] ?? '').trim()) ?? 0;
          if (id > 0 && !seenIds.add(id)) {
            errors.add(ImportError.error(
              entity.sectionName,
              'дубликат id=$id в секции',
              rowNumber: i + 2,
            ));
          }
        }
      }

      for (final (group, startIdx) in _groupRowsWithIndex(entity, rows)) {
        // Defense-in-depth: контракт «`validateRows` не бросает» —
        // на совести sheet-ов (entity-тесты). Если новый sheet его
        // нарушит, ошибка не должна вылетать из `previewImport`
        // глобальным SnackBar'ом — превращаем в ImportError.
        try {
          errors.addAll(entity.validateRows(group, ctx, startIdx + 2));
        } on SheetParseException catch (e) {
          errors.add(ImportError.error(
            entity.sectionName,
            e.message,
            rowNumber: startIdx + 2,
          ));
        }
      }
    }

    _checkCrossProfileCollisions(payload, ctx, errors);
    _checkOrderCollisions(payload, ctx, errors);
    // Не ошибка, а предупреждение: поведение store не меняем —
    // `_migrateOldOrdersIfNeeded` всё равно перенумерует после
    // `reloadAll`, пользователь просто узнаёт об этом заранее.
    _checkOrderRenumbering(payload['workouts'] ?? const [], ctx, warnings);

    if (errors.any((e) => e.isError)) {
      return _ParseResult(
        payload: payload,
        ctx: ctx,
        errors: errors,
        warnings: warnings,
      );
    }

    return _ParseResult(
      payload: payload,
      ctx: ctx,
      errors: const [],
      warnings: warnings,
    );
  }

  (int added, int updated, int isExecChangeCount) _countChanges(
    SheetPayload payload,
    SheetResolveContext ctx,
  ) {
    var added = 0;
    var updated = 0;
    var isExecChangeCount = 0;

    for (final entity in registry.inImportOrder) {
      if (entity.sectionName == 'profiles') continue;
      final rows = payload[entity.sectionName];
      if (rows == null) continue;

      for (final (group, _) in _groupRowsWithIndex(entity, rows)) {
        final id =
            int.tryParse((group.first[entity.idColumn] ?? '').trim()) ?? 0;
        final existing = id > 0 ? _findExisting(entity, id) : null;
        if (existing != null) {
          updated++;
          if (entity.sectionName == 'workouts') {
            final existingW = existing as WorkoutEntry;
            final newIsExec =
                csvParseBool(group.first['is_exec'], field: 'is_exec') ??
                    false;
            if (existingW.isExec != newIsExec) isExecChangeCount++;
          }
        } else {
          added++;
        }
      }
    }

    return (added, updated, isExecChangeCount);
  }

  // ==================== Контекст ====================

  SheetResolveContext _buildContext(SheetPayload payload) {
    final fileCategoryIds = <int>{};
    final fileCategoryIdToCardio = <int, bool>{};
    for (final row in payload['categories'] ?? const []) {
      final id = csvParseInt(row['id'], field: 'id');
      if (id != null && id > 0) {
        fileCategoryIds.add(id);
        final cardio = csvParseBool(row['cardio'], field: 'cardio') ?? false;
        fileCategoryIdToCardio[id] = cardio;
      }
    }

    final fileExerciseIds = <int>{};
    final fileExerciseIdToCategoryId = <int, int>{};
    for (final row in payload['exercises'] ?? const []) {
      final id = csvParseInt(row['id'], field: 'id');
      if (id != null && id > 0) {
        fileExerciseIds.add(id);
        final catId = csvParseInt(row['category_id'], field: 'category_id');
        if (catId != null && catId > 0) {
          fileExerciseIdToCategoryId[id] = catId;
        }
      }
    }

    final fileDayCategoryIds = <int>{};
    for (final row in payload['day_categories'] ?? const []) {
      final id = csvParseInt(row['id'], field: 'id');
      if (id != null && id > 0) fileDayCategoryIds.add(id);
    }

    final fileMeasurementCategoryIds = <int>{};
    for (final row in payload['measurement_categories'] ?? const []) {
      final id = csvParseInt(row['id'], field: 'id');
      if (id != null && id > 0) fileMeasurementCategoryIds.add(id);
    }

    final categoryIdToCardio = <int, bool>{
      for (final c in store.categories) c.id: c.cardio == 1,
      ...fileCategoryIdToCardio,
    };
    final exerciseIdToCategoryId = <int, int>{
      for (final e in store.exercises) e.id: e.categoryId,
      ...fileExerciseIdToCategoryId,
    };
    final exerciseIdToIsCardio = <int, bool>{
      for (final e in exerciseIdToCategoryId.entries)
        e.key: categoryIdToCardio[e.value] ?? false,
    };

    // orders — только активный профиль: уникальность `order` по
    // контракту `03-data-model.md § Integrity rules` — в пределах
    // `(profileId, date)`, а импорт exchange работает в рамках активного
    // профиля. `allWorkouts` дал бы false positive («order занят»
    // другим профилем). ids — по всем профилям, для cross-profile
    // валидации (`dbWorkoutById`/`dbWorkoutIdToProfileId`).
    final dbWorkoutOrdersByDate = <String, List<int>>{};
    final dbWorkoutById = <int, WorkoutEntry>{};
    final dbWorkoutIdToProfileId = <int, int>{};
    for (final w in store.allWorkouts) {
      dbWorkoutById[w.id] = w;
      dbWorkoutIdToProfileId[w.id] = w.profileId;
    }
    for (final w in store.workouts) {
      dbWorkoutOrdersByDate.putIfAbsent(w.date, () => <int>[]).add(w.order);
    }

    final fileWorkoutOrdersByDate = <String, Set<int>>{};
    for (final row in payload['workouts'] ?? const []) {
      final date = csvParseDate(row['date'], field: 'date');
      final order = csvParseInt(row['order'], field: 'order');
      if (date != null && order != null && order > 0) {
        fileWorkoutOrdersByDate.putIfAbsent(date, () => <int>{}).add(order);
      }
    }

    return SheetResolveContext(
      dbExerciseIds: store.exercises.map((e) => e.id).toSet(),
      dbCategoryIds: store.categories.map((e) => e.id).toSet(),
      dbDayCategoryIds: store.dayCategories.map((e) => e.id).toSet(),
      dbMeasurementCategoryIds:
          store.measurementCategories.map((e) => e.id).toSet(),
      dbProfileIds: store.profiles.map((e) => e.id).toSet(),
      fileExerciseIds: fileExerciseIds,
      fileCategoryIds: fileCategoryIds,
      fileDayCategoryIds: fileDayCategoryIds,
      fileMeasurementCategoryIds: fileMeasurementCategoryIds,
      dbWorkoutOrdersByDate: dbWorkoutOrdersByDate,
      fileWorkoutOrdersByDate: fileWorkoutOrdersByDate,
      dbWorkoutById: dbWorkoutById,
      exerciseNames: {for (final e in store.exercises) e.id: e.name},
      categoryNames: {for (final c in store.categories) c.id: c.name},
      dayCategoryNames: {for (final c in store.dayCategories) c.id: c.name},
      measurementCategoryNames: {
        for (final c in store.measurementCategories) c.id: c.name,
      },
      profileNames: {for (final p in store.profiles) p.id: p.name},
      categoryIdToCardio: categoryIdToCardio,
      exerciseIdToCategoryId: exerciseIdToCategoryId,
      exerciseIdToIsCardio: exerciseIdToIsCardio,
      dbWorkoutIdToProfileId: dbWorkoutIdToProfileId,
      dbMeasurementIdToProfileId: {
        for (final m in store.allMeasurements) m.id: m.profileId,
      },
      dbTrainingDayIdToProfileId: {
        for (final d in store.allTrainingDays) d.id: d.profileId,
      },
      currentProfileId: store.currentProfileId,
      currentProfileName: store.currentProfile?.name ?? '',
    );
  }

  // ==================== Группировка ====================

  Iterable<(List<Map<String, String>>, int)> _groupRowsWithIndex(
    SheetEntity<BaseEntry> entity,
    List<Map<String, String>> rows,
  ) sync* {
    if (entity is TrainingDaySheet) {
      final groups = <String, (List<Map<String, String>>, int)>{};
      for (var i = 0; i < rows.length; i++) {
        // `trim`: `''` и `' '` — один и тот же «пустой» ключ, иначе
        // проверка «day_id: обязательное поле» в `TrainingDaySheet`
        // сработала бы дважды (две группы) или не сработала вовсе.
        final key = (rows[i]['day_id'] ?? '').trim();
        if (!groups.containsKey(key)) {
          groups[key] = (<Map<String, String>>[], i);
        }
        groups[key]!.$1.add(rows[i]);
      }
      for (final entry in groups.values) {
        yield entry;
      }
    } else {
      for (var i = 0; i < rows.length; i++) {
        yield ([rows[i]], i);
      }
    }
  }

  // ==================== Проверки ====================

  void _checkCrossProfileCollisions(
    SheetPayload payload,
    SheetResolveContext ctx,
    List<ImportError> errors,
  ) {
    for (final entity in registry.inImportOrder) {
      if (entity.sectionName == 'profiles') continue;
      final rows = payload[entity.sectionName];
      if (rows == null) continue;
      for (var i = 0; i < rows.length; i++) {
        final id = int.tryParse((rows[i][entity.idColumn] ?? '').trim()) ?? 0;
        if (id <= 0) continue;
        int? ownerProfileId;
        if (entity.sectionName == 'workouts') {
          ownerProfileId = ctx.dbWorkoutIdToProfileId[id];
        } else if (entity.sectionName == 'measurements') {
          ownerProfileId = ctx.dbMeasurementIdToProfileId[id];
        } else if (entity.sectionName == 'trainingdays') {
          ownerProfileId = ctx.dbTrainingDayIdToProfileId[id];
        }
        if (ownerProfileId != null &&
            ownerProfileId != ctx.currentProfileId) {
          errors.add(ImportError.error(
            entity.sectionName,
            'id=$id принадлежит другому профилю. Импорт возможен только '
            'для активного профиля.',
            rowNumber: i + 2,
          ));
        }
      }
    }
  }

  void _checkOrderCollisions(
    SheetPayload payload,
    SheetResolveContext ctx,
    List<ImportError> errors,
  ) {
    final fileWorkouts = payload['workouts'] ?? const [];
    if (fileWorkouts.isEmpty) return;

    final effective = <String, Set<int>>{
      for (final e in ctx.dbWorkoutOrdersByDate.entries) e.key: e.value.toSet(),
    };

    for (final row in fileWorkouts) {
      // `id` может быть нечисловым: `validateRows` уже добавил ошибку.
      // Без try бросок уходил из `previewImport` в глобальный SnackBar
      // (единственная утечка из этого метода: `date`/`order` отсекаются
      // раньше в `_buildContext` file-ошибкой).
      final int id;
      try {
        id = csvParseInt(row['id'], field: 'id') ?? 0;
      } on SheetParseException {
        continue; // ошибка уже добавлена validateRows
      }
      if (id <= 0) continue;
      final existing = ctx.dbWorkoutById[id];
      if (existing == null) continue;
      effective[existing.date]?.remove(existing.order);
    }

    for (var i = 0; i < fileWorkouts.length; i++) {
      final row = fileWorkouts[i];
      final date = csvParseDate(row['date'], field: 'date');
      final order = csvParseInt(row['order'], field: 'order');
      if (date == null || order == null || order <= 0) continue;
      final set = effective.putIfAbsent(date, () => <int>{});
      if (!set.add(order)) {
        errors.add(ImportError.error(
          'workouts',
          'order=$order уже занят на $date (в БД или в файле)',
          rowNumber: i + 2,
        ));
      }
    }
  }

  /// Предупреждает, если после импорта `order` на затронутой дате
  /// перестанет быть `1…N`: `_migrateOldOrdersIfNeeded` (вызывается из
  /// `reloadAll` после apply) перенумерует записи, и `order` из файла
  /// не сохранится.
  ///
  /// Одно предупреждение на дату; пишем в `warnings`, не в `errors` —
  /// импорт не блокируется.
  ///
  /// **Ограничение (variant C):** при включённом удалении отсутствующих
  /// записей прогноз приблизительный — удаление может убрать записи, и
  /// итоговый набор станет (или перестанет быть) контигуальным. Точный
  /// расчёт потребовал бы моделировать `_computeDeletions` до apply.
  /// Заглушать предупреждение при наличии удалений нельзя: чекбокс по
  /// умолчанию выключен, но `_computeDeletions` для любого файла с
  /// секцией `workouts` перечисляет все отсутствующие записи БД — правило
  /// «не предупреждать при удалениях» срабатывало бы почти всегда.
  /// См. `09-known-issues.md § Watchlist`.
  void _checkOrderRenumbering(
    List<Map<String, String>> rows,
    SheetResolveContext ctx,
    List<ImportError> warnings,
  ) {
    if (rows.isEmpty) return;
    for (final entry in _postImportOrders(rows, ctx).entries) {
      final orders = [...entry.value]..sort();
      var contiguous = true;
      for (var i = 0; i < orders.length; i++) {
        if (orders[i] != i + 1) {
          contiguous = false;
          break;
        }
      }
      if (contiguous) continue;
      warnings.add(ImportError.warning(
        'workouts',
        'date=${entry.key}: order на эту дату не 1…N — после импорта '
        'будет перенумерован в 1…N',
      ));
    }
  }

  /// Order'ы, которые окажутся в БД после импорта, по датам, которые
  /// импорт действительно затрагивает. Мультимножество.
  ///
  /// «Затронутые» даты — даты строк файла (create/update) **и** текущие
  /// даты обновляемых записей (если запись переезжает). Существующие
  /// orders берутся только по этим датам: дырка в `order` на нетронутой
  /// дате (после `deleteWorkout`) — не повод предупреждать.
  ///
  /// Обновляемая запись снимает ровно **одно** вхождение своего
  /// текущего `order` (дубли возможны через `restoreWorkout`).
  /// Пустой `order` в строке считается `0` (как `WorkoutSheet.fromRow`):
  /// `csvParseInt('')` → `null`, `?? 0` → неконтигуальный набор →
  /// предупреждение уместно.
  Map<String, List<int>> _postImportOrders(
    List<Map<String, String>> rows,
    SheetResolveContext ctx,
  ) {
    final touched = <String>{};
    final updating = <int>{};

    for (final row in rows) {
      final int id;
      try {
        id = csvParseInt(row['id'], field: 'id') ?? 0;
      } on SheetParseException {
        continue; // ошибка уже в validateRows
      }
      final String? date;
      try {
        date = csvParseDate(row['date'], field: 'date');
      } on SheetParseException {
        continue; // ошибка уже в validateRows
      }
      if (date != null) touched.add(date);

      if (id <= 0) continue;
      final existing = ctx.dbWorkoutById[id];
      if (existing == null) continue;
      // Чужой профиль — не наша дата: импорт для него всё равно упадёт
      // в `_checkCrossProfileCollisions`, предупреждение было бы ложным.
      if (existing.profileId != ctx.currentProfileId) continue;
      updating.add(id);
      touched.add(existing.date);
    }

    final byDate = <String, List<int>>{
      for (final d in touched) d: [...?ctx.dbWorkoutOrdersByDate[d]],
    };
    for (final id in updating) {
      final e = ctx.dbWorkoutById[id]!;
      byDate[e.date]?.remove(e.order); // снять ровно одно вхождение
    }
    for (final row in rows) {
      final String? date;
      final int order;
      try {
        date = csvParseDate(row['date'], field: 'date');
        order = csvParseInt(row['order'], field: 'order') ?? 0;
      } on SheetParseException {
        continue; // ошибка уже в validateRows
      }
      if (date == null) continue;
      byDate.putIfAbsent(date, () => <int>[]).add(order);
    }
    return byDate;
  }

  List<DeletionItem> _computeDeletions(
    SheetPayload payload,
    SheetResolveContext ctx,
  ) {
    final result = <DeletionItem>[];

    if (payload.hasSection('workouts')) {
      final fileIds = <int>{};
      for (final row in payload['workouts']!) {
        final id = csvParseInt(row['id'], field: 'id');
        if (id != null && id > 0) fileIds.add(id);
      }
      for (final w in store.workouts) {
        if (!fileIds.contains(w.id)) {
          result.add(DeletionItem(
            sectionName: 'workouts',
            id: w.id,
            label: 'id=${w.id}, ${w.date}, '
                '${ctx.exerciseNames[w.exerciseId] ?? "—"}',
          ));
        }
      }
    }

    if (payload.hasSection('measurements')) {
      final fileIds = <int>{};
      for (final row in payload['measurements']!) {
        final id = csvParseInt(row['id'], field: 'id');
        if (id != null && id > 0) fileIds.add(id);
      }
      for (final m in store.measurements) {
        if (!fileIds.contains(m.id)) {
          result.add(DeletionItem(
            sectionName: 'measurements',
            id: m.id,
            label: 'id=${m.id}, ${m.date}, '
                '${ctx.measurementCategoryNames[m.categoryId] ?? "—"}',
          ));
        }
      }
    }

    if (payload.hasSection('trainingdays')) {
      final fileIds = <int>{};
      for (final row in payload['trainingdays']!) {
        final id = csvParseInt(row['day_id'], field: 'day_id');
        if (id != null && id > 0) fileIds.add(id);
      }
      for (final d in store.trainingDays) {
        if (!fileIds.contains(d.id)) {
          result.add(DeletionItem(
            sectionName: 'trainingdays',
            id: d.id,
            label: 'id=${d.id}, ${d.name}',
          ));
        }
      }
    }

    return result;
  }

  List<int> _computeDeletionsForSection(
    SheetPayload payload,
    SheetResolveContext ctx,
    String section,
  ) {
    return _computeDeletions(payload, ctx)
        .where((d) => d.sectionName == section)
        .map((d) => d.id)
        .toList();
  }
}

class _ParseResult {
  final SheetPayload? payload;
  final SheetResolveContext? ctx;
  final List<ImportError> errors;
  final List<ImportError> warnings;

  const _ParseResult({
    this.payload,
    this.ctx,
    required this.errors,
    this.warnings = const [],
  });

  factory _ParseResult.errors(List<ImportError> errors) => _ParseResult(
        errors: errors,
      );

  bool get hasErrors => errors.any((e) => e.isError);
}