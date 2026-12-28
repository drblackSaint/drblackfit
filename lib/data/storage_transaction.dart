import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import '../constants.dart';
import 'repository_exceptions.dart';
import 'storage_recovery_registry.dart';
import 'storage_write_gate.dart';

/// Исход проваленной транзакции журнала.
enum StorageTransactionDisposition {
  /// Откат по снимкам выполнен (или откат не требовался) — диск
  /// соответствует pre-image, память вызывающего нужно перечитать.
  rolledBack,

  /// Состояние требует recovery: валидного COMMITTED нет, но откат не
  /// подтверждён; пользовательские файлы не трогать.
  recoveryRequired,
}

/// Ошибка после начала body: хранит исходную ошибку операции и
/// диспозицию журнала.
final class StorageTransactionFailure implements Exception {
  final Object originalError;
  final StackTrace originalStackTrace;
  final StorageTransactionDisposition disposition;

  const StorageTransactionFailure({
    required this.originalError,
    required this.originalStackTrace,
    required this.disposition,
  });

  @override
  String toString() =>
      'StorageTransactionFailure($disposition): $originalError';
}

/// Журнал атомарных каскадов: `build → tx(prepared) → COMMITTED → retired`.
///
/// Не импортирует AppDataStore и не берёт gate: работает только под
/// активным lease, переданным вызывающим.
final class StorageTransaction {
  StorageTransaction._();

  static const String serviceDirName = '.drblackfit_tx';
  static const int manifestFormat = 1;

  static int _counter = 0;

  /// Тестовый hook. Вызывается в контрольных точках протокола; реальные
  /// тесты используют его для имитации сбоев. Сбрасывать в `tearDown`.
  @visibleForTesting
  static Future<void> Function(String point, Directory txDir)? debugHook;

  static Future<void> _hook(String point, Directory txDir) async {
    final hook = debugHook;
    if (hook != null) await hook(point, txDir);
  }

  static void _checkLease(StorageLease lease) {
    if (!identical(lease.gate, StorageWriteGate.shared) || !lease.isActive) {
      throw StateError(
        'StorageTransaction: lease неактивен или принадлежит не '
        'StorageWriteGate.shared',
      );
    }
  }

  static List<String> _normalizeFileNames(Iterable<String> fileNames) {
    final result = <String>[];
    final seen = <String>{};
    for (final name in fileNames) {
      if (!kKnownJsonFiles.contains(name)) continue;
      if (seen.add(name)) result.add(name);
    }
    return result;
  }

  static String _newId() {
    _counter++;
    return '${DateTime.now().microsecondsSinceEpoch}-$_counter';
  }

  static RepositoryIoException _txError(String operation, [Object? cause]) =>
      RepositoryIoException(
        fileName: serviceDirName,
        operation: operation,
        cause: cause,
      );

