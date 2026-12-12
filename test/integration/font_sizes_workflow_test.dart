import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/tree_font_sizes.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/theme/app_themes.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/widgets/workout_table.dart';

/// E2E «размеры шрифтов деревьев»: store → тема → дерево (часть 1) и
/// персистентность после «рестарта» (часть 2).
///
/// Часть 1 повторяет проводку `main.dart:132-140`
/// (`Consumer<AppDataStore>` → `buildLightTheme(fontSizes: store.treeFontSizes)`),
/// но **не** монтирует `MyApp` целиком: его `initState` дергает
/// `RestNotificationService.init()`, плагин в тестах недоступен. Расхождение
/// с `main.dart` — две строки, покрывается ревью.
///
/// Часть 2 — plain `test` с реальным I/O и `persistChanges = true`:
/// без `directoryProvider` `createForTesting()` уходит в
/// `getApplicationDocumentsDirectory()` → `MissingPluginException`.
void main() {
  late Directory tempDir;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  String today() => DateFormat('yyyy-MM-dd').format(DateTime.now());

  // ==================== Часть 1: store → тема → дерево ====================

  group('часть 1: сохранил → применилось без рестарта', () {
    late AppDataStore store;

    setUp(() async {
      DataManager.saveDataCallCount = 0;
      DataManager.persistChanges = false;
      tempDir = await Directory.systemTemp.createTemp('drblackfit_font_e2e_');
      DataManager.directoryProvider = () async => tempDir;
      store = await AppDataStore.createForTesting();

      // На свежем store записи настроек нет (`_populateIfNeeded` её не
      // создаёт), поэтому `store.settings!` ниже был бы NPE.
      await store.patchSettings(SettingsPatch());
      // Советы в журнале не нужны: баннер сдвигает список.
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      // Seed — сегодня: журнал авто-раскрывает только текущий день.
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: today(),
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        isExec: true,
      ));
    });

    tearDown(() async {
      DataManager.persistChanges = true;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Widget wrap() {
      final controller = RestTimerController();
      addTearDown(controller.dispose);
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<AppDataStore>.value(value: store),
          ChangeNotifierProvider<RestTimerController>.value(value: controller),
        ],
        child: Consumer<AppDataStore>(
          builder: (context, s, _) => MaterialApp(
            theme: buildLightTheme(fontSizes: s.treeFontSizes),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const [kAppLocale],
            home: const Scaffold(body: WorkoutTable()),
          ),
        ),
      );
    }

    testWidgets('patchSettings(treeFontSizes: day: 24) → размер дня 24',
        (tester) async {
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final now = DateTime.now();
      final dayFinder =
          find.text(DateFormat('dd MMMM yyyy, EEEE', 'ru').format(now));

      expect(dayFinder, findsOneWidget, reason: 'sanity: seed-день раскрыт');
      expect(
        tester.widget<Text>(dayFinder).style!.fontSize,
        12,
        reason: 'до сохранения — дефолт',
      );

      // Ровно то, что делает `SettingsScreen` по «Сохранить»: частичный
      // патч только с размерами шрифтов.
      await store.patchSettings(
        const SettingsPatch(treeFontSizes: TreeFontSizes(day: 24)),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(dayFinder).style!.fontSize,
        24,
        reason: 'тема пересобралась через Consumer → дерево применило размер',
      );
    });

    testWidgets('все пять ролей доезжают до дерева сразу', (tester) async {
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      const sizes = TreeFontSizes(
        year: 20,
        month: 18,
        day: 24,
        entryTitle: 22,
        entryDetails: 16,
      );
      await store.patchSettings(const SettingsPatch(treeFontSizes: sizes));
      await tester.pumpAndSettle();

      final now = DateTime.now();
      expect(
        tester.widget<Text>(find.text(now.year.toString())).style!.fontSize,
        20,
      );
      expect(
        tester
            .widget<Text>(find.text(DateFormat(
              'dd MMMM yyyy, EEEE',
              'ru',
            ).format(now)))
            .style!
            .fontSize,
        24,
      );
      // Данные карточки — сырой `RichText`, корневой стиль `entryDetails`.
      final card = tester.widget<RichText>(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains('1ПМ'),
        ),
      );
      expect(card.text.style!.fontSize, 16);
    });
  });

  // ==================== Часть 2: персистентность ====================

  group('часть 2: размеры переживают рестарт', () {
    late Future<Directory> Function() originalProvider;

    setUp(() async {
      DataManager.saveDataCallCount = 0;
      // Реальный I/O: запись на диск и чтение новым экземпляром store.
      DataManager.persistChanges = true;
      tempDir = await Directory.systemTemp.createTemp('drblackfit_font_persist_');
      originalProvider = DataManager.directoryProvider;
      DataManager.directoryProvider = () async => tempDir;
    });

    tearDown(() async {
      DataManager.persistChanges = true;
      DataManager.directoryProvider = originalProvider;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('новый store на том же каталоге читает сохранённые размеры', () async {
      final first = await AppDataStore.createForTesting();
      const sizes = TreeFontSizes(
        year: 24,
        month: 22,
        day: 20,
        entryTitle: 26,
        entryDetails: 18,
      );
      await first.patchSettings(SettingsPatch(treeFontSizes: sizes));
      expect(first.treeFontSizes, sizes, reason: 'sanity: сохранилось в кэш');

      // «Рестарт»: независимый экземпляр на том же каталоге.
      final second = await AppDataStore.createForTesting();
      expect(second.treeFontSizes, sizes);

      // Значение лежит именно в settings.json профиля.
      final raw = await File('${tempDir.path}/settings.json').readAsString();
      expect(raw, contains('treeFontSizes'));
      expect(raw, contains('"entryTitle":26'));
    });

    test('clearSettings после рестарта → дефолты', () async {
      final first = await AppDataStore.createForTesting();
      await first.patchSettings(
        const SettingsPatch(treeFontSizes: TreeFontSizes(year: 30)),
      );
      await first.clearSettings();

      final second = await AppDataStore.createForTesting();
      expect(second.treeFontSizes, TreeFontSizes.standard);
    });

    test('старый settings.json без treeFontSizes читается без миграции',
        () async {
      await File('${tempDir.path}/settings.json').writeAsString(
        '[{"id":1,"profileId":1,"weightKg":80.0,"themeMode":"dark"}]',
      );

      final store = await AppDataStore.createForTesting();

      expect(store.settings, isNotNull);
      expect(store.settings!.weight, 80.0, reason: 'старые поля целы');
      expect(store.settings!.themeMode, 'dark');
      expect(store.treeFontSizes, TreeFontSizes.standard);
      expect(store.hasSkippedRecords, isFalse,
          reason: 'поле additive — баннер «часть записей не прочитана» не нужен');
    });
  });
}
