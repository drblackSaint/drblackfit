import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/tree_font_sizes.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/theme/app_themes.dart';
import 'package:drblackfit/widgets/settings_screen.dart';
import 'package:drblackfit/widgets/tree_font_preview.dart';

import '../support/store_fakes.dart';

/// Тесты секции «Размер шрифта в списках» на `SettingsScreen`.
///
/// Покрывает девять проверок плана `plans/needImpl/tree-font-sizes.md`
/// (§ 6.2): наличие и значения ползунков, живое превью, сброс, сохранение,
/// disabled при `!canMutate`, ошибку записи, отсутствие затирания
/// несохранённого значения при notify, overflow на 32 px и при
/// `textScaler 2.0`.
///
/// Правила `08-testing.md`: store — в `setUp` (не внутри `testWidgets`),
/// `DataManager.persistChanges = false`, tempDir для real-I/O `setUp`.
void main() {
  late Directory tempDir;
  late AppDataStore store;

  /// Ключи пяти ползунков (роли размеров).
  const sliderKeys = <String>[
    'fontSizeYearSlider',
    'fontSizeMonthSlider',
    'fontSizeDaySlider',
    'fontSizeEntryTitleSlider',
    'fontSizeEntryDetailsSlider',
  ];

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    DataManager.persistChanges = false;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_fonts_');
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

  /// Монтирует экран.
  ///
  /// `home:` — сам `SettingsScreen`: `GradientScaffold` уже содержит
  /// `Scaffold`, второй не нужен. Тема — из `store.treeFontSizes`, как в
  /// `main.dart`: превью обязано строиться из локальной копии настроек, а
  /// не из темы, поэтому расхождение здесь как раз и проверяется.
  Future<void> pumpScreen(WidgetTester tester, {TextScaler? textScaler}) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: MaterialApp(
          theme: buildLightTheme(fontSizes: store.treeFontSizes),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [kAppLocale],
          home: Builder(
            builder: (context) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: textScaler == null
                    ? media
                    : media.copyWith(textScaler: textScaler),
                child: const SettingsScreen(),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  double sliderValue(WidgetTester tester, String key) =>
      tester.widget<Slider>(find.byKey(Key(key))).value;

  String valueLabel(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key('${key}Value'))).data!;

  /// `fontSize` строки превью по её ключу (`Text`/`Text.rich` со `style`).
  double previewFont(WidgetTester tester, String previewKey) =>
      tester.widget<Text>(find.byKey(Key(previewKey))).style!.fontSize!;

  /// Корневой `fontSize` строки данных превью: ключ стоит непосредственно на
  /// `RichText`, поэтому `previewFont` (ожидающий `Text`) не подходит.
  double previewRootFontSize(WidgetTester tester, String previewKey) => tester
      .widget<RichText>(find.byKey(Key(previewKey)))
      .text
      .style!
      .fontSize!;

  /// Эффективный `fontSize` спана с [needle] внутри `RichText` превью:
  /// сливает стили всех предков `TextSpan` (в т.ч. корневой `entryDetails`).
  double previewSpanFontSize(
    WidgetTester tester,
    String previewKey,
    String needle,
  ) {
    final rt = tester.widget<RichText>(find.byKey(Key(previewKey)));
    TextStyle? result;
    void walk(InlineSpan span, TextStyle inherited) {
      if (result != null || span is! TextSpan) return;
      final merged = inherited.merge(span.style);
      if ((span.text ?? '').contains(needle)) {
        result = merged;
        return;
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        walk(child, merged);
      }
    }

    walk(rt.text, const TextStyle());
    if (result == null) {
      throw StateError(
        'TextSpan с needle "$needle" не найден в '
        '"${rt.text.toPlainText()}"',
      );
    }
    return result!.fontSize!;
  }

  /// Программно двигает ползунок: `onChanged` (превью) + `onChangeEnd`
  /// (запись в store), как сделал бы пользователь.
  Future<void> setSlider(WidgetTester tester, String key, int value) async {
    final slider = tester.widget<Slider>(find.byKey(Key(key)));
    slider.onChanged!(value.toDouble());
    slider.onChangeEnd!(value.toDouble());
    await tester.pumpAndSettle();
  }

  /// Прокручивает экран к строке превью (экран длиннее вьюпорта теста).
  Future<void> scrollToPreview(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(const Key('fontPreviewEntryTitle')));
    await tester.pumpAndSettle();
  }

  /// Гасит таймеры `SnackBar` (образец — `workout_table_test.dart`).
  /// Без этого на teardown останется pending `Timer` и тест упадёт с
  /// «A Timer is still pending».
  Future<void> drainSnackBarTimers(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }

  Future<void> seedSizes(TreeFontSizes sizes) async {
    await store.patchSettings(SettingsPatch(treeFontSizes: sizes));
  }

  // ============ 1. Состав и начальные значения ============

  testWidgets('секция и пять ползунков отрисованы, значения — из store', (
    tester,
  ) async {
    const saved = TreeFontSizes(
      year: 20,
      month: 18,
      day: 16,
      entryTitle: 22,
      entryDetails: 12,
    );
    await seedSizes(saved);

    await pumpScreen(tester);
    await scrollToPreview(tester);

    expect(find.text('Размер шрифта в списках'), findsOneWidget);
    expect(find.byType(TreeFontPreview), findsOneWidget);

    for (final key in sliderKeys) {
      expect(find.byKey(Key(key)), findsOneWidget, reason: 'ползунок $key');
      expect(find.byKey(Key('${key}Value')), findsOneWidget);
    }

    // Канонические подписи (§ 2.3).
    expect(find.text('Год / категория'), findsOneWidget);
    expect(find.text('Месяц / день-плитка'), findsOneWidget);
    expect(find.text('День'), findsOneWidget);
    expect(find.text('Название упражнения / категории'), findsOneWidget);
    expect(find.text('Данные упражнения / измерения'), findsOneWidget);

    expect(sliderValue(tester, 'fontSizeYearSlider'), 20);
    expect(sliderValue(tester, 'fontSizeMonthSlider'), 18);
    expect(sliderValue(tester, 'fontSizeDaySlider'), 16);
    expect(sliderValue(tester, 'fontSizeEntryTitleSlider'), 22);
    expect(sliderValue(tester, 'fontSizeEntryDetailsSlider'), 12);

    // Числовые подписи совпадают со значениями.
    expect(valueLabel(tester, 'fontSizeYearSlider'), '20');
    expect(valueLabel(tester, 'fontSizeEntryDetailsSlider'), '12');

    // Превью показывает размеры локальной копии.
    expect(previewFont(tester, 'fontPreviewYear'), 20);
    expect(previewFont(tester, 'fontPreviewMonth'), 18);
    expect(previewFont(tester, 'fontPreviewDay'), 16);
    expect(previewFont(tester, 'fontPreviewEntryTitle'), 22);
    expect(previewRootFontSize(tester, 'fontPreviewEntryDetails'), 12);
    // Производные — из формулы, а не из состояния формы.
    expect(previewFont(tester, 'fontPreviewDaySubtitle'), 15);
    expect(previewFont(tester, 'fontPreviewEntryMeta'), 10);
    expect(previewSpanFontSize(tester, 'fontPreviewEntryDetails', '🏆'), 14);
    // Мини-журнал: заголовок группы упражнений — entryTitle.
    expect(previewFont(tester, 'fontPreviewGroupTitle'), 22);

    // Заголовок карточки: корень — entryTitle обычным, имя — bold,
    // категория наследует корневой entryTitle (а не entryMeta).
    final entryTitle = tester.widget<Text>(
      find.byKey(const Key('fontPreviewEntryTitle')),
    );
    final root = entryTitle.textSpan! as TextSpan;
    expect(root.style!.fontSize, 22);
    expect(root.style!.fontWeight, FontWeight.normal);
    final nameSpan = root.children!.first as TextSpan;
    expect(nameSpan.style!.fontWeight, FontWeight.bold);
    expect(nameSpan.style!.fontSize, 22);
    final categorySpan = root.children![1] as TextSpan;
    expect(categorySpan.style, isNull);
    expect(categorySpan.text, ' — Грудь');
  });

  testWidgets('ползунки в диапазоне 10..32 с шагом 1', (tester) async {
    await pumpScreen(tester);

    for (final key in sliderKeys) {
      final slider = tester.widget<Slider>(find.byKey(Key(key)));
      expect(slider.min, 10, reason: key);
      expect(slider.max, 32, reason: key);
      expect(slider.divisions, 22, reason: key);
    }
  });

  // ============ 2. Взаимодействие ============

  testWidgets('drag ползунка меняет числовую подпись и размер в превью', (
    tester,
  ) async {
    await pumpScreen(tester);

    await tester.ensureVisible(find.byKey(const Key('fontSizeDaySlider')));
    await tester.pumpAndSettle();

    // Вправо до упора: значение должно дойти до максимума.
    await tester.drag(
      find.byKey(const Key('fontSizeDaySlider')),
      const Offset(500, 0),
    );
    await tester.pumpAndSettle();

    expect(sliderValue(tester, 'fontSizeDaySlider'), 32);
    expect(valueLabel(tester, 'fontSizeDaySlider'), '32');
    expect(previewFont(tester, 'fontPreviewDay'), 32);
    // Производная подпись дня — `day − 1`.
    expect(previewFont(tester, 'fontPreviewDaySubtitle'), 31);
  });

  testWidgets('все пять ползунков независимо меняют свои роли', (tester) async {
    await pumpScreen(tester);

    await setSlider(tester, 'fontSizeYearSlider', 30);
    await setSlider(tester, 'fontSizeMonthSlider', 28);
    await setSlider(tester, 'fontSizeDaySlider', 26);
    await setSlider(tester, 'fontSizeEntryTitleSlider', 24);
    await setSlider(tester, 'fontSizeEntryDetailsSlider', 18);

    await scrollToPreview(tester);
    expect(previewFont(tester, 'fontPreviewYear'), 30);
    expect(previewFont(tester, 'fontPreviewMonth'), 28);
    expect(previewFont(tester, 'fontPreviewDay'), 26);
    expect(previewFont(tester, 'fontPreviewEntryTitle'), 24);
    expect(previewRootFontSize(tester, 'fontPreviewEntryDetails'), 18);
    expect(previewFont(tester, 'fontPreviewEntryMeta'), 16);
    expect(previewSpanFontSize(tester, 'fontPreviewEntryDetails', '🏆'), 20);
    expect(previewFont(tester, 'fontPreviewGroupTitle'), 24);

    // Каждый `onChangeEnd` уже записал своё значение в store.
    expect(store.treeFontSizes.year, 30);
    expect(store.treeFontSizes.month, 28);
    expect(store.treeFontSizes.day, 26);
    expect(store.treeFontSizes.entryTitle, 24);
    expect(store.treeFontSizes.entryDetails, 18);
  });

  // ============ 3. Сброс ============

  testWidgets('«Сбросить размеры» → дефолты, остальные поля формы целы', (
    tester,
  ) async {
    await pumpScreen(tester);

    // Меняем поле, не относящееся к размерам.
    final weightField = find.ancestor(
      of: find.text('Вес (кг)'),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(weightField, '75');
    await tester.pumpAndSettle();

    await setSlider(tester, 'fontSizeYearSlider', 30);
    await setSlider(tester, 'fontSizeEntryDetailsSlider', 20);
    await scrollToPreview(tester);
    expect(previewFont(tester, 'fontPreviewYear'), 30);

    await tester.ensureVisible(find.byKey(const Key('fontSizeResetButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fontSizeResetButton')));
    await tester.pumpAndSettle();

    await scrollToPreview(tester);
    expect(previewFont(tester, 'fontPreviewYear'), 16);
    expect(previewFont(tester, 'fontPreviewMonth'), 14);
    expect(previewFont(tester, 'fontPreviewDay'), 12);
    expect(previewFont(tester, 'fontPreviewEntryTitle'), 16);
    expect(previewRootFontSize(tester, 'fontPreviewEntryDetails'), 14);

    // Остальные поля формы не пострадали.
    final editable = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const Key('weightField')),
        matching: find.byType(EditableText),
      ),
    );
    expect(editable.controller.text, '75');
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(const Key('defaultSetsField')),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      '3',
    );
  });

  testWidgets('сброс применяется сразу', (tester) async {
    const saved = TreeFontSizes(year: 24);
    await seedSizes(saved);
    await pumpScreen(tester);

    await tester.ensureVisible(find.byKey(const Key('fontSizeResetButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fontSizeResetButton')));
    await tester.pumpAndSettle();

    expect(store.treeFontSizes.year, TreeFontSizes.standard.year);
  });

  // ============ 4. Запись по onChangeEnd ============

  testWidgets('ползунок пишется в store по onChangeEnd', (tester) async {
    await pumpScreen(tester);

    await setSlider(tester, 'fontSizeEntryTitleSlider', 26);
    await setSlider(tester, 'fontSizeDaySlider', 20);

    expect(store.treeFontSizes.entryTitle, 26);
    expect(store.treeFontSizes.day, 20);
    expect(find.text('Сохранить'), findsNothing);
  });

  // ============ 5. canMutate == false ============

  group('карантин profiles.json (canMutate == false)', () {
    setUp(() async {
      // Реальный I/O — в `setUp`, а не внутри `testWidgets`: в fake-async
      // `createForTesting()` не завершится без `runAsync`.
      await File(
        '${tempDir.path}/app_state.json',
      ).writeAsString('[{"id":0,"currentProfileId":1,"schemaVersion":1}]');
      await File('${tempDir.path}/profiles.json').writeAsString('not json');
      store = await AppDataStore.createForTesting();
    });

    testWidgets('ползунки и «Сбросить размеры» disabled', (tester) async {
      expect(store.canMutate, isFalse, reason: 'sanity: карантин profiles');

      await pumpScreen(tester);

      for (final key in sliderKeys) {
        final slider = tester.widget<Slider>(find.byKey(Key(key)));
        expect(slider.onChanged, isNull, reason: key);
      }

      await tester.ensureVisible(find.byKey(const Key('fontSizeResetButton')));
      await tester.pumpAndSettle();
      final reset = tester.widget<TextButton>(
        find.byKey(const Key('fontSizeResetButton')),
      );
      expect(reset.onPressed, isNull);
    });
  });

  // ============ 6. Ошибка записи ============

  group('ошибка patchSettings', () {
    late FailingRepository<SettingsEntry> repo;

    setUp(() async {
      repo = FailingRepository<SettingsEntry>(fileName: 'settings.json');
      store = buildStoreWithFakes(settingsManager: repo, initialProfileId: 1);
      await store.refreshSettings();
      // Baseline: успешное сохранение до включения сбоя. Без него
      // `store.settings == null` и проверка «не изменён» вакуумна.
      await store.patchSettings(const SettingsPatch(weight: 80.0));
      expect(store.settings, isNotNull, reason: 'sanity: baseline сохранён');
    });

    testWidgets('SnackBar с ошибкой, store.settings не изменён', (
      tester,
    ) async {
      repo.failWrites = true;

      await pumpScreen(tester);
      expect(
        store.treeFontSizes,
        TreeFontSizes.standard,
        reason: 'sanity: дефолты до правки',
      );

      await setSlider(tester, 'fontSizeDaySlider', 24);

      expect(
        find.textContaining('Не удалось сохранить настройки'),
        findsOneWidget,
      );
      expect(store.settings!.weight, 80.0);
      expect(
        store.treeFontSizes,
        TreeFontSizes.standard,
        reason: 'при ошибке кэш store не обновляется',
      );

      await drainSnackBarTimers(tester);
    });
  });

  // ============ 7. notify не затирает несохранённое значение ============

  testWidgets('notify в том же профиле не затирает несохранённый ползунок', (
    tester,
  ) async {
    await pumpScreen(tester);

    await setSlider(tester, 'fontSizeDaySlider', 20);
    await scrollToPreview(tester);
    expect(previewFont(tester, 'fontPreviewDay'), 20);

    // Любая мутация store в том же профиле даёт notifyListeners.
    // `_onStoreChanged` обязан перезагрузить форму только при смене профиля.
    await store.markLongPressSeen();
    await tester.pumpAndSettle();

    await scrollToPreview(tester);
    expect(
      previewFont(tester, 'fontPreviewDay'),
      20,
      reason: 'несохранённый ползунок должен остаться',
    );
    expect(sliderValue(tester, 'fontSizeDaySlider'), 20);
  });

  // ============ 8. Overflow на 32 px ============

  testWidgets('32 px на узком экране: превью и экран без overflow', (
    tester,
  ) async {
    // Узкий экран нужен, чтобы длинные строки макета реально переносились
    // (на дефолтных 800 px они помещаются в одну строку).
    //
    // 400, а не 360: на 360 экран настроек уже переполняется **до этой
    // фичи** — Row кнопок «Сохранить»/«Очистить» (spaceEvenly, дети без
    // flex) требует ~360 px при доступных 328. Это отдельный долг,
    // зафиксирован в `plans/spec/09-known-issues.md § Watchlist`; здесь
    // проверяется именно наша секция.
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pumpScreen(tester);

    for (final key in sliderKeys) {
      await setSlider(tester, key, 32);
    }

    await tester.ensureVisible(
      find.byKey(const Key('fontPreviewEntryDetails')),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(previewFont(tester, 'fontPreviewYear'), 32);
    expect(previewRootFontSize(tester, 'fontPreviewEntryDetails'), 32);
    expect(previewSpanFontSize(tester, 'fontPreviewEntryDetails', '🏆'), 34);
  });

  // ============ 9. textScaler 2.0 ============

  testWidgets('textScaler 2.0: числа ползунков не обрезаны, overflow нет', (
    tester,
  ) async {
    await pumpScreen(tester, textScaler: TextScaler.linear(2.0));

    for (final key in sliderKeys) {
      final valueFinder = find.byKey(Key('${key}Value'));
      expect(valueFinder, findsOneWidget, reason: key);

      // Число живёт в `ConstrainedBox(minWidth: 32)` без верхней границы:
      // жёсткий `SizedBox(width: 32)` обрезал бы его при textScaler 2.0.
      final boxes = tester.widgetList<ConstrainedBox>(
        find.ancestor(of: valueFinder, matching: find.byType(ConstrainedBox)),
      );
      expect(
        boxes.any(
          (b) =>
              b.constraints.minWidth == 32 &&
              b.constraints.maxWidth == double.infinity,
        ),
        isTrue,
        reason: '$key: число не должно быть зажато фиксированной шириной',
      );
    }

    await tester.ensureVisible(find.byKey(const Key('fontSizeDaySlider')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('fontSizeResetButton')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    // Экран остаётся работоспособным: значение читается и меняется.
    expect(sliderValue(tester, 'fontSizeDaySlider'), 12);
    expect(valueLabel(tester, 'fontSizeDaySlider'), '12');
  });
}
