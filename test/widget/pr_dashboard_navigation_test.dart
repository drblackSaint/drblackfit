import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/widgets/journal_screen.dart';
import 'package:drblackfit/widgets/pr_dashboard_screen.dart';

void main() {
  // Журнал форматирует даты через DateFormat(..., 'ru') — без этого
  // виджет-тест падает с LocaleDataException.
  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  late Directory tempDir;
  late AppDataStore store;
  late Future<Directory> Function() originalDirectoryProvider;

  setUp(() async {
    originalDirectoryProvider = DataManager.directoryProvider;
    tempDir = await Directory.systemTemp.createTemp('pr_nav_test_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    DataManager.saveDataCallCount = 0;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    DataManager.directoryProvider = originalDirectoryProvider;
    DataManager.saveDataCallCount = 0;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<void> seedRecord({String date = '2026-12-01'}) async {
    final categoryId = await store.addCategory(
      CategoryEntry(id: 0, name: 'Силовая', cardio: 0),
    );
    final exerciseId = await store.addExercise(
      ExerciseEntry(id: 0, name: 'Жим', categoryId: categoryId),
    );
    await store.addWorkout(
      WorkoutEntry(
        id: 0,
        date: date,
        exerciseId: exerciseId,
        sets: 3,
        reps: 10,
        weight: 100,
        isExec: true,
        order: 1,
      ),
    );
    // `reloadAll()` здесь НЕ вызывать: внутри `testWidgets` он делает
    // файловый ввод-вывод в fake-async и вешает тест до таймаута.
    // `addWorkout` сам обновляет данные (refreshWorkouts).
  }

  Widget wrap(Widget child, RestTimerController timer) => MultiProvider(
        providers: [
          ChangeNotifierProvider<AppDataStore>.value(value: store),
          ChangeNotifierProvider<RestTimerController>.value(value: timer),
        ],
        child: MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [
            Locale('en', 'US'),
            Locale('ru', 'RU'),
          ],
          home: child,
        ),
      );

  testWidgets('тап по плитке рекорда открывает журнал, назад возвращает',
      (tester) async {
    await seedRecord();
    final timer = RestTimerController();
    addTearDown(timer.dispose);

    await tester.pumpWidget(wrap(const PrDashboardScreen(), timer));
    await tester.pumpAndSettle();

    // Ключ, а не текст: «1ПМ» есть и на карточке, и на чипе динамики.
    final tile = find.byKey(const Key('prMetricCard_oneRm'));
    expect(tile, findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();

    // Открылся отдельный экран журнала с шапкой.
    expect(find.byType(JournalScreen), findsOneWidget);
    expect(find.text('Журнал тренировок'), findsOneWidget);

    // И открылась именно запись рекорда, а не журнал «вообще».
    expect(find.byKey(const Key('workoutTargetEntry')), findsOneWidget);

    // Кнопка «Назад» возвращает в «Рекорды».
    await tester.tap(find.byKey(const Key('glassAppBar_backButton')));
    await tester.pumpAndSettle();
    expect(find.byType(JournalScreen), findsNothing);
    expect(find.byType(PrDashboardScreen), findsOneWidget);
  });

  testWidgets('тап по плитке истории рекордов тоже открывает журнал',
      (tester) async {
    await seedRecord();
    final timer = RestTimerController();
    addTearDown(timer.dispose);

    await tester.pumpWidget(wrap(const PrDashboardScreen(), timer));
    await tester.pumpAndSettle();

    final grid = find.byKey(const Key('prHistoryList'));
    expect(grid, findsOneWidget);
    final historyTile = find.descendant(of: grid, matching: find.byType(Card));
    expect(historyTile, findsWidgets);

    // Секция «Динамика» сдвинула историю вниз — прокручиваем к плитке.
    await tester.scrollUntilVisible(
      historyTile.first,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    // `scrollUntilVisible` останавливается на построенном виджете, который
    // может быть чуть ниже кадра; доводим его в видимую область.
    await tester.ensureVisible(historyTile.first);
    await tester.pumpAndSettle();
    await tester.tap(historyTile.first);
    await tester.pumpAndSettle();

    expect(find.byType(JournalScreen), findsOneWidget);
    expect(find.text('Журнал тренировок'), findsOneWidget);

    // И попали именно на запись, к которой относится рекорд.
    expect(find.byKey(const Key('workoutTargetEntry')), findsOneWidget);
  });
}
