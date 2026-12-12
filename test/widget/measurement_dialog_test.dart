import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/dialogs/measurement_dialog.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    tempDir =
        await Directory.systemTemp.createTemp('drblackfit_measurement_dialog_');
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
    MeasurementEntry? initial,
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
    showMeasurementDialog(context: ctx, store: store, initial: initial);
    await tester.pumpAndSettle();
  }

  testWidgets('открытие диалога', (tester) async {
    await openDialog(tester);
    expect(find.text('Новое измерение'), findsOneWidget);
    expect(find.text('Добавить'), findsOneWidget);
  });

  testWidgets('отмена: диалог закрывается без disposed-exception',
      (tester) async {
    final before = store.measurements.length;
    await openDialog(tester);

    // Фокусируем поле «Значение» — именно фокус + dispose в buggy
    // версии триггерил `TextEditingController used after disposed`.
    await tester.enterText(find.byType(TextField).first, '80');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Отмена'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.measurements.length, before);
  });

  testWidgets('сохранение: диалог закрывается без disposed-exception',
      (tester) async {
    // Edit-режим: категория уже выбрана, значение предзаполнено.
    final category = store.measurementCategories.first;
    await store.addMeasurement(MeasurementEntry(
      id: 0,
      categoryId: category.id,
      value: 80.0,
      date: '2026-10-21',
    ));
    final initial = store.measurements.first;

    await openDialog(tester, initial: initial);
    await tester.enterText(find.byType(TextField).first, '85');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Сохранить'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.measurements.first.value, 85.0);
  });

    testWidgets('значение с запятой сохраняется', (tester) async {
    final category = store.measurementCategories.first;
    await store.addMeasurement(MeasurementEntry(
      id: 0,
      categoryId: category.id,
      value: 80.0,
      date: '2026-10-21',
    ));
    final initial = store.measurements.first;

    await openDialog(tester, initial: initial);
    await tester.enterText(find.byType(TextField).first, '85,5');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Сохранить'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(store.measurements.first.value, 85.5);
  });

  testWidgets('невалидное значение (двойная запятая) → ошибка, '
      'диалог не закрывается', (tester) async {
    final category = store.measurementCategories.first;
    await store.addMeasurement(MeasurementEntry(
      id: 0,
      categoryId: category.id,
      value: 80.0,
      date: '2026-10-21',
    ));
    final initial = store.measurements.first;

    await openDialog(tester, initial: initial);
    await tester.enterText(find.byType(TextField).first, '85,,5');
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Сохранить'));
    await tester.pumpAndSettle();

    // Диалог не закрылся, значение не изменилось.
    expect(find.text('Редактировать измерение'), findsOneWidget);
    expect(find.text('Значение должно быть числом > 0'), findsOneWidget);
    expect(store.measurements.first.value, 80.0);

    await tester.tap(find.widgetWithText(TextButton, 'Отмена'));
    await tester.pumpAndSettle();
  });
}