import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/measurement_category_entry.dart';
import 'package:drblackfit/dialogs/measurement_category_dialog.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp
        .createTemp('drblackfit_measurement_category_dialog_');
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
    MeasurementCategoryEntry? initial,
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
    showMeasurementCategoryDialog(
        context: ctx, store: store, initial: initial);
    await tester.pumpAndSettle();
  }

  testWidgets('открытие диалога', (tester) async {
    await openDialog(tester);
    expect(find.text('Новая категория'), findsOneWidget);
    expect(find.text('Добавить'), findsOneWidget);
  });

  testWidgets('отмена: диалог закрывается без disposed-exception',
      (tester) async {
    final before = store.measurementCategories.length;
    await openDialog(tester);

    await tester.enterText(find.byType(TextField).first, 'тест');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Отмена'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.measurementCategories.length, before);
  });

  testWidgets('сохранение: диалог закрывается без disposed-exception',
      (tester) async {
    final before = store.measurementCategories.length;
    await openDialog(tester);

    await tester.enterText(find.byType(TextField).first, 'Обхват');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Добавить'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.measurementCategories.length, before + 1);
    expect(
      store.measurementCategories.any((c) => c.name == 'Обхват'),
      isTrue,
    );
  });

  // T-1: UI-путь редактирования (ранее ни один кейс не передавал
  // `initial` — `updateMeasurementCategory` не покрывался тестами).
  testWidgets('редактирование: initial → «Сохранить» обновляет запись',
      (tester) async {
    final category = store.measurementCategories.first;
    final before = store.measurementCategories.length;
    await openDialog(tester, initial: category);

    expect(find.text('Редактировать категорию'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'Изменённая');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Сохранить'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.measurementCategories.length, before, reason: 'update');
    final updated = store.measurementCategories
        .firstWhere((c) => c.id == category.id);
    expect(updated.name, 'Изменённая');
  });
}