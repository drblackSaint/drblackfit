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
import 'package:drblackfit/data/storage_recovery_registry.dart';
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/widgets/workout_table.dart';

/// IT-1 плана `plans/needImpl/id-lookup-and-selection-safety.md`:
/// restore **настоящего ZIP** в смонтированный журнал с активным выбором.
///
/// Закрывает сценарий 3 § 0.2 (ранее — только ручной acceptance) и Q7.
/// Реальный I/O (`reloadAll` внутри `performRestoreLocked`) выполняется
/// через `tester.runAsync` — иначе fake-async его не дождётся.
void main() {
  late Directory tempDir1;
  late Directory tempDir2;
  late Future<Directory> Function() originalDirectoryProvider;
  late AppDataStore store;
  late String zipPath;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  Future<RestoreOutcome> restoreLocked({
    required AppDataStore store,
    required String zipPath,
    required String archiveName,
    required void Function(String) showInfo,
    required void Function(String) showWarning,
    required void Function(String) showError,
  }) async {
    final exec = await StorageWriteGate.shared.run(
      (lease) => BackupManager.performRestoreLocked(
        store: store,
        appDocDir: store.storageDirectory!,
        zipPath: zipPath,
        archiveName: archiveName,
        lease: lease,
      ),
    );
    for (final message in exec.messages) {
      switch (message.kind) {
        case RestoreMessageKind.info:
          showInfo(message.text);
          break;
        case RestoreMessageKind.warning:
          showWarning(message.text);
          break;
        case RestoreMessageKind.error:
          showError(message.text);
          break;
      }
    }
    return exec.outcome;
  }

  setUp(() async {
    DataManager.persistChanges = true;
    DataManager.saveDataCallCount = 0;
    StorageRecoveryRegistry.resetForTests();
    AppDataStore.debugHook = null;
    originalDirectoryProvider = DataManager.directoryProvider;

    tempDir1 = await Directory.systemTemp.createTemp('drblackfit_it_restore1_');
    tempDir2 = await Directory.systemTemp.createTemp('drblackfit_it_restore2_');

    BackupManager.appDocDirProvider = () async => tempDir1;
    BackupManager.tempDirProvider = () async => tempDir1;
    BackupManager.pickFileProvider = () async => null;
    BackupManager.shareProvider =
        (_) async => ShareResult('', ShareResultStatus.success);

    // ── Источник бэкапа: свежий store в tempDir2 (без записей) ──
    // Всё в `setUp` — это реальная зона, `runAsync`-танцы не нужны.
    DataManager.directoryProvider = () async => tempDir2;
    await AppDataStore.createForTesting();
    final zipBytes = await BackupManager.buildZipBytesForTesting(tempDir2);
    expect(zipBytes, isNotNull,
        reason: 'свежий store создаёт дефолтные файлы — бэкап не пуст');
    zipPath = '${tempDir2.path}/restore.zip';
    await File(zipPath).writeAsBytes(zipBytes!);

    // ── Живой store: tempDir1. Провайдер обязан указывать сюда ДО
    // монтирования: `reloadAll` внутри restore пересоздаёт менеджеры и
    // читает файлы по текущему провайдеру.
    DataManager.directoryProvider = () async => tempDir1;
    store = await AppDataStore.createForTesting();

    // ── Seed живого store — тоже в `setUp` (реальная зона): при
    // `persistChanges = true` любой store-вызов пишет файл, а в
    // fake-async внутри `testWidgets` такой await не завершится никогда.
    // Подсказки погашены, иначе tips-баннер — нулевой элемент `ListView`.
    await store.patchSettings(SettingsPatch());
    await store.markDoubleTapSeen();
    await store.markLongPressSeen();
    await store.addWorkout(WorkoutEntry(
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
    if (await tempDir1.exists()) await tempDir1.delete(recursive: true);
    if (await tempDir2.exists()) await tempDir2.delete(recursive: true);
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

  testWidgets('restore ZIP сбрасывает выбор в смонтированном журнале',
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

    final infos = <String>[];
    final warnings = <String>[];
    final errors = <String>[];

    // ── Боевой путь restore: ZIP → auto-backup → распаковка → reloadAll ──
    RestoreOutcome? outcome;
    await tester.runAsync(() async {
      outcome = await restoreLocked(
        store: store,
        zipPath: zipPath,
        archiveName: 'restore.zip',
        showInfo: infos.add,
        showWarning: warnings.add,
        showError: errors.add,
      );
    });
    await tester.pumpAndSettle();

    // ── Контракт restore ──
    expect(outcome, RestoreOutcome.success);
    expect(errors, isEmpty);
    expect(infos.any((s) => s.contains('Восстановлено')), isTrue,
        reason: 'сообщение restore не перекрыто сбросом выбора');

    // ── Контракт плана: нет падения, выбора нет, данных нет ──
    expect(tester.takeException(), isNull);
    expect(store.workouts, isEmpty,
        reason: 'sanity: восстановлен бэкап без записей журнала');
    expect(find.text('Изменить'), findsNothing);
    expect(find.text('Удалить'), findsNothing);
    expect(find.text('Новый день'), findsNothing);
  });
}
