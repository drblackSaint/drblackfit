import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/base_entry.dart';
import '../data/entity_repository.dart';

/// Снимок записей группы менеджеров и откат к нему при сбое каскада.
///
/// Зачем: каскад (например, `deleteProfile`) пишет несколько JSON-файлов
/// последовательно. Если запись упадёт на середине, часть файлов уже
/// перезаписана, а часть — нет. `_mutate`/`_mutateVoid` откат не делают,
/// поэтому каскад оборачивается в эту транзакцию.
///
/// Гарантия — **консистентность в сессии**: память менеджеров и кэш store
/// возвращаются в состояние до операции. Файлы перезаписываются тем же
/// содержимым через штатный `DataManager._saveData` (tmp + rename); если
/// сбой вызван отказом диска, откатные записи тоже упадут — память
/// останется правильной, файлы могут остаться частичными. Настоящая
/// атомарность across files требует журнала/byte-snapshot — отдельная
/// задача (`plans/spec/09-known-issues.md § Watchlist`).
///
/// Контракт `EntityRepository` не меняется: снимок — `getAllEntries()`,
/// откат — `insertAll`/`updateAll`/`deleteAll`. Поэтому прямой записи в
/// main-файл здесь нет.
class MultiManagerTransaction {
  /// [writeOrder] — менеджеры **в порядке записи** каскада. Откат идёт
  /// в обратном порядке (для будущего SQLite с FK).
  MultiManagerTransaction(Iterable<EntityRepository> writeOrder)
      : _managers = List<EntityRepository>.of(writeOrder);

  final List<EntityRepository> _managers;
  final Map<EntityRepository, List<BaseEntry>> _before = {};

  /// Снимок текущих записей всех участников. Синхронный, только память.
  void begin() {
    for (final m in _managers) {
      _before[m] = m.getAllEntries().cast<BaseEntry>().toList();
    }
  }

  /// Возвращает результат [body]; при исключении откатывает участников и
  /// пробрасывает исходное исключение.
  Future<T> run<T>(Future<T> Function() body) async {
    begin();
    try {
      final result = await body();
      _before.clear();
      return result;
    } catch (_) {
      await rollback();
      rethrow;
    }
  }

  /// Восстанавливает участников к снимку. Best-effort: сбой отката одного
  /// менеджера логируется и не мешает остальным и не подменяет исходное
  /// исключение.
  ///
  /// `true` — если хотя бы один менеджер отличался и был восстановлен
  /// (по этому флагу store решает, пересобирать ли кэш).
  Future<bool> rollback() async {
    var changed = false;
    for (final m in _managers.reversed) {
      final before = _before[m];
      if (before == null) continue;
      try {
        changed |= await _restore(m, before);
      } catch (e, st) {
        debugPrint('MultiManagerTransaction: rollback failed: $e\n$st');
      }
    }
    _before.clear();
    return changed;
  }

  Future<bool> _restore(EntityRepository repo, List<BaseEntry> before) async {
    final current = repo.getAllEntries().cast<BaseEntry>();
    final beforeById = {for (final e in before) e.id: e};
    final currentIds = {for (final e in current) e.id};

    final toInsert = [
      for (final e in before)
        if (!currentIds.contains(e.id)) e,
    ];
    final toUpdate = <int, BaseEntry>{
      for (final e in current)
        if (beforeById.containsKey(e.id) &&
            _json(e) != _json(beforeById[e.id]!))
          e.id: beforeById[e.id]!,
    };
    final toDelete = [
      for (final e in current)
        if (!beforeById.containsKey(e.id)) e.id,
    ];

    if (toInsert.isEmpty && toUpdate.isEmpty && toDelete.isEmpty) {
      return false;
    }

    // insert/update раньше delete: файл не остаётся пустым, если откат
    // оборвётся на середине.
    if (toInsert.isNotEmpty) await repo.insertAll(toInsert);
    if (toUpdate.isNotEmpty) await repo.updateAll(toUpdate);
    if (toDelete.isNotEmpty) await repo.deleteAll(toDelete);
    return true;
  }

  static String _json(BaseEntry e) => jsonEncode(e.toMap());
}
