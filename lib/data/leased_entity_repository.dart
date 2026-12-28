import 'dart:io';

import 'base_entry.dart';
import 'data_manager.dart';
import 'entity_repository.dart';
import 'storage_write_gate.dart';

/// Явный leased-контракт репозитория.
///
/// Отдельный от [EntityRepository] интерфейс: методы с суффиксом `Leased`
/// не берут `StorageWriteGate.shared.run` повторно, а выполняются под
/// переданным активным lease того же [StorageWriteGate.shared].
///
/// [DataManager] реализует оба интерфейса. Обычные fake-репозитории
/// остаются на [EntityRepository].
abstract interface class LeasedEntityRepository<T extends BaseEntry> {
  List<T> getAllEntries();

  Future<void> initLeased({
    required Directory directory,
    required StorageLease lease,
  });

  Future<int> addEntryLeased(T entry, StorageLease lease);
  Future<void> insertEntryLeased(T entry, StorageLease lease);
  Future<List<int>> addAllLeased(List<T> entries, StorageLease lease);
  Future<void> insertAllLeased(List<dynamic> entries, StorageLease lease);
  Future<void> updateEntryLeased(int id, T entry, StorageLease lease);
  Future<void> updateAllLeased(Map<int, dynamic> entries, StorageLease lease);
  Future<void> deleteEntryLeased(int id, StorageLease lease);
  Future<void> deleteAllLeased(List<int> ids, StorageLease lease);
  Future<RecoveryApplyResult> applyRecoveryLeased(
    File corruptFile,
    List<dynamic> recoveredRaw,
    StorageLease lease,
  );
  Future<List<String>> dismissQuarantineLeased(
    StorageLease lease, {
    File? source,
  });
  Future<void> deleteCorruptFileLeased(File f, StorageLease lease);
}

/// Адаптер [EntityRepository] поверх leased-методов **того же** lease.
///
/// Нужен для fallback-отката [MultiManagerTransaction]: участники-
/// `DataManager` в каскаде store оборачиваются в этот адаптер, чтобы
/// откат не вызывал публичные mutating-методы (они взяли бы gate
/// повторно и получили `StateError`). Fake-репозитории не оборачиваются.
final class LeasedRepositoryAdapter<T extends BaseEntry>
    implements EntityRepository<T> {
  LeasedRepositoryAdapter(this._inner, this._lease);

  final LeasedEntityRepository<T> _inner;
  final StorageLease _lease;

  void _checkLease() {
    if (!identical(_lease.gate, StorageWriteGate.shared) ||
        !_lease.isActive) {
      throw StateError(
        'LeasedRepositoryAdapter: lease неактивен или принадлежит '
        'другому gate',
      );
    }
  }

  @override
  Future<void> init() async {
    _checkLease();
    // В каскаде не используется; gate не берёт.
  }

  @override
  List<T> getAllEntries() {
    _checkLease();
    return _inner.getAllEntries();
  }

  @override
  Future<int> addEntry(T entry) {
    _checkLease();
    return _inner.addEntryLeased(entry, _lease);
  }

  @override
  Future<void> insertEntry(T entry) {
    _checkLease();
    return _inner.insertEntryLeased(entry, _lease);
  }

  @override
  Future<void> updateEntry(int id, T entry) {
    _checkLease();
    return _inner.updateEntryLeased(id, entry, _lease);
  }

  @override
  Future<void> deleteEntry(int id) {
    _checkLease();
    return _inner.deleteEntryLeased(id, _lease);
  }

  @override
  Future<List<int>> addAll(List<T> entries) {
    _checkLease();
    return _inner.addAllLeased(entries, _lease);
  }

  @override
  Future<void> insertAll(List<dynamic> entries) {
    _checkLease();
    return _inner.insertAllLeased(entries, _lease);
  }

  @override
  Future<void> updateAll(Map<int, dynamic> entries) {
    _checkLease();
    return _inner.updateAllLeased(entries, _lease);
  }

  @override
  Future<void> deleteAll(List<int> ids) {
    _checkLease();
    return _inner.deleteAllLeased(ids, _lease);
  }
}
