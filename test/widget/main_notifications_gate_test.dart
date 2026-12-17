import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/main.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/rest_notification_service.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';

/// Fake без плагина: переопределяет все публичные члены
/// [RestNotificationService] и считает вызовы.
class _FakeNotifications implements RestNotificationService {
  _FakeNotifications({required this.granted});

  final bool granted;
  int initCalls = 0;
  int permissionCalls = 0;

  @override
  bool get permissionGranted => granted;

  @override
  Future<void> init() async {
    initCalls++;
  }

  @override
  Future<bool> requestPermission() async {
    permissionCalls++;
    return granted;
  }

  @override
  Future<void> scheduleAt(DateTime endsAt) async {}

  @override
  Future<void> cancel() async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  late Directory tempDir;
  late Future<Directory> Function() originalDirectoryProvider;
  late AppDataStore store;
  late RestTimerController timer;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    originalDirectoryProvider = DataManager.directoryProvider;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_myapp_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
    timer = RestTimerController();
  });

  tearDown(() async {
    timer.dispose();
    DataManager.persistChanges = true;
    DataManager.directoryProvider = originalDirectoryProvider;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// `MyApp` пишет статус из `addPostFrameCallback` — нужны два `pump()`
  /// после `pumpWidget`. Возвращает fake, чтобы проверить, что сервис
  /// действительно спросили.
  Future<_FakeNotifications> pumpApp(WidgetTester tester, bool granted) async {
    final fake = _FakeNotifications(granted: granted);
    await tester.pumpWidget(MyApp(
      store: store,
      restTimer: timer,
      notifications: fake,
    ));
    await tester.pump();
    await tester.pump();
    return fake;
  }

  testWidgets('Android: разрешение выдано → notificationsAllowed == true',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final fake = await pumpApp(tester, true);
      expect(fake.initCalls, 1);
      expect(fake.permissionCalls, 1);
      expect(timer.notificationsAllowed, isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Android: отказ → notificationsAllowed == false', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final fake = await pumpApp(tester, false);
      expect(fake.permissionCalls, 1);
      expect(timer.notificationsAllowed, isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('iOS: отказ → notificationsAllowed == false', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final fake = await pumpApp(tester, false);
      expect(fake.permissionCalls, 1);
      expect(timer.notificationsAllowed, isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Windows: сервис спросили, но статус не выставляется',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final fake = await pumpApp(tester, false);
      expect(fake.permissionCalls, 1,
          reason: 'requestPermission вызывается на всех платформах');
      expect(timer.notificationsAllowed, isNull,
          reason: 'баннер на Windows не показывается — статус не пишется');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('меню «О программе» показывает версию из kAppVersion',
      (tester) async {
    await pumpApp(tester, true);
    await tester.pumpAndSettle();

    // Сам пункт меню уже покрыт UI; здесь проверяем содержимое диалога.
    final menu = tester.widget<PopupMenuButton<String>>(
      find.byType(PopupMenuButton<String>),
    );
    menu.onSelected!('about');
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('О программе'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('Версия $kAppVersion'),
      ),
      findsOneWidget,
    );
  });
}
