import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/widgets/glass_button.dart';
import 'package:drblackfit/widgets/measurement_table.dart';

/// Phase 5 (M6): кнопки `MeasurementTable` обязаны уважать
/// `AppDataStore.canMutate` и иметь стабильные `Key`-селекторы.
///
/// Карантин `profiles.json` — самый простой способ получить
/// `canMutate == false`: профили не загружены, активный профиль не
/// выбран, запись в profile-scoped таблицы запрещена.
void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_measurement_');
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

  Widget wrap() => ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: const MaterialApp(
          home: Scaffold(body: MeasurementTable()),
        ),
      );

  String todayIso() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  /// Повреждённый `profiles.json` → `canMutate == false`.
  ///
  /// `app_state.json` фиксирует `currentProfileId: 1`: при карантине
  /// profiles профиль не создаётся, и без явного id `measurements`
  /// отфильтровались бы как чужие (`profileId != 0`).
  ///
  /// Внутри `testWidgets` реальный файловый I/O выполняется только через
  /// `tester.runAsync`: в fake-async `createForTesting()` не завершится
  /// никогда (тест зависнет до таймаута).
  Future<void> useQuarantinedProfilesStore(
    WidgetTester tester, {
    String? measurementsJson,
  }) async {
    await tester.runAsync(() async {
      await File('${tempDir.path}/app_state.json').writeAsString(
        '[{"id":0,"currentProfileId":1,"schemaVersion":1}]',
      );
      if (measurementsJson != null) {
        await File('${tempDir.path}/measurements.json')
            .writeAsString(measurementsJson);
      }
      await File('${tempDir.path}/profiles.json').writeAsString('not json');
      store = await AppDataStore.createForTesting();
    });
  }

  String measurementJson({int id = 1}) =>
      '[{"id":$id,"profileId":1,"categoryId":1,"value":80.0,'
      '"date":"${todayIso()}","comment":null}]';

  // ==================== canMutate: кнопка добавления ====================

  testWidgets(
      'при карантине profiles кнопка добавления измерения disabled',
      (tester) async {
    await useQuarantinedProfilesStore(tester);
    expect(store.canMutate, isFalse, reason: 'sanity: карантин profiles');

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    final button = tester.widget<GlassButton>(
      find.byKey(const Key('measurement_add_button')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('при нормальном store кнопка добавления измерения активна',
      (tester) async {
    expect(store.canMutate, isTrue, reason: 'sanity: здоровый store');

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    final button = tester.widget<GlassButton>(
      find.byKey(const Key('measurement_add_button')),
    );
    expect(button.onPressed, isNotNull);
  });

  // ==================== canMutate: кнопка удаления ====================

  testWidgets(
      'при карантине profiles кнопка удаления измерения disabled',
      (tester) async {
    await useQuarantinedProfilesStore(
      tester,
      measurementsJson: measurementJson(),
    );
    expect(store.canMutate, isFalse, reason: 'sanity: карантин profiles');
    expect(store.measurements.length, 1,
        reason: 'sanity: seed-измерение видно активному профилю');

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    final deleteButton = tester.widget<IconButton>(
      find.byKey(const Key('measurement_delete_1')),
    );
    expect(deleteButton.onPressed, isNull);
  });
}
