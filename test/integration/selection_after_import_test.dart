import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';
import 'package:drblackfit/utils/exchange/data_exporter.dart';
import 'package:drblackfit/utils/exchange/data_importer.dart';
import 'package:drblackfit/utils/exchange/export_format.dart';
import 'package:drblackfit/utils/exchange/import_result.dart';
import 'package:drblackfit/utils/exchange/sheet_registry.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/widgets/workout_table.dart';

/// IT-2 плана `plans/needImpl/id-lookup-and-selection-safety.md`:
/// import variant C (`deleteMissing: true`) в смонтированный журнал с
/// активным выбором. Пустая секция журнала удаляет все записи профиля —
/// выбранный id исчезает, экран не должен упасть.
///
/// Реальный I/O (`applyImport` → auto-backup → `reloadAll`) — только
/// внутри `tester.runAsync`, иначе fake-async не дождётся файлов.
void main() {
  late Directory tempDir;
  late Future<Directory> Function() originalDirectoryProvider;
  late AppDataStore store;
  late List<int> importBytes;
  late int workoutId;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    DataManager.persistChanges = true;
    DataManager.saveDataCallCount = 0;
    originalDirectoryProvider = DataManager.directoryProvider;

    tempDir = await Directory.systemTemp.createTemp('drblackfit_it_import_');
    DataManager.directoryProvider = () async => tempDir;
    BackupManager.appDocDirProvider = () async => tempDir;
    BackupManager.tempDirProvider = () async => tempDir;
    BackupManager.pickFileProvider = () async => null;
    BackupManager.shareProvider =
        (_) async => ShareResult('', ShareResultStatus.success);

    store = await AppDataStore.createForTesting();
    final registry = SheetRegistry.standard();
    final exporter = DataExporter(registry: registry);

    // 1. Байты «пустого профиля» — ДО добавления записи журнала.
    //    workouts-секция пуста → variant C удалит всё в секции.
    importBytes = await exporter.exportAll(store, ExportFormat.zipCsv);

    // 2. Seed живого store — в реальной зоне (`persistChanges = true`).
    await store.patchSettings(SettingsPatch());
    await store.markDoubleTapSeen();
    await store.markLongPressSeen();
    workoutId = await store.addWorkout(WorkoutEntry(
      id: 0,
      date: DateFormat('yyyy-MM-dd').format(DateTime.now()),
      exerciseId: store.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 50.0,
      isExec: false,
    ));
    expect(store.workouts, hasLength(1));
  });

  tearDown(() async {
    BackupManager.reset();
    DataManager.directoryProvider = originalDirectoryProvider;
    DataManager.persistChanges = true;
    DataManager.saveDataCallCount = 0;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> pumpJournal(WidgetTester tester) async {
    final controller = RestTimerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppDataStore>.value(value: store),
          ChangeNotifierProvider<RestTimerController>.value(value: controller),
        ],
        child: MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [kAppLocale],
          home: const Scaffold(body: WorkoutTable()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('import variant C сбрасывает выбор в смонтированном журнале',
      (tester) async {
    await pumpJournal(tester);

    // ── Выделение (пауза таймера одиночного тапа) ──
    final card = find.textContaining(store.exercises.first.name);
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pump(const Duration(milliseconds: kCardSingleTapDelayMs + 50));
    await tester.pumpAndSettle();
    expect(find.text('Изменить'), findsOneWidget, reason: 'sanity: выбрано');
    expect(find.text('Удалить'), findsOneWidget);

    // ── Боевой путь импорта: backup → variant C → reloadAll ──
    ImportResult? result;
    await tester.runAsync(() async {
      result = await DataImporter(
        store: store,
        registry: SheetRegistry.standard(),
      ).applyImport(
        importBytes,
        ExportFormat.zipCsv,
        deleteMissing: true,
      );
    });
    await tester.pumpAndSettle();

    // ── Контракт импорта ──
    expect(result, isNotNull);
    expect(result!.outcome, ImportOutcome.success);
    expect(result!.deleted, 1,
        reason: 'variant C удалил единственную запись журнала');
    expect(store.workouts, isEmpty,
        reason: 'sanity: импортированная workouts-секция пуста');

    // ── Контракт плана: нет падения, выбора нет ──
    expect(tester.takeException(), isNull);
    expect(store.workouts.any((w) => w.id == workoutId), isFalse);
    expect(find.text('Изменить'), findsNothing);
    expect(find.text('Удалить'), findsNothing);
    expect(find.text('Новый день'), findsNothing);
  });
}
