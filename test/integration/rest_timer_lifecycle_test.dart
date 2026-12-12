import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/main.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/theme/app_themes.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;
  late RestTimerController controller;
  late DateTime nowValue;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    DataManager.persistChanges = false;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_rest_lifecycle_');
    DataManager.directoryProvider = () async => tempDir;
    store = await AppDataStore.createForTesting();

    nowValue = DateTime(2026, 1, 1, 12, 0, 0);
    controller = RestTimerController(
      now: () => nowValue,
      playSound: () {},
      vibrate: () {},
    );
  });

  tearDown(() async {
    if (controller.isActive) controller.stop();
    controller.dispose();
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget wrap() {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AppDataStore>.value(value: store),
        ChangeNotifierProvider<RestTimerController>.value(value: controller),
      ],
      child: MaterialApp(
        theme: buildLightTheme(),
        localizationsDelegates: const [
          // для локали ru — WorkoutTable дергает DateFormat(…, 'ru')
        ],
        home: const MainScreen(),
      ),
    );
  }

  /// Дать WorkoutTable._init (async) завершиться, не заходя в
  /// `pumpAndSettle` — периодический таймер контроллера живёт.
  Future<void> settleInitialLoad(WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  void simulateResume(WidgetTester tester) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }

  testWidgets(
      'resume при истёкшем времени → плашка «Отдых закончен», '
      'SnackBar не показывается', (tester) async {
    // Пользователь запустил таймер и свернул приложение.
    controller.start(10);
    nowValue = nowValue.add(const Duration(seconds: 11));

    await settleInitialLoad(tester);

    // Плашка в активном состоянии (ticker ещё не сработал на finished,
    // т.к. injected now сдвинут вперёд уже после старта тикера, но
    // onTick ещё не выполнился на новом nowValue).
    // Не важно, что конкретно на экране — важно, что после resume
    // сработал жизненный цикл.
    simulateResume(tester);
    await tester.pump();
    await tester.pump();

    // Плашка в состоянии «Отдых закончен».
    expect(find.text('Отдых закончен'), findsOneWidget);
    expect(find.text('Ок'), findsOneWidget);

    // SnackBar не показан — пользователь на MainScreen, плашка видна.
    expect(find.byType(SnackBar), findsNothing);
    expect(controller.justFinished, isTrue);

    // Ack — плашка исчезает.
    await tester.tap(find.text('Ок'));
    await tester.pump();
    expect(controller.justFinished, isFalse);
  });

  testWidgets(
      'resume при неистёкшем времени → актуальные цифры, '
      'SnackBar не показывается', (tester) async {
    controller.start(90);
    // Свернули на 30 секунд.
    nowValue = nowValue.add(const Duration(seconds: 30));

    await settleInitialLoad(tester);

    simulateResume(tester);
    await tester.pump();
    await tester.pump();

    // Таймер активен, remaining = 60 → MM:SS = 01:00.
    expect(controller.isActive, isTrue);
    expect(find.text('01:00'), findsOneWidget);
    expect(find.text('Отдых закончен'), findsNothing);

    // SnackBar не появился.
    expect(find.byType(SnackBar), findsNothing);
    expect(controller.justFinished, isFalse);

    // Чистим pending timer до выхода из теста.
    controller.stop();
    await tester.pump();
  });
}