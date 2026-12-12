import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/widgets/glass_button.dart';
import 'package:drblackfit/widgets/profile_table.dart';

import '../support/store_fakes.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_widget_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;      // ← важно: до createForTesting
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;       // ← вернуть дефолт
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget wrap() => ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: const MaterialApp(home: ProfileTable()),
      );

  testWidgets('показывает дефолтный профиль как активный', (tester) async {
    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    expect(find.text('Основной'), findsOneWidget);
    expect(find.text('Активный'), findsOneWidget);
  });

  testWidgets('тап по другому профилю переключает активный', (tester) async {
    await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    expect(find.text('Основной'), findsOneWidget);
    expect(find.text('Второй'), findsOneWidget);

    final idBefore = store.currentProfileId;
    await tester.tap(find.text('Второй'));
    await tester.pumpAndSettle();

    expect(store.currentProfileId, isNot(idBefore));
    expect(find.text('Активный'), findsOneWidget);
  });

  testWidgets('выбор активного профиля показывает кнопки Изменить/Удалить',
      (tester) async {
    await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    expect(find.text('Изменить'), findsNothing);
    expect(find.text('Удалить'), findsNothing);

    // Тап по активному профилю (Основной) — выделяем
    await tester.tap(find.text('Основной'));
    await tester.pumpAndSettle();

    expect(find.text('Изменить'), findsOneWidget);
    expect(find.text('Удалить'), findsOneWidget);
  });

  testWidgets('при единственном профиле кнопка Удалить скрыта',
      (tester) async {
    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Основной'));
    await tester.pumpAndSettle();

    expect(find.text('Изменить'), findsOneWidget);
    expect(find.text('Удалить'), findsNothing);
  });

  testWidgets('иконка профиля видна, но не открывает второй ProfileTable',
      (tester) async {
    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    // Иконка есть (в отличие от гипотезы «скрыть»).
    expect(find.byKey(const Key('glassAppBar_profileButton')),
        findsOneWidget);

    // Тап по ней не пушит второй ProfileTable.
    await tester.tap(find.byKey(const Key('glassAppBar_profileButton')));
    await tester.pumpAndSettle();

    expect(find.byType(ProfileTable), findsOneWidget); // не 2
  });

  testWidgets('ошибка switchProfile → SnackBar, currentProfileId не меняется',
      (tester) async {
    // Детерминированный сбой записи `app_state.json` без реального I/O:
    // в fake-async реальная запись файла не завершается без
    // `tester.runAsync`, а управляемый репозиторий бросает
    // RepositoryIoException синхронно → `switchProfile` откатывает
    // `_currentProfileId`.
    final appState = FailingRepository<AppState>(fileName: 'app_state.json');
    store = buildStoreWithFakes(
      profiles: [
        ProfileEntry(id: 1, name: 'Основной'),
        ProfileEntry(id: 2, name: 'Второй'),
      ],
      initialProfileId: 1,
      appStateManager: appState,
    );
    await store.refreshProfiles();
    appState.failWrites = true;

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    final idBefore = store.currentProfileId;

    await tester.tap(find.text('Второй'));
    await tester.pumpAndSettle();

    expect(store.currentProfileId, idBefore,
        reason: 'при ошибке сохранения выбор профиля откатывается');
    expect(
      find.textContaining('Не удалось переключить профиль'),
      findsOneWidget,
    );
  });

  testWidgets('!canMutate → Изменить/Удалить disabled, Добавить доступно',
      (tester) async {
    // Профиля с id 0 нет в app_state → currentProfileId == 0,
    // canMutate == false, canMutateReference == true.
    await tester.runAsync(() async {
      await File('${tempDir.path}/profiles.json').writeAsString(
        '[{"id":0,"name":"Zero"},{"id":2,"name":"Second"}]',
      );
      store = await AppDataStore.createForTesting();
    });

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    expect(store.canMutate, isFalse);
    expect(store.canMutateReference, isTrue);

    // «Zero» — активный (id 0): тап выделяет его и открывает действия.
    await tester.tap(find.text('Zero'));
    await tester.pumpAndSettle();

    final edit = tester.widget<GlassButton>(
      find.widgetWithText(GlassButton, 'Изменить'),
    );
    final delete = tester.widget<GlassButton>(
      find.widgetWithText(GlassButton, 'Удалить'),
    );
    final add = tester.widget<GlassButton>(
      find.widgetWithText(GlassButton, 'Добавить'),
    );

    expect(edit.onPressed, isNull);
    expect(delete.onPressed, isNull);
    expect(add.onPressed, isNotNull,
        reason: 'профили — reference-таблица, добавление доступно');
  });
}