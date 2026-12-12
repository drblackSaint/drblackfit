import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/day_category_entry.dart';
import 'package:drblackfit/dialogs/day_category_dialog.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp
        .createTemp('drblackfit_day_category_dialog_');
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
    DayCategoryEntry? initial,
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
    showDayCategoryDialog(context: ctx, store: store, initial: initial);
    await tester.pumpAndSettle();
  }

  testWidgets('открытие диалога', (tester) async {
    await openDialog(tester);
    expect(find.text('Новая категория дня'), findsOneWidget);
    expect(find.text('Добавить'), findsOneWidget);
  });

  testWidgets('отмена: диалог закрывается без disposed-exception',
      (tester) async {
    final before = store.dayCategories.length;
    await openDialog(tester);

    await tester.enterText(find.byType(TextField).first, 'тест');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Отмена'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.dayCategories.length, before);
  });

  testWidgets('сохранение: диалог закрывается без disposed-exception',
      (tester) async {
    final before = store.dayCategories.length;
    await openDialog(tester);

    await tester.enterText(find.byType(TextField).first, 'Пуш');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Добавить'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.dayCategories.length, before + 1);
    expect(store.dayCategories.any((c) => c.name == 'Пуш'), isTrue);
  });

  // T-1: UI-путь редактирования (ранее ни один кейс не передавал
  // `initial` — `updateDayCategory` не покрывался тестами).
  testWidgets('редактирование: initial → «Сохранить» обновляет запись',
      (tester) async {
    final id = await store.addDayCategory(
      DayCategoryEntry(id: 0, name: 'Копия'),
    );
    final dayCategory =
        store.dayCategories.firstWhere((c) => c.id == id);
    await openDialog(tester, initial: dayCategory);

    expect(find.text('Редактировать категорию дня'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'Изменённая');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Сохранить'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      store.dayCategories.firstWhere((c) => c.id == id).name,
      'Изменённая',
    );
  });
}