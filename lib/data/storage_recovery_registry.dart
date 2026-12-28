import 'dart:io';

import 'package:flutter/foundation.dart';

import 'storage_write_gate.dart';

/// Общий для store, DataManager и статических backup/import реестр
/// барьеров и владельцев транзакций.
///
/// Ключ — канонический путь docsDir из [canonicalize]. Класс не делает
/// I/O, кроме [canonicalize] и read-only [hasPreparedJournal].
final class StorageRecoveryRegistry {
  StorageRecoveryRegistry._();

  static const String serviceDirName = '.drblackfit_tx';

  static final Map<String, bool> _cacheNeedsResync = {};
  static final Map<StorageLease, _TransactionOwner> _transactionOwners = {};
  static final Map<String, StorageLease> _resyncOwners = {};

  /// Канонизирует каталог: `resolveSymbolicLinks` (убирает `..`/`.` и
  /// символические ссылки). На Windows ключ приводится к нижнему
  /// регистру. Каталог должен существовать.
  static Future<String> canonicalize(Directory dir) async {
    final resolved = await dir.resolveSymbolicLinks();
    var key = resolved;
    // Убираем завершающий разделитель, кроме корня диска/`/`.
    while (key.length > 1 &&
        (key.endsWith(Platform.pathSeparator) ||
            key.endsWith('/') ||
            key.endsWith('\\'))) {
      final trimmed = key.substring(0, key.length - 1);
      if (Platform.isWindows && RegExp(r'^[A-Za-z]:$').hasMatch(trimmed)) {
        break;
      }
      key = trimmed;
    }
    if (Platform.isWindows) key = key.toLowerCase();
    return key;
  }

  /// `true`, если в `<dir>/.drblackfit_tx` есть **любой** каталог `tx-*`
  /// (валидный, без manifest, без COMMITTED, с битым содержимым).
  ///
  /// `build-*`/`retired-*` сами по себе барьером не являются.
  /// Метод read-only: ничего не восстанавливает и не удаляет.
  static Future<bool> hasPreparedJournal(Directory dir) async {
    final txDir = Directory('${dir.path}/$serviceDirName');
    if (!await txDir.exists()) return false;
    await for (final entity in txDir.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = entity.path.split(RegExp(r'[\\/]')).last;
      if (name.startsWith('tx-')) return true;
    }
    return false;
  }

  static void setCacheNeedsResync(String canonicalDir, bool value) {
    if (value) {
      _cacheNeedsResync[canonicalDir] = true;
    } else {
      _cacheNeedsResync.remove(canonicalDir);
    }
  }

  static bool cacheNeedsResync(String canonicalDir) =>
      _cacheNeedsResync[canonicalDir] ?? false;

  /// Только cache-барьер; prepared-журнал проверяется отдельно
  /// асинхронным [hasPreparedJournal].
  static bool isBlocked(String canonicalDir) => cacheNeedsResync(canonicalDir);

  static bool _isUsableLease(StorageLease lease) =>
      lease.isActive && identical(lease.gate, StorageWriteGate.shared);

  /// Регистрирует lease владельцем активной транзакции.
  ///
  /// Владелец получает право писать только объявленные [allowedFileNames]
  /// и только пока lease активен и не очищен.
  static void registerTransactionOwner(
    StorageLease lease,
    String canonicalDir,
    String txId,
    Set<String> allowedFileNames,
  ) {
    if (!_isUsableLease(lease)) {
      throw StateError(
        'StorageRecoveryRegistry.registerTransactionOwner: '
        'lease неактивен или не принадлежит StorageWriteGate.shared',
      );
    }
    if (_transactionOwners.containsKey(lease)) {
      throw StateError(
        'StorageRecoveryRegistry.registerTransactionOwner: '
        'lease уже зарегистрирован как владелец транзакции',
      );
    }
    _transactionOwners[lease] = _TransactionOwner(
      canonicalDir: canonicalDir,
      txId: txId,
      allowedFileNames: Set<String>.of(allowedFileNames),
    );
  }

  static bool isTransactionOwner(
    StorageLease lease,
    String canonicalDir,
    String fileName,
  ) {
    if (!_isUsableLease(lease)) return false;
    final owner = _transactionOwners[lease];
    if (owner == null) return false;
    if (owner.canonicalDir != canonicalDir) return false;
    return owner.allowedFileNames.contains(fileName);
  }

  static void clearTransactionOwner(StorageLease lease) {
    _transactionOwners.remove(lease);
  }

  /// Регистрирует store-владельца доверенной перезагрузки. Обходит
  /// только cache-барьер (не prepared).
  static void registerResyncOwner(StorageLease lease, String canonicalDir) {
    if (!_isUsableLease(lease)) {
      throw StateError(
        'StorageRecoveryRegistry.registerResyncOwner: '
        'lease неактивен или не принадлежит StorageWriteGate.shared',
      );
    }
    final existing = _resyncOwners[canonicalDir];
    if (existing != null && !identical(existing, lease)) {
      throw StateError(
        'StorageRecoveryRegistry.registerResyncOwner: '
        'для каталога уже есть resync-владелец',
      );
    }
    _resyncOwners[canonicalDir] = lease;
  }

  static bool isResyncOwner(StorageLease lease, String canonicalDir) {
    if (!_isUsableLease(lease)) return false;
    return identical(_resyncOwners[canonicalDir], lease);
  }

  static void clearResyncOwner(StorageLease lease) {
    _resyncOwners.removeWhere((_, owner) => identical(owner, lease));
  }

  @visibleForTesting
  static void resetForTests() {
    _cacheNeedsResync.clear();
    _transactionOwners.clear();
    _resyncOwners.clear();
  }
}

final class _TransactionOwner {
  final String canonicalDir;
  final String txId;
  final Set<String> allowedFileNames;

  const _TransactionOwner({
    required this.canonicalDir,
    required this.txId,
    required this.allowedFileNames,
  });
}
