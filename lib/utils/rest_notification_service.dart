import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

class RestNotificationService {
  static const int _notificationId = 73001;
  static const String _channelId = 'rest_timer_channel2';
  static const String _channelName = 'Таймер отдыха';
  static const String _channelDescription =
      'Сигнал об окончании отдыха между подходами';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;
  bool _permissionGranted = false;

  bool get permissionGranted => _permissionGranted;

  Future<void> init() async {
    if (_initialized) return;

    tz.initializeTimeZones();
    final info = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(info.identifier));

    const android = AndroidInitializationSettings('ic_stat_rest');
    const ios = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const settings = InitializationSettings(android: android, iOS: ios);

    // v20+: settings — named-параметр
    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (response) {
        // Тап по уведомлению — приложение открывается;
        // состояние таймера синхронизируется через onAppResumed.
      },
    );

    await _ensureChannel();
    _initialized = true;
  }

  Future<void> _ensureChannel() async {
    const channel = AndroidNotificationChannel(
      _channelId,
      _channelName,
      description: _channelDescription,
      importance: Importance.high,
      playSound: true,
      enableVibration: true,
      enableLights: true,
    );
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(channel);
  }

  Future<bool> requestPermission() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();

    final androidOk = await android?.requestNotificationsPermission();
    // Android 14+: exact alarms по умолчанию запрещены.
    await android?.requestExactAlarmsPermission();

    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    final iosOk = await ios?.requestPermissions(
      alert: true,
      badge: true,
      sound: true,
    );

    _permissionGranted = (androidOk ?? false) || (iosOk ?? false);
    return _permissionGranted;
  }

  Future<void> scheduleAt(DateTime endsAt) async {
    if (kDebugMode) {
      debugPrint(
        '[RestNotification] scheduleAt: endsAt=$endsAt, '
        'permission=$_permissionGranted',
      );
    }
    
    if (!_initialized || !_permissionGranted) return;

    final when = tz.TZDateTime.from(endsAt, tz.local);
    if (when.isBefore(tz.TZDateTime.now(tz.local))) return;

    const android = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDescription,
      importance: Importance.high,
      priority: Priority.high,
      playSound: true,
      enableVibration: true,
      category: AndroidNotificationCategory.alarm,
    );
    const ios = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
      presentBadge: false,
      interruptionLevel: InterruptionLevel.timeSensitive,
    );
    const details = NotificationDetails(android: android, iOS: ios);

    try {
      // v22: все параметры named
      await _plugin.zonedSchedule(
        id: _notificationId,
        title: 'Отдых закончен',
        body: 'Можно начинать следующий подход',
        scheduledDate: when,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      );
    } on PlatformException catch (e) {
      debugPrint('[RestNotification] exact schedule failed: $e');
      // Fallback: inexact — сработает с задержкой, но не упадёт.
      await _plugin.zonedSchedule(
        id: _notificationId,
        title: 'Отдых закончен',
        body: 'Можно начинать следующий подход',
        scheduledDate: when,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }

  Future<void> cancel() async {
    // v22: id — named-параметр
    await _plugin.cancel(id: _notificationId);
  }

  Future<void> dispose() async {
    await cancel();
  }
}