import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../constants.dart';
import 'rest_notification_service.dart';

/// Управляет таймером отдыха.
///
/// Runtime-состояние, не привязано к `AppDataStore`.
///
/// Если передан [notifications], при `start` планируется локальное
/// уведомление на `endsAt` — оно сработает, даже если приложение
/// в фоне или на экране блокировки. При `stop` / `_finish` /
/// `addTime` уведомление отменяется или перепланируется.
class RestTimerController extends ChangeNotifier {
  RestTimerController({
    DateTime Function()? now,
    void Function()? playSound,
    void Function()? vibrate,
    RestNotificationService? notifications,
  })  : _now = now ?? DateTime.now,
        _playSound = playSound ?? _defaultPlaySound,
        _vibrate = vibrate ?? _defaultVibrate,
        // Параметр `notifications` — публичное имя, поле `_notifications`
        // — приватное. `this._notifications` в named-параметре дал бы
        // публичный аргумент `_notifications:`, что нежелательно.
        // ignore: prefer_initializing_formals
        _notifications = notifications;

  final DateTime Function() _now;
  final void Function() _playSound;
  final void Function() _vibrate;
  final RestNotificationService? _notifications;

  DateTime? _endsAt;
  int _totalSeconds = 0;
  Timer? _ticker;
  bool _justFinished = false;

  /// `true`, если завершение уже было доставлено (в foreground через
  /// `_finish` или в background через scheduled-уведомление). Блокирует
  /// повторный сигнал в `onAppResumed`.
  bool _notificationDelivered = false;

  /// `null` — статус неизвестен (ещё не спрашивали) или платформа без
  /// permission-модели; `false` — пользователь отказал.
  bool? _notificationsAllowed;

  /// `false` — пользователь отказал в разрешении на уведомления:
  /// сигнал таймера не придёт, когда приложение в фоне. `null` — не
  /// спрашивали. Ставится из main.dart после requestPermission().
  bool? get notificationsAllowed => _notificationsAllowed;

  void setNotificationsAllowed(bool granted) {
    if (_notificationsAllowed == granted) return;
    _notificationsAllowed = granted;
    notifyListeners();
  }

  bool get isActive => _endsAt != null;
  bool get justFinished => _justFinished;
  int get totalSeconds => _totalSeconds;

  Duration get remaining {
    if (_endsAt == null) return Duration.zero;
    final diff = _endsAt!.difference(_now());
    return diff.isNegative ? Duration.zero : diff;
  }

  double get progress {
    if (_totalSeconds <= 0) return 0.0;
    final rem = remaining.inMilliseconds / 1000.0;
    final p = 1.0 - (rem / _totalSeconds);
    return p.clamp(0.0, 1.0);
  }

  void start(int seconds) {
    if (kDebugMode) {
      debugPrint(
        '[RestTimer] start($seconds), '
        'notifications=${_notifications != null}',
      );
    }
    if (seconds < kRestDurationMinSeconds ||
        seconds > kRestDurationMaxSeconds) {
      throw ArgumentError(
        'seconds must be between $kRestDurationMinSeconds and '
        '$kRestDurationMaxSeconds',
      );
    }
    _ticker?.cancel();
    _endsAt = _now().add(Duration(seconds: seconds));
    _totalSeconds = seconds;
    _justFinished = false;
    _notificationDelivered = false;
    _startTicker();
    _scheduleNotification();
    notifyListeners();
  }

  void _scheduleNotification() {
    final n = _notifications;
    final ends = _endsAt;
    if (n == null || ends == null) return;
    // Fire-and-forget: start() синхронный, планирование не должно
    // блокировать UI.
    unawaited(
      n.scheduleAt(ends).catchError((Object e, StackTrace _) {
        debugPrint('[RestTimerController] scheduleAt failed: $e');
      }),
    );
  }

  void stop() {
    _ticker?.cancel();
    _ticker = null;
    _endsAt = null;
    _totalSeconds = 0;
    _justFinished = false;
    _notificationDelivered = false;
    _notifications?.cancel(); // отменяем pending уведомление
    notifyListeners();
  }

  void addTime(int deltaSeconds) {
    if (_endsAt == null) return;
    _endsAt = _endsAt!.add(Duration(seconds: deltaSeconds));
    if (_endsAt!.isBefore(_now())) {
      _finish();
    } else {
      // zonedSchedule с тем же id перезаписывает pending.
      _scheduleNotification();
      notifyListeners();
    }
  }

  void _startTicker() {
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      _onTick();
    });
  }

  void _onTick() {
    if (!isActive) return;
    if (remaining == Duration.zero) {
      _finish();
    } else {
      notifyListeners();
    }
  }

  void _finish() {
    _ticker?.cancel();
    _ticker = null;
    _endsAt = null;
    _justFinished = true;
    _notificationDelivered = true;
    _playSound();
    _vibrate();
    notifyListeners();
  }

  /// Вызывается из `WidgetsBindingObserver.didChangeAppLifecycleState`.
  ///
  /// Если завершение уже доставлено (в foreground `_finish` или
  /// scheduled-уведомлением в фоне) — повторно не сигналим.
  void onAppResumed() {
    if (_notificationDelivered) return;
    _onTick();
  }

  void acknowledgeFinish() {
    if (!_justFinished) return;
    _justFinished = false;
    _notificationDelivered = false;
    _notifications?.cancel();
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _ticker = null;
    _endsAt = null;
    _totalSeconds = 0;
    _justFinished = false;
    _notificationDelivered = false;
    // _notifications.dispose() НЕ вызываем — сервис singleton.
    super.dispose();
  }

  static void _defaultPlaySound() {
    SystemSound.play(SystemSoundType.alert);
  }

  static void _defaultVibrate() {
    HapticFeedback.heavyImpact();
  }
}