  /// Выполняет [body] внутри журнальной транзакции для [fileNames].
  static Future<T> run<T>({
    required Directory docsDir,
    required Iterable<String> fileNames,
    required StorageLease lease,
    required Future<T> Function() body,
  }) async {
    _checkLease(lease);
    final String key;
    try {
      key = await StorageRecoveryRegistry.canonicalize(docsDir);
      if (await StorageRecoveryRegistry.hasPreparedJournal(docsDir) ||
          StorageRecoveryRegistry.cacheNeedsResync(key)) {
        throw _txError('transaction-recovery');
      }
      // Проверка ещё раз непосредственно перед build (между await'ами мог
      // появиться tx-*; FIFO-ownership у вызывающего уже есть).
      if (await StorageRecoveryRegistry.hasPreparedJournal(docsDir)) {
        throw _txError('transaction-recovery');
      }
    } on RepositoryIoException {
      rethrow;
    } catch (e, st) {
      debugPrint('StorageTransaction: barrier check failed: $e\n$st');
      throw _txError('transaction-recovery', e);
    }

    final names = _normalizeFileNames(fileNames);
    final txId = _newId();
    final serviceDir = Directory('${docsDir.path}/$serviceDirName');
    final buildDir = Directory('${serviceDir.path}/build-$txId');
    final txDir = Directory('${serviceDir.path}/tx-$txId');

    // ===== Подготовка: build-<id> =====
    final List<_ManifestEntry> entries;
    try {
      await serviceDir.create(recursive: true);
      await buildDir.create(recursive: true);
      entries = <_ManifestEntry>[];
      for (var i = 0; i < names.length; i++) {
        final name = names[i];
        final nn = i.toString().padLeft(3, '0');
        _ManifestSlot? main;
        _ManifestSlot? pending;
        final mainFile = File('${docsDir.path}/$name');
        if (await mainFile.exists()) {
          final bytes = await mainFile.readAsBytes();
          final snapName = 'snap-$nn-main.bin';
          await _writeFlushed(File('${buildDir.path}/$snapName'), bytes);
          main = _ManifestSlot(
            size: bytes.length,
            crc: getCrc32(bytes),
            snapshot: snapName,
          );
        }
        final pendingFile = File('${docsDir.path}/$name.recovery-pending.json');
        if (await pendingFile.exists()) {
          final bytes = await pendingFile.readAsBytes();
          final snapName = 'snap-$nn-pending.bin';
          await _writeFlushed(File('${buildDir.path}/$snapName'), bytes);
          pending = _ManifestSlot(
            size: bytes.length,
            crc: getCrc32(bytes),
            snapshot: snapName,
          );
        }
        entries.add(
          _ManifestEntry(name: name, main: main, pending: pending),
        );
      }
      final manifest = <String, dynamic>{
        'format': manifestFormat,
        'txId': txId,
        'files': [for (final e in entries) e.toJson()],
      };
      await _writeFlushed(
        File('${buildDir.path}/manifest.json'),
        utf8.encode(jsonEncode(manifest)),
      );
      await _hook('after-build', buildDir);
    } catch (e, st) {
      debugPrint('StorageTransaction: build failed: $e\n$st');
      await _deleteQuietly(buildDir);
      throw _txError('transaction-snapshot', e);
    }

    // ===== Публикация: build → tx =====
    try {
      await _hook('publish', buildDir);
      await buildDir.rename(txDir.path);
    } catch (e) {
      // Перечитать фактическое состояние.
      bool? exists;
      try {
        await _hook('publish-check', txDir);
        exists = await txDir.exists();
      } catch (_) {
        exists = null;
      }
      if (exists == true) {
        // prepared опубликован — продолжаем.
      } else if (exists == false) {
        await _deleteQuietly(buildDir);
        throw _txError('transaction-recovery', e);
      } else {
        // Неопределимо: ничего не пишем в пользовательские файлы,
        // состояние оставляем как есть.
        throw _txError('transaction-recovery', e);
      }
    }

    // ===== Prepared опубликован =====
    StorageRecoveryRegistry.registerTransactionOwner(
      lease,
      key,
      txId,
      names.toSet(),
    );

    try {
      try {
        await _hook('after-publish', txDir);
      } catch (e, st) {
        // Сбой до body: пользовательские файлы не менялись, откат
        // безопасен (восстановит pre-image).
        final ok = await _rollback(
          txDir: txDir,
          txId: txId,
          docsDir: docsDir,
        );
        throw StorageTransactionFailure(
          originalError: e,
          originalStackTrace: st,
          disposition: ok
              ? StorageTransactionDisposition.rolledBack
              : StorageTransactionDisposition.recoveryRequired,
        );
      }

      if (StorageRecoveryRegistry.cacheNeedsResync(key)) {
        throw StorageTransactionFailure(
          originalError: _txError('transaction-recovery'),
          originalStackTrace: StackTrace.current,
          disposition: StorageTransactionDisposition.recoveryRequired,
        );
      }

      // ===== Body =====
      final T result;
      try {
        result = await body();
      } catch (e, st) {
        final ok = await _rollback(
          txDir: txDir,
          txId: txId,
          docsDir: docsDir,
        );
        throw StorageTransactionFailure(
          originalError: e,
          originalStackTrace: st,
          disposition: ok
              ? StorageTransactionDisposition.rolledBack
              : StorageTransactionDisposition.recoveryRequired,
        );
      }

      // ===== Фиксация =====
      if (StorageRecoveryRegistry.cacheNeedsResync(key)) {
        throw StorageTransactionFailure(
          originalError: _txError('transaction-recovery'),
          originalStackTrace: StackTrace.current,
          disposition: StorageTransactionDisposition.recoveryRequired,
        );
      }
      try {
        await _hook('body-returned', txDir);
      } catch (e, st) {
        throw StorageTransactionFailure(
          originalError: e,
          originalStackTrace: st,
          disposition: StorageTransactionDisposition.recoveryRequired,
        );
      }

      final marker = File('${txDir.path}/COMMITTED');
      final markerTmp = File('${txDir.path}/COMMITTED.tmp');
      Object? markerError;
      StackTrace? markerStack;
      try {
        await _hook('marker-write', txDir);
        await markerTmp.writeAsString('committed:$txId\n', flush: true);
        await _hook('marker-rename', txDir);
        await markerTmp.rename(marker.path);
      } catch (e, st) {
        markerError = e;
        markerStack = st;
      }

      bool? committed; // true — валиден, false — точно отсутствует, null — неизвестно
      if (markerError == null) {
        committed = true;
      } else {
        debugPrint(
          'StorageTransaction: marker write failed: $markerError\n$markerStack',
        );
        committed = await _readCommittedState(marker, txId);
        if (committed == null) {
          // Неопределимое состояние: пользовательские файлы не пишем,
          // tx остаётся для recovery.
          throw StorageTransactionFailure(
            originalError: markerError,
            originalStackTrace: markerStack ?? StackTrace.current,
            disposition: StorageTransactionDisposition.recoveryRequired,
          );
        }
        if (committed == false) {
          // Маркера точно нет — откат.
          final ok = await _rollback(
            txDir: txDir,
            txId: txId,
            docsDir: docsDir,
          );
          throw StorageTransactionFailure(
            originalError: markerError,
            originalStackTrace: markerStack ?? StackTrace.current,
            disposition: ok
                ? StorageTransactionDisposition.rolledBack
                : StorageTransactionDisposition.recoveryRequired,
          );
        }
      }

      // COMMITTED подтверждён: очистка best-effort, ошибка не отменяет
      // успех.
      await _retireCommittedTx(txDir, txId);
      return result;
    } finally {
      StorageRecoveryRegistry.clearTransactionOwner(lease);
    }
  }

