import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/widgets/settings_screen.dart';
import 'package:drblackfit/widgets/profile_table.dart';
import 'package:drblackfit/widgets/glass_button.dart';

import '../support/store_fakes.dart';

/// Тесты для `SettingsScreen` — поля «Возраст», «Рост», «Вес».
///
/// До этого файла у экрана был только mounted-регресс. Фокус:
/// `double.tryParse` без `tryParseDecimal` тихо затирал `weight` /
/// `height` в `null` при вводе с запятой (русская локаль) — и
/// пользователь видел «Настройки сохранены» без данных.
void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    DataManager.persistChanges = false;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_settings_');
    DataManager.directoryProvider = () async => tempDir;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  // ============ Хелперы ============

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder fieldByLabel(String label) =>
      find.ancestor(of: find.text(label), matching: find.byType(TextFormField));

  /// Текст в поле по стабильному `Key` (см. шаг 2.6 плана).
  String fieldText(WidgetTester tester, Key key) {
    final editable = tester.widget<EditableText>(
      find.descendant(of: find.byKey(key), matching: find.byType(EditableText)),
    );
    return editable.controller.text;
  }

  Future<void> enterAndSave(
    WidgetTester tester,
    String label,
    String value,
  ) async {
    await tester.enterText(fieldByLabel(label), value);
    await tester.pump();
    // Текстовые поля пишутся через debounce; даём таймеру сработать.
    await tester.pump(
      const Duration(milliseconds: kSettingsSaveDebounceMs + 50),
    );
    await tester.pumpAndSettle();
  }

  Future<void> flushDebounce(WidgetTester tester) async {
    await tester.pump(
      const Duration(milliseconds: kSettingsSaveDebounceMs + 50),
    );
    await tester.pumpAndSettle();
  }

  Future<void> drainSnackBar(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }

  // ============ Тесты ============

  testWidgets('нет кнопки «Сохранить» и карточки «Профиль»', (tester) async {
    await pumpScreen(tester);

    expect(find.text('Сохранить'), findsNothing);
    expect(find.byKey(const Key('settingsClearButton')), findsOneWidget);
    expect(
      find.text('Профиль'),
      findsNothing,
      reason: 'профиль переключается только в шапке',
    );
    expect(find.text('Изменения сохраняются автоматически'), findsOneWidget);
  });

  testWidgets('иконка профиля в AppBar открывает ProfileTable', (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byKey(const Key('glassAppBar_profileButton')));
    await tester.pumpAndSettle();

    expect(find.byType(ProfileTable), findsOneWidget);
  });

  testWidgets('!canMutate: все поля и кнопки disabled', (tester) async {
    store = buildStoreWithFakes(initialProfileId: 0);
    await pumpScreen(tester);

    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const Key('themeSelector')),
          )
          .onChanged,
      isNull,
    );
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const Key('genderSelector')),
          )
          .onChanged,
      isNull,
    );
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('weightField')))
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const Key('setsProgressSwitch')))
          .onChanged,
      isNull,
    );
    expect(
      tester
          .widget<Slider>(find.byKey(const Key('fontSizeDaySlider')))
          .onChanged,
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key('fontSizeResetButton')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<GlassButton>(find.byKey(const Key('settingsClearButton')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('submit текстового поля пишет сразу', (tester) async {
    await pumpScreen(tester);

    await tester.enterText(find.byKey(const Key('weightField')), '70');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(store.settings!.weight, 70.0);
  });

  testWidgets('вес с запятой сохраняется (P0: тихая потеря)', (tester) async {
    await pumpScreen(tester);

    await enterAndSave(tester, 'Вес (кг)', '70,5');

    expect(store.settings, isNotNull);
    expect(store.settings!.weight, 70.5);
  });

  testWidgets('вес с точкой тоже работает (совместимость)', (tester) async {
    await pumpScreen(tester);

    await enterAndSave(tester, 'Вес (кг)', '70.5');

    expect(store.settings!.weight, 70.5);
  });

  testWidgets('рост с запятой сохраняется', (tester) async {
    await pumpScreen(tester);

    await enterAndSave(tester, 'Рост (см)', '180,5');

    expect(store.settings!.height, 180.5);
  });

  testWidgets('очистка поля веса сбрасывает weight в null', (tester) async {
    await pumpScreen(tester);

    // Сначала задаём вес.
    await enterAndSave(tester, 'Вес (кг)', '70');
    expect(store.settings!.weight, 70.0);

    // Очищаем поле и снова сохраняем.
    await enterAndSave(tester, 'Вес (кг)', '');
    expect(store.settings!.weight, isNull);
  });

  testWidgets('явный выбор «Системная» сохраняется', (tester) async {
    await store.patchSettings(
      const SettingsPatch(themeMode: 'dark', defaultSets: 3, defaultReps: 12),
    );
    expect(store.settings!.themeMode, 'dark');

    await pumpScreen(tester);

    // Тема — первый DropdownButtonFormField на экране.
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Системная').last);
    await tester.pumpAndSettle();

    // Пользователь явно выбрал «Системную» — она должна сохраниться сразу.
    expect(store.settings!.themeMode, 'system');
  });

  testWidgets('изменение применяется после debounce', (tester) async {
    await store.patchSettings(
      const SettingsPatch(weight: 80, defaultSets: 3, defaultReps: 12),
    );

    await pumpScreen(tester);

    await tester.enterText(fieldByLabel('Вес (кг)'), '65');
    await tester.pump();

    // До истечения debounce запись ещё не ушла.
    expect(store.settings!.weight, 80.0);

    await flushDebounce(tester);
    expect(store.settings!.weight, 65.0);
  });

  testWidgets('ошибка patchSettings → store.settings не изменён', (
    tester,
  ) async {
    // Детерминированный сбой записи без реального I/O: в fake-async
    // реальная запись файла не завершается без `tester.runAsync`, а
    // управляемый репозиторий бросает RepositoryIoException синхронно.
    final settingsRepo = FailingRepository<SettingsEntry>(
      fileName: 'settings.json',
    );
    store = buildStoreWithFakes(
      settingsManager: settingsRepo,
      initialProfileId: 1,
    );
    await store.refreshSettings();
    await store.patchSettings(
      const SettingsPatch(weight: 80, defaultSets: 3, defaultReps: 12),
    );
    expect(store.settings!.weight, 80.0);

    settingsRepo.failWrites = true;

    await pumpScreen(tester);

    await tester.enterText(fieldByLabel('Вес (кг)'), '65');
    await tester.pump();
    await flushDebounce(tester);

    expect(
      store.settings!.weight,
      80.0,
      reason: 'при ошибке записи кэш store не должен обновляться',
    );
    expect(
      find.textContaining('Не удалось сохранить настройки'),
      findsOneWidget,
    );
  });

  testWidgets('ошибка темы: dropdown откатывается, store не изменён', (
    tester,
  ) async {
    final settingsRepo = FailingRepository<SettingsEntry>(
      fileName: 'settings.json',
    );
    store = buildStoreWithFakes(
      settingsManager: settingsRepo,
      initialProfileId: 1,
    );
    await store.refreshSettings();
    await store.patchSettings(const SettingsPatch(themeMode: 'light'));
    settingsRepo.failWrites = true;

    await pumpScreen(tester);

    await tester.tap(find.byKey(const Key('themeSelector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Тёмная').last);
    await tester.pumpAndSettle();

    expect(store.settings!.themeMode, 'light');
    expect(
      find.textContaining('Не удалось сохранить настройки'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const Key('themeSelector')),
          )
          .initialValue,
      'light',
      reason: 'после ошибки dropdown снова показывает store-тему',
    );
    await drainSnackBar(tester);
  });

  testWidgets('смена веса не сбрасывает тему', (tester) async {
    await store.patchSettings(
      const SettingsPatch(themeMode: 'dark', defaultSets: 3, defaultReps: 12),
    );
    await pumpScreen(tester);

    await enterAndSave(tester, 'Вес (кг)', '85');

    // Правка одного поля идёт через `copyWith` полной копии — остальные
    // поля не должны откатиться к дефолтам.
    expect(store.settings!.themeMode, 'dark');
    expect(store.settings!.weight, 85.0);
  });

  testWidgets('switchProfile перезагружает форму', (tester) async {
    final firstId = store.currentProfileId;
    await store.patchSettings(
      const SettingsPatch(weight: 80, defaultSets: 3, defaultReps: 12),
    );

    final secondId = await store.addProfile(
      ProfileEntry(id: 0, name: 'Второй'),
    );
    await store.switchProfile(secondId);
    await store.patchSettings(
      const SettingsPatch(weight: 60, defaultSets: 4, defaultReps: 8),
    );
    await store.switchProfile(firstId);

    await pumpScreen(tester);
    expect(fieldText(tester, const Key('weightField')), '80.0');

    // Смена профиля — единственный notify store, который обязан
    // перезагрузить форму (`_onStoreChanged`).
    await store.switchProfile(secondId);
    await tester.pumpAndSettle();

    expect(fieldText(tester, const Key('weightField')), '60.0');
    expect(fieldText(tester, const Key('defaultSetsField')), '4');
  });

  testWidgets('внешняя смена профиля отбрасывает pending', (tester) async {
    await pumpScreen(tester);

    await tester.enterText(fieldByLabel('Вес (кг)'), '70');
    await tester.pump();

    final secondId = await store.addProfile(
      ProfileEntry(id: 0, name: 'Второй'),
    );
    await store.switchProfile(secondId);
    await tester.pumpAndSettle();

    expect(
      store.settings,
      isNull,
      reason: 'pending старого профиля не должен записаться в новый',
    );
    expect(fieldText(tester, const Key('weightField')), isEmpty);
    expect(
      find.textContaining('Несохранённые изменения предыдущего профиля'),
      findsOneWidget,
    );
    await drainSnackBar(tester);
  });

  testWidgets('clearSettings сбрасывает форму', (tester) async {
    await store.patchSettings(
      const SettingsPatch(weight: 80, defaultSets: 3, defaultReps: 12),
    );
    await pumpScreen(tester);
    expect(fieldText(tester, const Key('weightField')), '80.0');

    await tester.ensureVisible(find.text('Очистить'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Очистить'));
    await tester.pumpAndSettle();

    expect(store.settings, isNull);
    expect(fieldText(tester, const Key('weightField')), isEmpty);
  });

  // ============ Выполнение упражнений: два switch ============

  final setsSwitch = find.byKey(const Key('setsProgressSwitch'));
  final autoSwitch = find.byKey(const Key('autoRestTimerSwitch'));

  Future<void> revealSwitches(WidgetTester tester) async {
    await tester.ensureVisible(setsSwitch);
    await tester.pumpAndSettle();
  }

  Future<void> tapSave(WidgetTester tester) async {
    await flushDebounce(tester);
  }

  testWidgets('по умолчанию оба switch off, автостарт disabled', (
    tester,
  ) async {
    await pumpScreen(tester);
    await revealSwitches(tester);

    final a = tester.widget<SwitchListTile>(setsSwitch);
    final b = tester.widget<SwitchListTile>(autoSwitch);
    expect(a.value, isFalse);
    expect(a.onChanged, isNotNull);
    expect(b.value, isFalse);
    expect(b.onChanged, isNull, reason: 'B неактивна без A');
  });

  testWidgets('включение A разблокирует B, сохранение персистентно', (
    tester,
  ) async {
    await pumpScreen(tester);
    await revealSwitches(tester);

    await tester.tap(setsSwitch);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(autoSwitch).onChanged,
      isNotNull,
      reason: 'B становится доступной при A on',
    );

    await tester.tap(autoSwitch);
    await tester.pumpAndSettle();

    // Оба флага уже в store: переключатели сохраняются сразу.
    expect(store.settings!.trackSetsProgress, isTrue);
    expect(store.settings!.autoStartRestTimer, isTrue);

    // Повторный вход на экран показывает сохранённые значения.
    await pumpScreen(tester);
    await revealSwitches(tester);
    expect(tester.widget<SwitchListTile>(setsSwitch).value, isTrue);
    expect(tester.widget<SwitchListTile>(autoSwitch).value, isTrue);
  });

  testWidgets('выключение A оставляет B сохранённой, но disabled', (
    tester,
  ) async {
    await store.patchSettings(
      const SettingsPatch(trackSetsProgress: true, autoStartRestTimer: true),
    );
    await pumpScreen(tester);
    await revealSwitches(tester);
    expect(tester.widget<SwitchListTile>(autoSwitch).value, isTrue);

    await tester.tap(setsSwitch);
    await tester.pumpAndSettle();
    await tapSave(tester);

    expect(store.settings!.trackSetsProgress, isFalse);
    expect(
      store.settings!.autoStartRestTimer,
      isTrue,
      reason: 'B не сбрасывается, только игнорируется',
    );

    await pumpScreen(tester);
    await revealSwitches(tester);
    final b = tester.widget<SwitchListTile>(autoSwitch);
    expect(b.value, isTrue);
    expect(b.onChanged, isNull);
  });

  testWidgets('настройки A/B независимы по профилям', (tester) async {
    final firstId = store.currentProfileId;
    await store.patchSettings(
      const SettingsPatch(trackSetsProgress: true, autoStartRestTimer: true),
    );

    final secondId = await store.addProfile(
      ProfileEntry(id: 0, name: 'Второй'),
    );
    await store.switchProfile(secondId);
    await store.patchSettings(SettingsPatch());
    await store.switchProfile(firstId);

    await pumpScreen(tester);
    await revealSwitches(tester);
    expect(tester.widget<SwitchListTile>(setsSwitch).value, isTrue);
    expect(tester.widget<SwitchListTile>(autoSwitch).value, isTrue);

    // Профиль 2: оба флага off, B disabled.
    await store.switchProfile(secondId);
    await tester.pumpAndSettle();
    await revealSwitches(tester);
    expect(tester.widget<SwitchListTile>(setsSwitch).value, isFalse);
    expect(tester.widget<SwitchListTile>(autoSwitch).value, isFalse);
    expect(tester.widget<SwitchListTile>(autoSwitch).onChanged, isNull);
  });

  // ============ Выход: flush pending ============
  //
  // Кнопки «Сохранить» и диалога больше нет: back должен сам дописать
  // отложенную запись, а при ошибке — остаться на экране.

  Future<void> pumpPushed(WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const Key('openSettingsButton'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsScreen(),
                    ),
                  ),
                  child: const Text('Открыть настройки'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('openSettingsButton')));
    await tester.pumpAndSettle();
  }

  Future<void> tapBack(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('glassAppBar_backButton')));
    await tester.pumpAndSettle();
  }

  Future<void> drainSnackBarTimers(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }

  testWidgets('без правок «Назад» выходит сразу', (tester) async {
    await pumpPushed(tester);
    await tapBack(tester);

    expect(find.byType(SettingsScreen), findsNothing);
    expect(store.settings, isNull);
  });

  testWidgets('pending текст: «Назад» дописывает и выходит', (tester) async {
    await pumpPushed(tester);
    await tester.enterText(fieldByLabel('Вес (кг)'), '70');
    await tester.pump();

    // Debounce ещё не истёк — back обязан его отменить и дождаться записи.
    await tapBack(tester);

    expect(find.byType(SettingsScreen), findsNothing);
    expect(store.settings!.weight, 70.0);
  });

  testWidgets('ошибка записи: «Назад» остаётся и показывает SnackBar', (
    tester,
  ) async {
    final settingsRepo = FailingRepository<SettingsEntry>(
      fileName: 'settings.json',
    );
    store = buildStoreWithFakes(
      settingsManager: settingsRepo,
      initialProfileId: 1,
    );
    await store.refreshSettings();
    settingsRepo.failWrites = true;

    await pumpPushed(tester);
    await tester.enterText(fieldByLabel('Вес (кг)'), '70');
    await tester.pump();
    await tapBack(tester);

    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(
      find.textContaining('Не удалось сохранить настройки'),
      findsOneWidget,
    );
    expect(store.settings, isNull);
    await drainSnackBarTimers(tester);
  });
  // ============ Покрытие полей формы патчем (9 групп / 10 полей) ============
  //
  // Экран отправляет `SettingsPatch` только с полями формы. Эти тесты
  // фиксируют, что каждое поле доезжает до store и что чужие поля
  // (`show*`/`restDurationSeconds`/tips) не затираются.

  testWidgets('выбор пола сохраняется (genderSelector)', (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byKey(const Key('genderSelector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Женский').last);
    await tester.pumpAndSettle();
    await tapSave(tester);

    expect(store.settings!.gender, 'female');
    await drainSnackBar(tester);
  });

  testWidgets('возраст сохраняется и очищается (ageField)', (tester) async {
    await pumpScreen(tester);

    await tester.enterText(find.byKey(const Key('ageField')), '35');
    // Автоскролл к полю фокуса должен завершиться до `ensureVisible`
    // (см. комментарий в `enterAndSave`), иначе кнопка останется
    // за пределами вьюпорта.
    await tester.pumpAndSettle();
    await tapSave(tester);
    expect(store.settings!.age, 35);

    // SnackBar «Настройки сохранены» перекрывает кнопку — гасим его
    // таймер, иначе второй `tap` промахнётся (hit-test warning).
    await drainSnackBar(tester);

    await tester.enterText(find.byKey(const Key('ageField')), '');
    await tester.pumpAndSettle();
    await tapSave(tester);
    expect(store.settings!.age, isNull);
    await drainSnackBar(tester);
  });

  testWidgets('невалидный возраст не записывается', (tester) async {
    await pumpScreen(tester);

    await tester.enterText(find.byKey(const Key('ageField')), '0');
    await tester.pump();
    await flushDebounce(tester);

    expect(store.settings, isNull, reason: 'валидация не пустила запись');
  });

  testWidgets('очистка роста сбрасывает height (clearHeight)', (tester) async {
    await pumpScreen(tester);

    await enterAndSave(tester, 'Рост (см)', '180');
    expect(store.settings!.height, 180.0);

    await enterAndSave(tester, 'Рост (см)', '');
    expect(store.settings!.height, isNull);
    await drainSnackBar(tester);
  });

  // ============ ИМТ: пересчёт сразу при вводе ============
  //
  // Плашка «ИМТ …» и рекомендация по весу зависят от пола, роста и веса.
  // Раньше они обновлялись только в `_loadSettings` (после сохранения или
  // перезагрузки формы), поэтому ввод нового веса оставлял старый ИМТ.

  testWidgets('ИМТ пересчитывается сразу при вводе роста и веса', (
    tester,
  ) async {
    await pumpScreen(tester);
    expect(find.textContaining('недостаточно данных'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('heightField')), '180');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('недостаточно данных'),
      findsOneWidget,
      reason: 'одного роста для ИМТ мало',
    );

    await tester.enterText(find.byKey(const Key('weightField')), '78');
    await tester.pumpAndSettle();
    expect(find.text('ИМТ: 24.1 (норма)'), findsOneWidget);
    expect(find.textContaining('Рекомендуется сбросить'), findsOneWidget);

    // Очистка веса без сохранения сразу возвращает «недостаточно данных».
    await tester.enterText(find.byKey(const Key('weightField')), '');
    await tester.pumpAndSettle();
    expect(find.textContaining('недостаточно данных'), findsOneWidget);
  });

  testWidgets('смена пола обновляет рекомендацию по весу', (tester) async {
    await pumpScreen(tester);

    await tester.enterText(find.byKey(const Key('heightField')), '180');
    await tester.enterText(find.byKey(const Key('weightField')), '75');
    await tester.pumpAndSettle();
    // Пол не указан → целевой ИМТ 21.5 (как в `_updateBMI`): идеал 69.7 кг,
    // разница 5.3.
    expect(find.text('Рекомендуется сбросить 5.3 кг'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('genderSelector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('genderSelector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Мужской').last);
    await tester.pumpAndSettle();

    // Мужской: целевой ИМТ 22.5 → идеал 72.9 кг, разница 2.1.
    expect(find.text('Рекомендуется сбросить 2.1 кг'), findsOneWidget);
  });

  testWidgets('defaultSets/defaultReps сохраняются', (tester) async {
    await pumpScreen(tester);

    await tester.enterText(find.byKey(const Key('defaultSetsField')), '5');
    await tester.enterText(find.byKey(const Key('defaultRepsField')), '8');
    await tester.pump();
    await tapSave(tester);

    expect(store.settings!.defaultSets, 5);
    expect(store.settings!.defaultReps, 8);
    await drainSnackBar(tester);
  });

  testWidgets('невалидные defaultSets/defaultReps не попадают в форму', (
    tester,
  ) async {
    await store.patchSettings(
      const SettingsPatch(defaultSets: 3, defaultReps: 12),
    );
    await pumpScreen(tester);

    // `onChanged` принимает только > 0: «0» не меняет модель и не пишется.
    await tester.enterText(find.byKey(const Key('defaultSetsField')), '0');
    await tester.enterText(find.byKey(const Key('defaultRepsField')), '0');
    await tester.pump();
    await flushDebounce(tester);

    expect(store.settings!.defaultSets, 3);
    expect(store.settings!.defaultReps, 12);
  });

  testWidgets('сохранение экрана не затирает show*/restDurationSeconds/tips', (
    tester,
  ) async {
    await store.patchSettings(
      const SettingsPatch(
        showWeight: false,
        showSets: true,
        restDurationSeconds: 120,
        themeMode: 'dark',
      ),
    );
    await store.markDoubleTapSeen();
    await store.markLongPressSeen();

    await pumpScreen(tester);
    await tapSave(tester);

    final s = store.settings!;
    expect(s.showWeight, isFalse, reason: 'экран не отправляет show*');
    expect(s.showSets, isTrue);
    expect(s.restDurationSeconds, 120, reason: 'экран не отправляет rest');
    expect(s.themeMode, 'dark');
    expect(
      s.workoutTipsDoubleTapSeen,
      isTrue,
      reason: 'tips пишут только mark*',
    );
    expect(s.workoutTipsLongPressSeen, isTrue);
    await drainSnackBar(tester);
  });

  testWidgets('на свежем профиле сохранение создаёт запись: дефолты + форма', (
    tester,
  ) async {
    expect(store.settings, isNull);

    await pumpScreen(tester);
    await tester.enterText(fieldByLabel('Вес (кг)'), '70');
    await tester.pump();
    await tapSave(tester);

    final s = store.settings;
    expect(s, isNotNull);
    expect(s!.weight, 70.0);
    expect(s.profileId, store.currentProfileId);
    expect(s.themeMode, 'system');
    expect(s.defaultSets, 3);
    expect(s.defaultReps, 12);
    expect(s.restDurationSeconds, 90);
    await drainSnackBar(tester);
  });
}
