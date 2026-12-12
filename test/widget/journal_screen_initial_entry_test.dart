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

void main() {
  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  late Directory tempDir;
  late AppDataStore store;
  late Future<Directory> Function() originalDirectoryProvider;

  setUp(() async {
    originalDirectoryProvider = DataManager.directoryProvider;
    tempDir = await Directory.systemTemp.createTemp('journal_target_test_');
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

  testWidgets('журнал открывается на целевой записи', (tester) async {
    final categoryId = await store.addCategory(
      CategoryEntry(id: 0, name: 'Силовая', cardio: 0),
    );
    final exerciseId = await store.addExercise(
      ExerciseEntry(id: 0, name: 'Жим', categoryId: categoryId),
    );
    // Январь — месяц, который раньше не раскрывался из-за ключа с ведущим
    // нулём в `_expandToDate`.
    final targetId = await store.addWorkout(
      WorkoutEntry(
        id: 0,
        date: '2026-01-15',
        exerciseId: exerciseId,
        sets: 3,
        reps: 10,
        weight: 100,
        isExec: true,
        order: 1,
      ),
    );

    final timer = RestTimerController();
    addTearDown(timer.dispose);

    await tester.pumpWidget(
      MultiProvider(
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
          home: JournalScreen(initialWorkoutEntryId: targetId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // День раскрыт: строка дня присутствует.
    expect(find.textContaining('15 января 2026'), findsOneWidget);

    // Целевая запись подсвечена и находится в видимой области.
    final target = find.byKey(const Key('workoutTargetEntry'));
    expect(target, findsOneWidget);
    final rect = tester.getRect(target);
    // getRect возвращает логические пиксели — сравниваем с логической высотой.
    final screenHeight =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(rect.top, lessThan(screenHeight));
    expect(rect.bottom, greaterThan(0.0));
  });
}