  /// Восстанавливает снимки и убирает `tx-*` в `retired-*`.
  /// `true` — откат подтверждён и tx убран. `false` — recoveryRequired
  /// (tx остаётся).
  static Future<bool> _rollback({
    required Directory txDir,
    required String txId,
    required Directory docsDir,
  }) async {
    try {
      final _Manifest manifest;
      try {
        await _hook('before-manifest-read', txDir);
        manifest = await _readManifest(txDir, expectedTxId: txId);
      } catch (e, st) {
        debugPrint('StorageTransaction: manifest read failed: $e\n$st');
        return false;
      }
      // Валидация всех present-снимков до первой замены.
      final snapshots = <_SnapshotToVerify>[];
      for (var i = 0; i < manifest.entries.length; i++) {
        final entry = manifest.entries[i];
        for (final part in _Part.values) {
          final slot = part == _Part.main ? entry.main : entry.pending;
          if (slot == null) continue;
          final snapFile = File('${txDir.path}/${slot.snapshot}');
          final bytes = await snapFile.readAsBytes();
          if (bytes.length != slot.size || getCrc32(bytes) != slot.crc) {
            debugPrint(
              'StorageTransaction: snapshot mismatch '
              '${entry.name}/${part.name}',
            );
            return false;
          }
          snapshots.add(
            _SnapshotToVerify(
              index: i,
              part: part,
              name: entry.name,
              bytes: bytes,
            ),
          );
        }
      }

      // Восстановление. Любая ошибка после начала — прекратить, tx и
      // снимки остаются.
      for (final snap in snapshots) {
        try {
          await _hook(
            'restore:${snap.index.toString().padLeft(3, '0')}:${snap.part.name}',
            txDir,
          );
          final targetPath = snap.part == _Part.main
              ? '${docsDir.path}/${snap.name}'
              : '${docsDir.path}/${snap.name}.recovery-pending.json';
          final work = File(
            '${txDir.path}/work-${snap.index.toString().padLeft(3, '0')}'
            '-${snap.part.name}.tmp',
          );
          await _writeFlushed(work, snap.bytes);
          final written = await work.readAsBytes();
          if (written.length != snap.bytes.length ||
              getCrc32(written) != getCrc32(snap.bytes)) {
            return false;
          }
          await work.rename(targetPath);
        } catch (e, st) {
          debugPrint('StorageTransaction: restore failed: $e\n$st');
          return false;
        }
      }

      // absent: удалить появившийся целевой файл.
      for (final entry in manifest.entries) {
        for (final part in _Part.values) {
          final slot = part == _Part.main ? entry.main : entry.pending;
          if (slot != null) continue;
          final targetPath = part == _Part.main
              ? '${docsDir.path}/${entry.name}'
              : '${docsDir.path}/${entry.name}.recovery-pending.json';
          try {
            await _hook(
              'restore-absent:${entry.name}:${part.name}',
              txDir,
            );
            final target = File(targetPath);
            if (await target.exists()) {
              await target.delete();
            }
          } catch (e, st) {
            debugPrint('StorageTransaction: absent cleanup failed: $e\n$st');
            return false;
          }
        }
      }

      // tx → retired, затем best-effort удалить.
      return await _retireAfterRollback(txDir, txId);
    } catch (e, st) {
      debugPrint('StorageTransaction: rollback failed: $e\n$st');
      return false;
    }
  }

