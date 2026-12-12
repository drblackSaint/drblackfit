import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/utils/rest_notification_service.dart';

/// Fake-сервис уведомлений для unit-тестов. Считает вызовы,
/// ничего не планирует в реальном плагине.
class _FakeRestNotificationService implements RestNotificationService {
  int scheduleCalls = 0;
  int cancelCalls = 0;
  DateTime? lastScheduledAt;
  bool permission = true;

  @override
  bool get permissionGranted => permission;

  @override
  Future<void> init() async {}

  @override
  Future<bool> requestPermission() async => permission;

  @override
  Future<void> scheduleAt(DateTime endsAt) async {
    scheduleCalls++;
    lastScheduledAt = endsAt;
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('RestTimerController', () {
    late DateTime nowValue;
    late int playSoundCalls;
    late int vibrateCalls;
    late RestTimerController controller;

    setUp(() {
      nowValue = DateTime(2026, 1, 1, 12, 0, 0);
      playSoundCalls = 0;
      vibrateCalls = 0;
      controller = RestTimerController(
        now: () => nowValue,
        playSound: () => playSoundCalls++,
        vibrate: () => vibrateCalls++,
      );
    });

    tearDown(() {
      controller.dispose();
    });

    test('start(90) → isActive == true, remaining ~ 90 сек', () {
      controller.start(90);
      expect(controller.isActive, isTrue);
      expect(controller.totalSeconds, 90);
      expect(controller.remaining.inSeconds, closeTo(90, 1));
    });

    test('start(9) → ArgumentError', () {
      expect(() => controller.start(9), throwsArgumentError);
    });

    test('start(3601) → ArgumentError', () {
      expect(() => controller.start(3601), throwsArgumentError);
    });

    test('start(0) → ArgumentError', () {
      expect(() => controller.start(0), throwsArgumentError);
    });

    test('start(90) дважды → второй заменяет первый, totalSeconds нового', () {
      controller.start(90);
      controller.start(60);
      expect(controller.totalSeconds, 60);
      expect(controller.isActive, isTrue);
    });

    test('stop() → isActive == false, justFinished == false', () {
      controller.start(90);
      controller.stop();
      expect(controller.isActive, isFalse);
      expect(controller.justFinished, isFalse);
      expect(controller.totalSeconds, 0);
    });

    test('addTime(+15) → remaining увеличилось на 15', () {
      controller.start(90);
      final before = controller.remaining;
      controller.addTime(15);
      final after = controller.remaining;
      expect(after.inSeconds - before.inSeconds, closeTo(15, 1));
    });

    test('addTime(-15) при remaining < 15 → isActive == false, _finish', () {
      controller.start(90);
      // Сдвигаем now почти к концу
      nowValue = nowValue.add(const Duration(seconds: 80));
      controller.addTime(-15);
      expect(controller.isActive, isFalse);
      expect(controller.justFinished, isTrue);
      expect(playSoundCalls, 1);
      expect(vibrateCalls, 1);
    });

    test('истечение через now + onAppResumed → _finish вызван один раз', () {
      controller.start(90);
      nowValue = nowValue.add(const Duration(seconds: 91));
      controller.onAppResumed();
      expect(controller.isActive, isFalse);
      expect(controller.justFinished, isTrue);
      expect(playSoundCalls, 1);
      expect(vibrateCalls, 1);

      // Повторный onAppResumed не должен повторно вызывать finish
      controller.onAppResumed();
      expect(playSoundCalls, 1);
      expect(vibrateCalls, 1);
    });

    test('onAppResumed при now < endsAt → ничего не меняется', () {
      controller.start(90);
      nowValue = nowValue.add(const Duration(seconds: 30));
      controller.onAppResumed();
      expect(controller.isActive, isTrue);
      expect(controller.justFinished, isFalse);
      expect(playSoundCalls, 0);
      expect(vibrateCalls, 0);
    });

    test('acknowledgeFinish() сбрасывает justFinished, повторный вызов безопасен',
        () {
      controller.start(10);
      nowValue = nowValue.add(const Duration(seconds: 11));
      controller.onAppResumed();
      expect(controller.justFinished, isTrue);

      controller.acknowledgeFinish();
      expect(controller.justFinished, isFalse);

      controller.acknowledgeFinish(); // повторно
      expect(controller.justFinished, isFalse);
    });

    test('dispose() при активном таймере — не падает', () {
      final c = RestTimerController(
        now: () => nowValue,
        playSound: () => playSoundCalls++,
        vibrate: () => vibrateCalls++,
      );
      c.start(90);
      c.dispose();
      // После dispose состояние сброшено, onAppResumed — no-op.
      expect(() => c.onAppResumed(), returnsNormally);
      expect(playSoundCalls, 0);
      expect(vibrateCalls, 0);
    });
  });

  group('RestTimerController + notifications', () {
    late DateTime nowValue;
    late int playSoundCalls;
    late int vibrateCalls;
    late _FakeRestNotificationService fake;
    late RestTimerController c;

    setUp(() {
      nowValue = DateTime(2026, 1, 1, 12, 0, 0);
      playSoundCalls = 0;
      vibrateCalls = 0;
      fake = _FakeRestNotificationService();
      c = RestTimerController(
        now: () => nowValue,
        playSound: () => playSoundCalls++,
        vibrate: () => vibrateCalls++,
        notifications: fake,
      );
    });

    tearDown(() {
      c.dispose();
    });

    test('start → scheduleAt с endsAt', () {
      c.start(90);
      expect(fake.scheduleCalls, 1);
      expect(
        fake.lastScheduledAt,
        nowValue.add(const Duration(seconds: 90)),
      );
    });

    test('повторный start → scheduleAt дважды, id тот же', () {
      c.start(90);
      c.start(60);
      expect(fake.scheduleCalls, 2);
      expect(
        fake.lastScheduledAt,
        nowValue.add(const Duration(seconds: 60)),
      );
    });

    test('stop → cancel вызван', () {
      c.start(90);
      c.stop();
      expect(fake.cancelCalls, 1);
      expect(c.isActive, isFalse);
    });

    test('stop без notifications (null) — не падает', () {
      final c2 = RestTimerController(now: () => nowValue);
      c2.start(90);
      c2.stop();
      c2.dispose();
    });

    test('истечение через onAppResumed → cancel, звук/вибро один раз', () {
      c.start(10);
      nowValue = nowValue.add(const Duration(seconds: 11));
      c.onAppResumed();

      expect(c.isActive, isFalse);
      expect(c.justFinished, isTrue);
      expect(playSoundCalls, 1);
      expect(vibrateCalls, 1);
      // v4.4: _finish() НЕ отменяет scheduled-уведомление — оно должно
      // дожить до срабатывания само (на Android SystemSound/HapticFeedback
      // no-op, единственный источник сигнала в foreground — уведомление).
      expect(fake.cancelCalls, 0);

      // Отмена — только по «Ок» (acknowledgeFinish).
      c.acknowledgeFinish();
      expect(fake.cancelCalls, 1);
    });

    test('повторный onAppResumed после finish → no-op', () {
      c.start(10);
      nowValue = nowValue.add(const Duration(seconds: 11));
      c.onAppResumed();
      expect(playSoundCalls, 1);

      c.onAppResumed();
      expect(playSoundCalls, 1);
      expect(vibrateCalls, 1);
    });

    test('addTime(+15) → scheduleAt повторно с новым временем', () {
      c.start(90);
      c.addTime(15);
      expect(fake.scheduleCalls, 2);
      expect(
        fake.lastScheduledAt,
        nowValue.add(const Duration(seconds: 105)),
      );
    });

    test('addTime(−) до истечения → _finish без cancel; '
        'acknowledgeFinish → cancel', () {
      c.start(10);
      nowValue = nowValue.add(const Duration(seconds: 5));
      c.addTime(-15); // endsAt уходит в прошлое
      expect(c.justFinished, isTrue);
      // v4.4: _finish() не отменяет уведомление (см. тест выше).
      expect(fake.cancelCalls, 0);

      c.acknowledgeFinish();
      expect(fake.cancelCalls, 1);
    });

    test('acknowledgeFinish сбрасывает notificationDelivered', () {
      c.start(10);
      nowValue = nowValue.add(const Duration(seconds: 11));
      c.onAppResumed();
      expect(c.justFinished, isTrue);

      c.acknowledgeFinish();
      expect(c.justFinished, isFalse);

      // Повторный onAppResumed безопасен (isActive == false).
      c.onAppResumed();
      expect(playSoundCalls, 1);
    });

    test('dispose с активным таймером не падает', () {
      final c2 = RestTimerController(
        now: () => nowValue,
        notifications: _FakeRestNotificationService(),
      );
      c2.start(90);
      c2.dispose();
      expect(() => c2.onAppResumed(), returnsNormally);
    });
  });

  group('notificationsAllowed', () {
    test('ставится, уведомляет один раз и не уведомляет на повторе', () {
      final controller = RestTimerController(
        notifications: _FakeRestNotificationService(),
      );
      addTearDown(controller.dispose);

      var notified = 0;
      controller.addListener(() => notified++);

      expect(controller.notificationsAllowed, isNull,
          reason: 'по умолчанию статус неизвестен');

      controller.setNotificationsAllowed(false);
      expect(controller.notificationsAllowed, isFalse);
      expect(notified, 1);

      controller.setNotificationsAllowed(false);
      expect(notified, 1, reason: 'то же значение — без лишнего notify');

      controller.setNotificationsAllowed(true);
      expect(controller.notificationsAllowed, isTrue);
      expect(notified, 2);
    });

    test('история переходов: notify только на изменение', () {
      final controller = RestTimerController(
        notifications: _FakeRestNotificationService(),
      );
      addTearDown(controller.dispose);

      var notified = 0;
      controller.addListener(() => notified++);

      controller.setNotificationsAllowed(false);
      controller.setNotificationsAllowed(false);
      controller.setNotificationsAllowed(true);
      controller.setNotificationsAllowed(true);
      controller.setNotificationsAllowed(false);

      expect(controller.notificationsAllowed, isFalse);
      expect(notified, 3, reason: '5 вызовов → 3 изменения');
    });

    test('статус не запускает таймер и не трогает уведомление', () {
      final fake = _FakeRestNotificationService();
      final controller = RestTimerController(notifications: fake);
      addTearDown(controller.dispose);

      controller.setNotificationsAllowed(false);

      expect(controller.isActive, isFalse);
      expect(fake.scheduleCalls, 0);
      expect(fake.cancelCalls, 0);
    });
  });
}