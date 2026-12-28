import 'dart:io';

import 'package:flutter/foundation.dart';

import '../constants.dart';
import '../data/data_manager.dart';
import '../data/entity_repository.dart';
import '../data/storage_write_gate.dart';
import '../utils/corruption_recovery.dart';

/// Сводка по одному base: сколько файлов карантина, есть ли pending,
/// повреждён ли main в этом инстансе, reference ли таблица.
///
/// `corruptFiles` — из `DataManager.listCorruptFiles()` (сортировка по
/// timestamp). `hasPending` — `<base>.recovery-pending.json` существует.
/// `wasQuarantined` — `DataManager.wasQuarantined` (карантин активен:
/// main или pending, а также legacy-сирота — main отсутствует, но есть
/// `.corrupt-*`/pending-corrupt). `mainQuarantined` —
/// `DataManager.mainQuarantined` (main повреждён **или отсутствует**, но
/// есть/был его карантин; при валидном pending — если main битый или
/// отсутствует с corrupt-копией). `isReferenceTable` —
/// `DataManager.isReferenceTable` (для `settings` дополнительно
/// `uniqueKeyOf` по `profileId`).
///
/// `corruptFiles.isEmpty && !hasPending && mainQuarantined` — «карантин
/// без копии»: main битый/отсутствует, копию удалили вручную. Такой
/// base остаётся в кэше (баннер виден), но в диалоге доступен только
/// read-only блок. Условие попадания base в кэш не менялось.
class CorruptionInfo {
  final String base;
  final List<CorruptFile> corruptFiles;
  final bool hasPending;
  final bool wasQuarantined;
  final bool isReferenceTable;

  /// Повреждён ли **основной** файл. Default `false` — старые
  /// конструкции в тестах компилируются без правок.
  final bool mainQuarantined;

  const CorruptionInfo({
    required this.base,
    required this.corruptFiles,
    required this.hasPending,
    required this.wasQuarantined,
    required this.isReferenceTable,
    this.mainQuarantined = false,
  });
}

/// Частично нечитаемый файл (skippedCount > 0) или marker lossy-save.
class SkippedRecordsInfo {
  final String base;
  final int count;
  final String? snapshotPath;
  final bool hasPreSkip;

  const SkippedRecordsInfo({
    required this.base,
    required this.count,
    required this.snapshotPath,
    required this.hasPreSkip,
  });
}

/// Отчёт `_reportOrphanedReferences`: сколько ссылок на отсутствующие
/// упражнения/профили/категории осталось в данных. Cleanup **ничего не
/// удаляет** — это только предупреждение.
class OrphanReport {
  final int workoutsOrphaned;
  final int plannedOrphaned;
  final int daysAffected;
  final int profileOrphaned;
  final int categoryOrphaned;
  final bool deferred;

  const OrphanReport({
    this.workoutsOrphaned = 0,
    this.plannedOrphaned = 0,
    this.daysAffected = 0,
    this.profileOrphaned = 0,
    this.categoryOrphaned = 0,
    this.deferred = false,
  });

  bool get isEmpty =>
      workoutsOrphaned == 0 &&
      plannedOrphaned == 0 &&
      daysAffected == 0 &&
      profileOrphaned == 0 &&
      categoryOrphaned == 0 &&
      !deferred;

  int get totalOrphaned => workoutsOrphaned + plannedOrphaned;

  @override
  String toString() =>
      'OrphanReport(workouts=$workoutsOrphaned, '
      'planned=$plannedOrphaned, days=$daysAffected, '
      'profiles=$profileOrphaned, categories=$categoryOrphaned, '
      'deferred=$deferred)';
}

/// Карантины, pending и skipped: пересборка сводки и обёртки recovery.
///
/// Вынесено из `AppDataStore`, чтобы у этой ответственности был один
/// файл и один владелец. Store делегирует геттеры и методы, поэтому
/// публичный API не меняется.
///
/// Не зависит от store: получает карту `base → менеджер`, колбэк
/// `reloadAll` (для recovery) и `notifyListeners` (для инкремента версии
/// с уведомлением).
class CorruptionMonitor {
  CorruptionMonitor({
    required this.managersByBase,
    required this.reloadAll,
    required this.notifyListeners,
  });