  static Future<bool> _retireAfterRollback(
    Directory txDir,
    String txId,
  ) async {
    final retired = Directory('${txDir.parent.path}/retired-$txId');
    try {
      await _hook('before-retire', txDir);
      await _removeRetiredTarget(retired);
      await txDir.rename(retired.path);
    } catch (e, st) {
      debugPrint('StorageTransaction: retire after rollback failed: $e\n$st');
      return false;
    }
    try {
      await _hook('retire-delete', retired);
    } catch (e) {
      debugPrint('StorageTransaction: retire delete hook failed: $e');
    }
    await _deleteQuietly(retired);
    return true;
  }

  static Future<void> _retireCommittedTx(
    Directory txDir,
    String txId,
  ) async {
    final retired = Directory('${txDir.parent.path}/retired-$txId');
    try {
      await _hook('before-retire', txDir);
      await _removeRetiredTarget(retired);
      await txDir.rename(retired.path);
    } catch (e, st) {
      // Успех не отменяется; tx с COMMITTED остаётся, store поставит
      // барьер и recovery дочистит.
      debugPrint('StorageTransaction: retire after commit failed: $e\n$st');
      return;
    }
    try {
      await _hook('retire-delete', retired);
    } catch (e) {
      debugPrint('StorageTransaction: retire delete hook failed: $e');
    }
    await _deleteQuietly(retired);
  }

  static Future<void> _removeRetiredTarget(Directory retired) async {
    try {
      if (await retired.exists()) {
        await retired.delete(recursive: true);
      }
    } catch (_) {}
  }

  /// Валидный/невалидный/отсутствующий COMMITTED.
  /// `true` — валиден, `false` — точно отсутствует, `null` — не определить.
  static Future<bool?> _readCommittedState(File marker, String txId) async {
    try {
      await _hook('marker-check', marker.parent);
      final exists = await marker.exists();
      if (!exists) return false;
      final content = await marker.readAsString();
      if (_isValidMarkerContent(content, txId)) return true;
      // Маркер есть, но невалиден — неопределимое состояние (не откат).
      return null;
    } catch (_) {
      return null;
    }
  }

  static bool _isValidMarkerContent(String content, String txId) =>
      content == 'committed:$txId\n' || content == 'committed:$txId';

  static Future<void> _writeFlushed(File file, List<int> bytes) async {
    await file.writeAsBytes(bytes, flush: true);
  }

