import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/dialogs/category_dialog.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    tempDir =
        await Directory.systemTemp.createTemp('drblackfit_category_dialog_');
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
    CategoryEntry? initial,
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
    showCategoryDialog(context: ctx, store: store, initial: initial);
    await tester.pumpAndSettle();
  }

  testWidgets('открытие диалога', (tester) async {
    await openDialog(tester);
    expect(find.text('Новая категория'), findsOneWidget);
    expect(find.text('Добавить'), findsOneWidget);
    expect(find.text('Отмена'), findsOneWidget);
  });

  testWidgets('отмена: диалог закрывается без disposed-exception',
      (tester) async {
    final before = store.categories.length;
    await openDialog(tester);

    await tester.enterText(find.byType(TextField).first, 'тест');
    await tester.pump();

    await tester.tap(find.widgetWithText(TextButton, 'Отмена'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.categories.length, before);
  });

  testWidgets('сохранение: диалог закрывается без disposed-exception',
      (tester) async {
    final before = store.categories.length;
    await openDialog(tester);

    await tester.enterText(
        find.byType(TextField).first, 'Тестовая категория');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Добавить'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.categories.length, before + 1);
    expect(
      store.categories.any((c) => c.name == 'Тестовая категория'),
      isTrue,
    );
  });

  // T-1: UI-путь редактирования (ранее ни один кейс не передавал
  // `initial` — `updateCategory` не покрывался тестами).
  testWidgets('редактирование: initial → «Сохранить» обновляет запись',
      (tester) async {
    final category = store.categories.first;
    await openDialog(tester, initial: category);

    expect(find.text('Редактировать категорию'), findsOneWidget);
    expect(find.text('Сохранить'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'Изменённая');
    await tester.tap(find.byType(Checkbox)); // cardio → 1
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Сохранить'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final updated =
        store.categories.firstWhere((c) => c.id == category.id);
    expect(updated.name, 'Изменённая');
    expect(updated.cardio, 1);
    expect(store.categories.length, 5, reason: 'update, не add');
  });
}