  /// `base` → менеджер (только `kCorruptionBases`; `app_state` не входит).
  final Map<String, EntityRepository> Function() managersByBase;

  /// Пересоздание менеджеров + `_loadAll` + notify. Нужен только
  /// recovery-обёрткам, не `refresh`.
  final Future<void> Function({StorageLease? lease}) reloadAll;

  final void Function({StorageLease? lease}) notifyListeners;

  List<CorruptionInfo>? _cache;
  List<SkippedRecordsInfo> _skipped = const [];
  OrphanReport? _notice;
  int _version = 0;

  List<CorruptionInfo>? get cache => _cache;
  int get version => _version;
  List<SkippedRecordsInfo> get skipped => _skipped;
  OrphanReport? get orphanNotice => _notice;
  int get totalSkippedRecords => _skipped.fold(0, (sum, i) => sum + i.count);
  bool get hasSkippedRecords => _skipped.isNotEmpty;

  /// `true`, если хотя бы у одного base есть pending (несохранённые
  /// изменения после повреждения). Опрашивает менеджеры **напрямую**,
  /// не через кэш: pending может появиться после `init` (например,
  /// `addWorkout` при карантине), и кэш будет устаревшим.
  bool get hasAnyPendingRecovery {
    final managers = managersByBase();
    for (final base in kCorruptionBases) {
      final m = managers[base];
      if (m is DataManager && m.hasPendingRecovery) return true;
    }
    return false;
  }

  /// `true`, если хотя бы у одного base есть **неразрешённый** карантин:
  /// `wasQuarantined` (битый main, pending или legacy-сирота). Read-only,
  /// синхронный, без I/O — опрашивает менеджеры напрямую, не кэш (он
  /// может отсутствовать/устареть). Исторические `.corrupt-*` при
  /// валидном main и `app_state` (не входит в `kCorruptionBases`) дают
  /// `false`.
  bool get hasAnyUnresolvedQuarantine {
    final managers = managersByBase();
    for (final base in kCorruptionBases) {
      final m = managers[base];
      if (m is DataManager && m.wasQuarantined) return true;
    }
    return false;
  }

  /// Помечает отчёт об orphan-ссылках показанным. Идемпотентно.
  void acknowledgeOrphanNotice() {
    _notice = null;
  }

  /// Фиксирует отчёт `_reportOrphanedReferences`.
  void setOrphanNotice(OrphanReport? report) {
    _notice = report;
  }

  /// Пересобирает кэш по `kCorruptionBases`, инкрементит версию и, если
  /// `notify`, уведомляет слушателей. Версия инкрементится **до** notify.
  Future<void> refresh({bool notify = true, StorageLease? lease}) async {
    final result = <CorruptionInfo>[];
    final skipped = <SkippedRecordsInfo>[];
    final managers = managersByBase();
    for (final base in kCorruptionBases) {
      final m = managers[base];
      if (m is! DataManager) continue;

      // Частично нечитаемый файл карантина не создаёт: баннер отдельный.
      final hasPreSkip = await m.hasPreSkipSnapshot();
      if (m.skippedCount > 0 || hasPreSkip) {
        skipped.add(
          SkippedRecordsInfo(
            base: base,
            count: m.skippedCount,
            snapshotPath: m.preSkipSnapshotPath,
            hasPreSkip: hasPreSkip,
          ),
        );
      }

      final files = await m.listCorruptFiles();
      final hasPending = m.hasPendingRecovery;
      // «Карантин без копии» (main битый, файлы удалены) тоже виден:
      // иначе баннер/диалог исчезают, а карантин не разрешён.
      if (files.isEmpty && !hasPending && !m.mainQuarantined) continue;
      result.add(
        CorruptionInfo(
          base: base,
          corruptFiles: files,
          hasPending: hasPending,
          wasQuarantined: m.wasQuarantined,
          isReferenceTable: m.isReferenceTable,
          mainQuarantined: m.mainQuarantined,
        ),
      );
    }
    _cache = result;
    _skipped = skipped;
    _version++;
    if (notify) notifyListeners(lease: lease);
  }