  static Future<void> _deleteQuietly(Directory dir) async {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('StorageTransaction: delete failed ${dir.path}: $e');
    }
  }

  // ===== Manifest =====

  static Future<_Manifest> _readManifest(
    Directory txDir, {
    required String expectedTxId,
  }) async {
    final file = File('${txDir.path}/manifest.json');
    final text = await file.readAsString();
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('manifest is not a JSON object');
    }
    if (decoded['format'] != manifestFormat) {
      throw FormatException('unknown manifest format: ${decoded['format']}');
    }
    final txId = decoded['txId'];
    if (txId is! String || txId.isEmpty) {
      throw const FormatException('manifest txId missing');
    }
    if (txId != expectedTxId) {
      throw const FormatException('manifest txId mismatch');
    }
    final rawFiles = decoded['files'];
    if (rawFiles is! List) {
      throw const FormatException('manifest files missing');
    }
    final entries = <_ManifestEntry>[];
    final seen = <String>{};
    for (var i = 0; i < rawFiles.length; i++) {
      final raw = rawFiles[i];
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('manifest entry is not an object');
      }
      final name = raw['name'];
      if (name is! String ||
          !kKnownJsonFiles.contains(name) ||
          name.contains('/') ||
          name.contains('\\') ||
          name.contains('..') ||
          !seen.add(name)) {
        throw FormatException('invalid manifest file name: $name');
      }
      final nn = i.toString().padLeft(3, '0');
      _ManifestSlot? parseSlot(String key, String suffix) {
        final value = raw[key];
        if (value == null) return null;
        if (value is! Map<String, dynamic>) {
          throw FormatException('invalid manifest $key for $name');
        }
        final size = value['size'];
        final crc = value['crc'];
        if (size is! int || size < 0 || crc is! int) {
          throw FormatException('invalid manifest $key size/crc for $name');
        }
        final snapshot = value['snapshot'];
        final expectedSnapshot = 'snap-$nn-$suffix.bin';
        if (snapshot != null && snapshot != expectedSnapshot) {
          throw FormatException('invalid snapshot name for $name');
        }
        return _ManifestSlot(
          size: size,
          crc: crc,
          snapshot: expectedSnapshot,
        );
      }

      entries.add(
        _ManifestEntry(
          name: name,
          main: parseSlot('main', 'main'),
          pending: parseSlot('pending', 'pending'),
        ),
      );
    }
    return _Manifest(txId: txId, entries: entries);
  }

  // ===== recoverPending =====

  /// Лечит диск: `build-*`/`retired-*` — мусор; `tx-*` с валидным
  /// COMMITTED — не трогает пользовательские файлы, убирает каталог;
  /// без валидного маркера — полный откат по снимкам; битый
  /// маркер/манифест/снимок — fail-closed.
  ///
  /// Не трогает `cacheNeedsResync` и in-memory store.
  static Future<void> recoverPending(
    Directory docsDir,
    StorageLease lease,
  ) async {
    _checkLease(lease);
    final serviceDir = Directory('${docsDir.path}/$serviceDirName');
    final List<FileSystemEntity> entities;
    try {
      if (!await serviceDir.exists()) return;
      entities = await serviceDir.list(followLinks: false).toList();
    } catch (e, st) {
      debugPrint('StorageTransaction.recoverPending scan failed: $e\n$st');
      throw _txError('transaction-recovery', e);
    }
    // Сначала мусор.
    for (final entity in entities) {
      if (entity is! Directory) continue;
      final name = entity.path.split(RegExp(r'[\\/]')).last;
      if (name.startsWith('build-') || name.startsWith('retired-')) {
        await _deleteQuietly(entity);
      }
    }

    for (final entity in entities) {
      if (entity is! Directory) continue;
      final dirName = entity.path.split(RegExp(r'[\\/]')).last;
      if (!dirName.startsWith('tx-')) continue;
      final txId = dirName.substring(3);
      if (txId.isEmpty) {
        throw _txError('transaction-recovery');
      }
      // Валидируем manifest в любом случае (fail-closed).
      final _Manifest manifest;
      try {
        manifest = await _readManifest(entity, expectedTxId: txId);
      } catch (e) {
        throw _txError('transaction-recovery', e);
      }
      final marker = File('${entity.path}/COMMITTED');
      bool markerExists;
      try {
        markerExists = await marker.exists();
      } catch (e) {
        throw _txError('transaction-recovery', e);
      }
      if (markerExists) {
        String content;
        try {
          content = await marker.readAsString();
        } catch (e) {
          throw _txError('transaction-recovery', e);
        }
        if (!_isValidMarkerContent(content, txId)) {
          throw _txError('transaction-recovery');
        }
        // COMMITTED валиден: новые байты остаются, каталог убираем.
        final retired = Directory(
          '${serviceDir.path}/retired-$txId',
        );
        try {
          await _removeRetiredTarget(retired);
          await entity.rename(retired.path);
        } catch (e) {
          // Не удалось перенести — оставляем tx (барьер сохраняется);
          // fail-closed.
          throw _txError('transaction-recovery', e);
        }
        await _deleteQuietly(retired);
        continue;
      }

      // Нет COMMITTED: полный откат. Проверки снимков — внутри _rollback.
      // Для recoverPending ошибка валидации — fail-closed исключение.
      final ok = await _recoverRollback(
        txDir: entity,
        txId: txId,
        docsDir: docsDir,
        manifest: manifest,
      );
      if (!ok) {
        throw _txError('transaction-recovery');
      }
    }
  }

  static Future<bool> _recoverRollback({
    required Directory txDir,
    required String txId,
    required Directory docsDir,
    required _Manifest manifest,
  }) async {
    // Валидация всех снимков до первой замены.
    final snapshots = <_SnapshotToVerify>[];
    try {
      for (var i = 0; i < manifest.entries.length; i++) {
        final entry = manifest.entries[i];
        for (final part in _Part.values) {
          final slot = part == _Part.main ? entry.main : entry.pending;
          if (slot == null) continue;
          final bytes = await File(
            '${txDir.path}/${slot.snapshot}',
          ).readAsBytes();
          if (bytes.length != slot.size || getCrc32(bytes) != slot.crc) {
            return false;
          }
          snapshots.add(
            _SnapshotToVerify(
              index: i,
              part: part,
              name: entry.name,
              bytes: bytes,
            ),
          );
        }
      }
      for (final snap in snapshots) {
        await _hook(
          'recover-restore:${snap.index.toString().padLeft(3, '0')}:'
          '${snap.part.name}',
          txDir,
        );
        final targetPath = snap.part == _Part.main
            ? '${docsDir.path}/${snap.name}'
            : '${docsDir.path}/${snap.name}.recovery-pending.json';
        final work = File(
          '${txDir.path}/recover-work-'
          '${snap.index.toString().padLeft(3, '0')}-${snap.part.name}.tmp',
        );
        await _writeFlushed(work, snap.bytes);
        final written = await work.readAsBytes();
        if (written.length != snap.bytes.length ||
            getCrc32(written) != getCrc32(snap.bytes)) {
          return false;
        }
        await work.rename(targetPath);
      }
      for (final entry in manifest.entries) {
        for (final part in _Part.values) {
          final slot = part == _Part.main ? entry.main : entry.pending;
          if (slot != null) continue;
          final targetPath = part == _Part.main
              ? '${docsDir.path}/${entry.name}'
              : '${docsDir.path}/${entry.name}.recovery-pending.json';
          final target = File(targetPath);
          if (await target.exists()) await target.delete();
        }
      }
      final retired = Directory('${txDir.parent.path}/retired-$txId');
      await _removeRetiredTarget(retired);
      await txDir.rename(retired.path);
      await _deleteQuietly(retired);
      return true;
    } catch (e, st) {
      debugPrint('StorageTransaction.recoverPending rollback failed: $e\n$st');
      return false;
    }
  }
}

enum _Part { main, pending }

final class _ManifestSlot {
  final int size;
  final int crc;
  final String snapshot;

  const _ManifestSlot({
    required this.size,
    required this.crc,
    required this.snapshot,
  });

  Map<String, dynamic> toJson() => {
    'size': size,
    'crc': crc,
    'snapshot': snapshot,
  };
}

final class _ManifestEntry {
  final String name;
  final _ManifestSlot? main;
  final _ManifestSlot? pending;

  const _ManifestEntry({
    required this.name,
    required this.main,
    required this.pending,
  });

  Map<String, dynamic> toJson() => {
    'name': name,
    'main': main?.toJson(),
    'pending': pending?.toJson(),
  };
}

final class _Manifest {
  final String txId;
  final List<_ManifestEntry> entries;

  const _Manifest({required this.txId, required this.entries});
}

final class _SnapshotToVerify {
  final int index;
  final _Part part;
  final String name;
  final List<int> bytes;

  const _SnapshotToVerify({
    required this.index,
    required this.part,
    required this.name,
    required this.bytes,
  });
}
