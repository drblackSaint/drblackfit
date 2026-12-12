import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/dialogs/exercise_dialog.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    tempDir =
        await Directory.systemTemp.createTemp('drblackfit_exercise_dialog_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<void> openDialog(
    WidgetTester tester, {
    ExerciseEntry? initial,
  }) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              ctx = context;
              return const Scaffold(body: SizedBox());
            },
          ),
        ),
      ),
    );

    // ignore: unawaited_futures
    showExerciseDialog(context: ctx, store: store, initial: initial);
    await tester.pumpAndSettle();
  }

  testWidgets('открытие диалога', (tester) async {
    await openDialog(tester);
    expect(find.text('Новое упражнение'), findsOneWidget);
    expect(find.text('Добавить'), findsOneWidget);
  });

  testWidgets('отмена: диалог закрывается без disposed-exception',
      (tester) async {
    final before = store.exercises.length;
    await openDialog(tester);

    await tester.enterText(find.byType(TextField).first, 'тест');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Отмена'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.exercises.length, before);
  });

  testWidgets('сохранение: диалог закрывается без disposed-exception',
      (tester) async {
    final before = store.exercises.length;
    await openDialog(tester);

    await tester.enterText(
        find.byType(TextField).first, 'Тестовое упражнение');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Добавить'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.exercises.length, before + 1);
    expect(
      store.exercises.any((e) => e.name == 'Тестовое упражнение'),
      isTrue,
    );
  });

  // T-1: UI-путь редактирования (ранее ни один кейс не передавал
  // `initial` — `updateExercise` не покрывался тестами).
  testWidgets('редактирование: initial → «Сохранить» обновляет запись',
      (tester) async {
    final exercise = store.exercises.first;
    final before = store.exercises.length;
    await openDialog(tester, initial: exercise);

    expect(find.text('Редактировать упражнение'), findsOneWidget);
    expect(find.text('Сохранить'), findsOneWidget);

    await tester.enterText(
      find.byType(TextField).first,
      'Изменённое упражнение',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Сохранить'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.exercises.length, before, reason: 'update, не add');
    final updated =
        store.exercises.firstWhere((e) => e.id == exercise.id);
    expect(updated.name, 'Изменённое упражнение');
  });
}