  /// То же, но без `notifyListeners`. Используется в `init`/`reloadAll`
  /// и в pending-ветке `_mutate`/`_mutateVoid` (там notify делает
  /// вызывающий). Версия всё равно инкрементится — `WorkoutTable`
  /// сравнивает её, чтобы пересобрать баннер.
  ///
  /// **Никогда не пробрасывает исключения (H2).**
  /// `DataManager.listCorruptFiles()` делает реальный I/O
  /// (`Directory.list` + `File.length`): каталог может исчезнуть, права
  /// смениться, диск — отвалиться. Если дать ошибке выйти, в `_mutate`
  /// она подменит `PendingWriteException` — и UI покажет красную
  /// «Ошибку» на **успешную** запись в pending.
  Future<void> refreshSilent({StorageLease? lease}) async {
    try {
      await refresh(notify: false, lease: lease);
    } catch (e, st) {
      debugPrint('CorruptionMonitor.refreshSilent failed: $e\n$st');
    }
  }

  /// Применяет восстановленные данные к менеджеру `base`, затем
  /// перезагружает store (все менеджеры + notify). При неудаче —
  /// обновляет кэш карантинов, чтобы UI показал актуальное состояние.
  Future<RecoveryApplyResult> applyRecovery(
    String base,
    File corruptFile,
    List<dynamic> recovered, {
    StorageLease? lease,
  }) async {
    final manager = managersByBase()[base];
    if (manager is! DataManager) {
      return RecoveryApplyResult.failure('Неизвестный base: $base');
    }
    final RecoveryApplyResult result;
    if (lease != null) {
      result = await manager.applyRecoveryLeased(corruptFile, recovered, lease);
    } else {
      result = await manager.applyRecovery(corruptFile, recovered);
    }
    if (result.success) {
      // пересоздаёт менеджеры, notify, silent-refresh
      await reloadAll(lease: lease);
    } else {
      await refresh(lease: lease);
    }
    return result;
  }

  /// Пробует восстановить содержимое `corruptFile` для base `base`.
  /// `RecoveryAttempt<dynamic>` ковариантен:
  /// `RecoveryAttempt<WorkoutEntry>` — подтип `RecoveryAttempt<dynamic>`.
  Future<RecoveryAttempt<dynamic>> tryRecoverCorrupt(
    String base,
    File corruptFile,
  ) async {
    final manager = managersByBase()[base];
    if (manager is! DataManager) {
      return RecoveryAttempt<dynamic>.failure('Неизвестный base: $base');
    }
    return await manager.tryRecoverCorrupt(corruptFile);
  }

  /// Разрешает карантин для `base`: удаляет pending, перезаписывает
  /// main текущими `_entries`, перезагружает store.
  Future<void> dismissQuarantine(
    String base, {
    StorageLease? lease,
  }) async {
    final manager = managersByBase()[base];
    if (manager is! DataManager) return;
    if (lease != null) {
      await manager.dismissQuarantineLeased(lease);
    } else {
      await manager.dismissQuarantine();
    }
    await reloadAll(lease: lease);
  }

  /// Удаляет один файл карантина и обновляет кэш.
  ///
  /// `base` может быть `<base>.recovery-pending` для pending-corrupt:
  /// нормализуем до менеджера.
  Future<void> deleteCorruptFile(
    String base,
    File f, {
    StorageLease? lease,
  }) async {
    final normalized = base.endsWith('.recovery-pending')
        ? base.substring(0, base.length - '.recovery-pending'.length)
        : base;
    final manager = managersByBase()[normalized];
    if (manager is! DataManager) return;
    try {
      if (lease != null) {
        await manager.deleteCorruptFileLeased(f, lease);
      } else {
        await manager.deleteCorruptFile(f);
      }
    } finally {
      await refreshSilent(lease: lease);
    }
  }
}
