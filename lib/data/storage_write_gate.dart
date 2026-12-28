import 'dart:async';

import 'package:flutter/foundation.dart';

/// Явный lease критической секции [StorageWriteGate].
///
/// Активен только внутри `action`, переданного в
/// [StorageWriteGate.run]. Закрывается gate в `finally` до выполнения
/// post-release callback'ов.
final class StorageLease {
  StorageLease._(this._gate);

  final StorageWriteGate _gate;
  bool _active = true;
  final List<void Function()> _postRelease = [];

  StorageWriteGate get gate => _gate;

  /// `false` после выхода из `action` (и до запуска post-release
  /// callback'ов).
  bool get isActive => _active;

  /// Регистрирует действие, которое выполнится после закрытия lease,
  /// вне зоны action, но до запуска следующего FIFO-элемента.
  ///
  /// Разрешён только пока lease активен; иначе — [StateError].
  void addPostRelease(void Function() action) {
    if (!_active) {
      throw StateError('StorageLease.addPostRelease: lease уже неактивен');
    }
    _postRelease.add(action);
  }

  void _close() {
    _active = false;
  }

  void _drainPostRelease() {
    final callbacks = List<void Function()>.of(_postRelease);
    _postRelease.clear();
    for (final callback in callbacks) {
      try {
        callback();
      } catch (e, st) {
        // Ошибка уведомления не должна превращать успешную операцию в
        // ошибку и не должна блокировать очередь.
        debugPrint('StorageWriteGate: post-release callback failed: $e\n$st');
      }
    }
  }
}

final class _QueuedRun {
  final Future<void> Function() task;

  _QueuedRun(this.task);
}

/// FIFO-очередь критических секций хранилища. Нереентерабельна.
///
/// Вложенный `run` из зоны активного lease бросает [StateError], не
/// встаёт в очередь и не переиспользует текущий lease. Для повторного
/// входа вложенный код обязан получить [StorageLease] параметром.
///
/// Очередь намеренно построена на собственной очереди и цикле, а не на
/// цепочке `await previousFuture`: future, завершённый в другой зоне
/// (например, в setUp теста), не должен становиться точкой ожидания
/// внутри fake-async зоны.
final class StorageWriteGate {
  StorageWriteGate._();

  static final StorageWriteGate shared = StorageWriteGate._();

  static final Object _activeZoneKey = Object();

  final List<_QueuedRun> _queue = [];
  bool _pumping = false;

  /// `true`, пока в очереди есть работа или активен lease/callback'и.
  bool get isBusy => _pumping || _queue.isNotEmpty;

  /// Ставит [action] в FIFO. Ошибка action доходит только до его
  /// caller'а и не ломает следующие вызовы. Хвост всегда освобождается.
  Future<T> run<T>(Future<T> Function(StorageLease lease) action) {
    if (Zone.current[_activeZoneKey] != null) {
      return Future<T>.error(
        StateError(
          'StorageWriteGate.run: повторный вход из зоны активного lease '
          'запрещён — передайте StorageLease явно',
        ),
      );
    }

    final completer = Completer<T>();
    final callerZone = Zone.current;
    _queue.add(
      _QueuedRun(() async {
        final lease = StorageLease._(this);
        late T result;
        Object? error;
        StackTrace? stackTrace;
        try {
          result = await callerZone.run(
            () => runZoned<Future<T>>(
              () => action(lease),
              zoneValues: {_activeZoneKey: true},
            ),
          );
        } catch (e, st) {
          error = e;
          stackTrace = st;
        }

        // Lease закрывается ДО callback'ов: listener не должен видеть
        // активный замок и не должен уметь писать «внутри» него.
        lease._close();
        try {
          lease._drainPostRelease();
        } finally {
          if (error != null) {
            callerZone.run(() {
              completer.completeError(
                error!,
                stackTrace ?? StackTrace.current,
              );
            });
          } else {
            callerZone.run(() => completer.complete(result));
          }
        }
      }),
    );

    if (!_pumping) {
      _pumping = true;
      _pump();
    }
    return completer.future;
  }

  Future<void> _pump() async {
    while (_queue.isNotEmpty) {
      final entry = _queue.removeAt(0);
      try {
        await entry.task();
      } catch (e, st) {
        // entry.task сам ловит ошибку action; сюда попадает только
        // непредвиденное (например, ошибка runZoned). Очередь не
        // должна застревать.
        debugPrint('StorageWriteGate: queue entry failed: $e\n$st');
      }
    }
    _pumping = false;
  }

  /// Отдельный независимый gate для тестов.
  @visibleForTesting
  StorageWriteGate createForTesting() => StorageWriteGate._();
}
