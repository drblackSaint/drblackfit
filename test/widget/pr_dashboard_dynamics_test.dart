import 'dart:io';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/pr_records.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/widgets/journal_screen.dart';
import 'package:drblackfit/widgets/pr_dashboard_screen.dart';
import 'package:drblackfit/widgets/record_dynamics_chart.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  late Directory tempDir;
  late AppDataStore store;
  late Future<Directory> Function() originalDirectoryProvider;

  setUp(() async {
    originalDirectoryProvider = DataManager.directoryProvider;
    tempDir = await Directory.systemTemp.createTemp('pr_dynamics_test_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    DataManager.directoryProvider = originalDirectoryProvider;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<int> seed() async {
    final categoryId = await store.addCategory(
      CategoryEntry(id: 0, name: 'Силовая', cardio: 0),
    );
    final exerciseId = await store.addExercise(
      ExerciseEntry(id: 0, name: 'Жим', categoryId: categoryId),
    );
    for (final (date, weight) in [
      ('2026-01-01', 100.0),
      ('2026-02-01', 110.0),
    ]) {
      await store.addWorkout(
        WorkoutEntry(
          id: 0,
          date: date,
          exerciseId: exerciseId,
          sets: 3,
          reps: 10,
          weight: weight,
          isExec: true,
          order: 1,
        ),
      );
    }
    return exerciseId;
  }

  Widget wrap(Widget child, RestTimerController timer) => MultiProvider(
    providers: [
      ChangeNotifierProvider<AppDataStore>.value(value: store),
      ChangeNotifierProvider<RestTimerController>.value(value: timer),
    ],
    child: MaterialApp(
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('en', 'US'), Locale('ru', 'RU')],
      home: child,
    ),
  );

  Future<void> pumpDashboard(
    WidgetTester tester,
    RestTimerController timer, {
    int? exerciseId,
  }) async {
    await tester.pumpWidget(
      wrap(PrDashboardScreen(initialExerciseId: exerciseId), timer),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('для выбранного упражнения график есть', (tester) async {
    final exerciseId = await seed();
    final timer = RestTimerController();
    addTearDown(timer.dispose);

    await pumpDashboard(tester, timer, exerciseId: exerciseId);

    expect(find.byType(RecordDynamicsChart), findsOneWidget);
  });

  testWidgets('для «Все упражнения» — подсказка и нет чипов', (tester) async {
    await seed();
    final timer = RestTimerController();
    addTearDown(timer.dispose);

    // Отдельный pumpWidget: `initialExerciseId` применяется только при
    // первом load, повторное использование State дало бы ложный результат.
    await pumpDashboard(tester, timer);

    expect(find.byType(RecordDynamicsChart), findsNothing);
    expect(find.textContaining('Выберите упражнение'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
  });

  testWidgets('переключение метрики меняет данные графика', (tester) async {
    final exerciseId = await seed();
    final timer = RestTimerController();
    addTearDown(timer.dispose);

    await pumpDashboard(tester, timer, exerciseId: exerciseId);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Тоннаж'));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<RecordDynamicsChart>(find.byType(RecordDynamicsChart))
          .metric,
      PrMetric.tonnage,
    );
    final spots = tester
        .widget<LineChart>(find.byType(LineChart))
        .data
        .lineBarsData
        .single
        .spots;
    expect(spots.last.y, 3300);
  });

  testWidgets('тап по точке открывает журнал на записи рекорда', (
    tester,
  ) async {
    final exerciseId = await seed();
    final timer = RestTimerController();
    addTearDown(timer.dispose);

    await pumpDashboard(tester, timer, exerciseId: exerciseId);

    // Эмулируем попадание в последнюю точку так, как это делает fl_chart:
    // событие tap-up + список найденных точек. Геометрия попадания
    // покрыта юнит-тестом `prChartDistance` и тестом «тап мимо».
    final lineChart = tester.widget<LineChart>(find.byType(LineChart));
    final bar = lineChart.data.lineBarsData.single;
    lineChart.data.lineTouchData.touchCallback!(
      FlTapUpEvent(
        TapUpDetails(
          kind: PointerDeviceKind.touch,
          globalPosition: Offset.zero,
        ),
      ),
      LineTouchResponse(
        touchLocation: Offset.zero,
        touchChartCoordinate: Offset.zero,
        lineBarSpots: [TouchLineBarSpot(bar, 0, bar.spots.last, 1)],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(JournalScreen), findsOneWidget);
    expect(find.byKey(const Key('workoutTargetEntry')), findsOneWidget);
  });

  testWidgets('360 dp и textScaler 2.0 с графиком без overflow', (
    tester,
  ) async {
    final exerciseId = await seed();
    final timer = RestTimerController();
    addTearDown(timer.dispose);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(
      wrap(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: PrDashboardScreen(initialExerciseId: exerciseId),
        ),
        timer,
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byType(RecordDynamicsChart),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
  });
}
