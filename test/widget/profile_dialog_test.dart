import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/dialogs/profile_dialog.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_dialog_');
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

  /// Открывает диалог и возвращает Future с его результатом.
  /// `context` берём из пустого Scaffold внутри MaterialApp.
  Future<Future<bool>> openDialog(
    WidgetTester tester, {
    ProfileEntry? initial,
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

    final future = showProfileDialog(
      context: ctx,
      store: store,
      initial: initial,
    );
    await tester.pumpAndSettle();
    return future;
  }

  testWidgets('режим создания: пустое имя, кнопка «Добавить»',
      (tester) async {
    await openDialog(tester);

    expect(find.text('Новый профиль'), findsOneWidget);
    expect(find.text('Добавить'), findsOneWidget);
    expect(find.text('Отмена'), findsOneWidget);
  });

  testWidgets('валидация: пустое имя вызывает сообщение об ошибке',
      (tester) async {
    await openDialog(tester);

    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    // SnackBar с сообщением
    expect(find.text('Название не может быть пустым'), findsOneWidget);
    // Диалог всё ещё открыт
    expect(find.text('Новый профиль'), findsOneWidget);
  });

  testWidgets('валидация: дубликат имени отклоняется', (tester) async {
    await store.addProfile(ProfileEntry(id: 0, name: 'Дубликат'));

    await openDialog(tester);
    await tester.enterText(find.byType(TextField), 'Дубликат');
    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    expect(
      find.text('Профиль с таким названием уже существует'),
      findsOneWidget,
    );
    expect(find.text('Новый профиль'), findsOneWidget);
  });

  testWidgets('успешное создание профиля закрывает диалог и добавляет запись',
      (tester) async {
    final before = store.profiles.length;
    final future = await openDialog(tester);

    await tester.enterText(find.byType(TextField), 'Рабочий');
    await tester.tap(find.text('Добавить'));
    await tester.pumpAndSettle();

    expect(await future, isTrue);
    expect(store.profiles.length, before + 1);
    expect(store.profiles.any((p) => p.name == 'Рабочий'), isTrue);
  });

  testWidgets('режим редактирования: имя предзаполнено', (tester) async {
    final existing = store.profiles.first;
    await openDialog(tester, initial: existing);

    expect(find.text('Редактировать профиль'), findsOneWidget);
    expect(find.text('Сохранить'), findsOneWidget);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller?.text, existing.name);
  });

  testWidgets('редактирование сохраняет новое имя', (tester) async {
    final existing = store.profiles.first;
    final future = await openDialog(tester, initial: existing);

    await tester.enterText(find.byType(TextField), 'Новое имя');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(await future, isTrue);
    final updated = store.profiles.firstWhere((p) => p.id == existing.id);
    expect(updated.name, 'Новое имя');
  });

  // P3-3: удаление иконки идёт через copyWith(iconPath: null) (sentinel).
  //
  // Файл иконки здесь не проверяем: `initIconPicker()` в этом файле не
  // вызывается, поэтому `deleteIconFile` — быстрый no-op (каталог
  // иконок неизвестен, путь не собирается). Реальное удаление файла в
  // fake-async `testWidgets` не завершилось бы (плюс platform channel) —
  // это integration/ручная проверка.
  testWidgets('«Убрать» иконку → сохранить → iconPath == null',
      (tester) async {
    final profile = store.profiles.first;
    await store.updateProfile(
      profile.id,
      profile.copyWith(iconPath: 'icon_test.png'),
    );
    final withIcon = store.profiles.firstWhere((p) => p.id == profile.id);
    expect(withIcon.iconPath, 'icon_test.png');

    final future = await openDialog(tester, initial: withIcon);
    expect(find.text('Убрать'), findsOneWidget);

    await tester.tap(find.text('Убрать'));
    await tester.pumpAndSettle();
    expect(find.text('Убрать'), findsNothing, reason: 'кнопка исчезла');

    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(await future, isTrue);
    expect(
      store.profiles.firstWhere((p) => p.id == profile.id).iconPath,
      isNull,
    );
  });

  testWidgets('редактирование имени без смены иконки → иконка сохраняется',
      (tester) async {
    final profile = store.profiles.first;
    await store.updateProfile(
      profile.id,
      profile.copyWith(iconPath: 'icon_keep.png'),
    );

    final future = await openDialog(
      tester,
      initial: store.profiles.firstWhere((p) => p.id == profile.id),
    );
    // Иконку не трогаем — только имя.
    await tester.enterText(find.byType(TextField), 'Имя с иконкой');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(await future, isTrue);
    final updated = store.profiles.firstWhere((p) => p.id == profile.id);
    expect(updated.name, 'Имя с иконкой');
    expect(updated.iconPath, 'icon_keep.png');
  });
}