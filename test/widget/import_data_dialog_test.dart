import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/dialogs/import_data_dialog.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/exchange/data_importer.dart';
import 'package:drblackfit/utils/exchange/export_format.dart';
import 'package:drblackfit/utils/exchange/import_preview.dart';
import 'package:drblackfit/utils/exchange/import_result.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/sheet_registry.dart';
import 'package:drblackfit/utils/exchange/zip_csv_writer.dart';
import 'package:drblackfit/utils/file_picker_provider.dart';

/// Фейковый `DataImporter`: возвращает заранее подготовленные
/// `ImportPreview` / `ImportResult`, без файлового I/O. Используется
/// в сценариях, где реальный `applyImport` делал бы backup/save/reload
/// на диск — а это не работает в fake-async `testWidgets`.
class _FakeImporter extends DataImporter {
  final ImportPreview previewResult;
  final ImportResult applyResult;

  _FakeImporter({
    required super.store,
    required super.registry,
    required this.previewResult,
    required this.applyResult,
  });

  @override
  Future<ImportPreview> previewImport(List<int> bytes, ExportFormat format) async =>
      previewResult;

  @override
  Future<ImportResult> applyImport(
    List<int> bytes,
    ExportFormat format, {
    required bool deleteMissing,
  }) async =>
      applyResult;
}

void main() {
  late AppDataStore store;
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_imp_ui_');
    // directoryProvider нужен для `DataManager.init()` (читает файлы
    // с диска). persistChanges = false — write отключён, чтобы не
    // плодить файлы в tempDir.
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    FilePickerProvider.reset();
    try {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    } catch (e) {
      debugPrint('tearDown: tempDir cleanup failed: $e');
    }
  });

  Future<BuildContext> pumpAndGetContext(WidgetTester tester) async {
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
    return ctx;
  }

  Future<List<int>> zipBytes(SheetPayload payload) =>
      ZipCsvWriter().write(payload);

  /// Гасит активный SnackBar: иначе на teardown остаётся pending Timer
  /// и `flutter_test` падает с «A Timer is still pending».
  Future<void> drainSnackBarTimers(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }

  testWidgets('отмена FilePicker → никаких диалогов', (tester) async {
    FilePickerProvider.pickFile = ({
      String? dialogTitle,
      FileType type = FileType.any,
      List<String>? allowedExtensions,
    }) async =>
        null;

    final ctx = await pumpAndGetContext(tester);
    // ignore: unawaited_futures
    importDataFromFile(context: ctx, store: store);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets(
      'файл больше лимита → SnackBar «слишком большой», импорт не применён',
      (tester) async {
    // Разреженный файл: truncate не пишет 50 МБ на диск.
    final big = File('${tempDir.path}/big.zip');
    // Реальный I/O — только внутри runAsync: fake-async его не крутит.
    await tester.runAsync(() async {
      final raf = await big.open(mode: FileMode.write);
      await raf.truncate(kMaxImportFileSizeBytes + 1);
      await raf.close();
    });

    final before = store.categories.length;
    final ctx = await pumpAndGetContext(tester);

    await tester.runAsync(() async {
      await importDataFromPath(
        context: ctx,
        store: store,
        path: big.path,
      );
    });
    await tester.pumpAndSettle();

    expect(find.textContaining('слишком большой'), findsOneWidget);
    expect(find.textContaining('Данные не изменены'), findsOneWidget);
    // До preview/apply дело не дошло — диалогов нет, store не тронут.
    expect(find.byType(AlertDialog), findsNothing);
    expect(store.categories.length, before);

    await drainSnackBarTimers(tester);
  });

  testWidgets('валидационные ошибки → диалог ошибок, store не тронут',
      (tester) async {
    // Реальный importer: preview → errors → диалог. Файлового I/O нет
    // (bytes в памяти, apply не вызывается).
    final bytes = await zipBytes(SheetPayload(sections: {
      'categories': [
        {'id': '0', 'name': '', 'cardio': 'false'},
      ],
    }));

    final ctx = await pumpAndGetContext(tester);
    // ignore: unawaited_futures
    importDataFromBytes(
      context: ctx,
      store: store,
      bytes: bytes,
      fileName: 'test.zip',
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Ошибки валидации'), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);
    expect(store.categories.any((c) => c.name == ''), isFalse);
  });

  testWidgets('P2-1 E: cardio + sets="abc" → диалог ошибок с номером '
      'строки (не preview, не глобальный SnackBar)', (tester) async {
    // Реальный importer: workouts с кардио-упражнением и нечисловым
    // `sets`. До фикса `SheetParseException` вылетал из `validateRows`
    // в `runZonedGuarded` → красный SnackBar вместо диалога.
    final cardioCat = await store.addCategory(
      CategoryEntry(id: 0, name: 'Кардио', cardio: 1),
    );
    final cardioEx = await store.addExercise(
      ExerciseEntry(id: 0, name: 'Бег', categoryId: cardioCat),
    );
    final bytes = await zipBytes(SheetPayload(sections: {
      'workouts': [
        {
          'id': '0',
          'date': '29.10.2026',
          'exercise_id': cardioEx.toString(),
          'exercise': 'Бег',
          'category': 'Кардио',
          'sets': 'abc',
          'reps': '10',
          'weight': '0',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'calories': '0',
          'is_extra': 'false',
          'is_exec': 'false',
          'order': '1',
          'comment': '',
          'profile': store.currentProfile!.name,
        },
      ],
    }));

    final ctx = await pumpAndGetContext(tester);
    // ignore: unawaited_futures
    importDataFromBytes(
      context: ctx,
      store: store,
      bytes: bytes,
      fileName: 'test.zip',
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Ошибки валидации'), findsOneWidget);
    expect(find.text('workouts'), findsOneWidget);
    expect(find.textContaining('Строка 2'), findsOneWidget);
    expect(find.textContaining('sets'), findsOneWidget);
    // Apply недоступен, preview не показан.
    expect(find.text('Импортировать'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('preview показан → «Отмена» → store не изменён',
      (tester) async {
    final bytes = await zipBytes(SheetPayload(sections: {
      'categories': [
        {'id': '0', 'name': 'Test', 'cardio': 'false'},
      ],
    }));
    final before = store.categories.length;

    final ctx = await pumpAndGetContext(tester);
    // ignore: unawaited_futures
    importDataFromBytes(
      context: ctx,
      store: store,
      bytes: bytes,
      fileName: 'test.zip',
    );
    await tester.pumpAndSettle();

    expect(find.text('Импорт данных'), findsOneWidget);
    expect(find.text('Импортировать'), findsOneWidget);
    expect(find.textContaining('Без удаления'), findsOneWidget);
    expect(find.textContaining('С удалением'), findsOneWidget);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();

    expect(store.categories.length, before);
  });

  testWidgets('успех: «Импортировать» → apply + диалог завершения',
      (tester) async {
    // Fake importer: preview/success без файлового I/O. Реальное
    // применение + запись на диск покрыты в
    // `data_importer_apply_test.dart` и `exchange_round_trip_test.dart`.
    final fake = _FakeImporter(
      store: store,
      registry: SheetRegistry.standard(),
      previewResult: ImportPreview.ready(
        withDelete: const ImportCounts(added: 1),
        withoutDelete: const ImportCounts(added: 1),
      ),
      applyResult: ImportResult.success(added: 1, updated: 0, deleted: 0),
    );

    final ctx = await pumpAndGetContext(tester);
    // ignore: unawaited_futures
    importDataFromBytes(
      context: ctx,
      store: store,
      bytes: [0x50, 0x4B, 0x03, 0x04], // любая валидная ZIP-сигнатура
      fileName: 'test.zip',
      importer: fake,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Импортировать'));
    await tester.pumpAndSettle();

    expect(find.text('Импорт завершён'), findsOneWidget);
    expect(find.textContaining('Добавлено: 1'), findsOneWidget);
  });

  testWidgets('checkbox on → decision.deleteMissing=true',
      (tester) async {
    // Проверяем, что чекбокс variant C пробрасывается в applyImport.
    // Fake importer запоминает переданный deleteMissing.
    final fake = _RecordingFakeImporter(
      store: store,
      registry: SheetRegistry.standard(),
      previewResult: ImportPreview.ready(
        withDelete: const ImportCounts(added: 1, deleted: 1),
        withoutDelete: const ImportCounts(added: 1),
        deletions: const [
          DeletionItem(
            sectionName: 'workouts',
            id: 1,
            label: 'id=1, 2026-10-29, Жим',
          ),
        ],
      ),
    );

    final ctx = await pumpAndGetContext(tester);
    // ignore: unawaited_futures
    importDataFromBytes(
      context: ctx,
      store: store,
      bytes: [0x50, 0x4B, 0x03, 0x04],
      fileName: 'test.zip',
      importer: fake,
    );
    await tester.pumpAndSettle();

    expect(find.byType(CheckboxListTile), findsOneWidget);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Импортировать'));
    await tester.pumpAndSettle();

    expect(fake.lastDeleteMissing, isTrue);
    expect(find.text('Импорт завершён'), findsOneWidget);
    expect(find.textContaining('Удалено: 1'), findsOneWidget);
  });

  testWidgets('неизвестный формат ZIP → SnackBar, БД не тронута',
      (tester) async {
    // Файл с неверной сигнатурой ZIP.
    // Запись — реальный I/O: в testWidgets его нужно выполнять внутри
    // runAsync, иначе Future никогда не завершится (fake-async).
    final badZip = File('${tempDir.path}/bad.zip');
    await tester.runAsync(() async {
      await badZip.writeAsString('not a zip file');
    });

    final before = store.categories.length;
    final ctx = await pumpAndGetContext(tester);

    await tester.runAsync(() async {
      await importDataFromPath(
        context: ctx,
        store: store,
        path: badZip.path,
      );
    });
    await tester.pumpAndSettle();

    expect(find.textContaining('Не удалось открыть ZIP-архив'), findsOneWidget);
    expect(find.textContaining('Данные не изменены'), findsOneWidget);
    expect(store.categories.length, before);

    await drainSnackBarTimers(tester);
  });

  testWidgets('нечитаемый путь → SnackBar, БД не тронута', (tester) async {
    // Путь к несуществующему файлу.
    final missingPath = '${tempDir.path}/does_not_exist.zip';

    final before = store.categories.length;
    final ctx = await pumpAndGetContext(tester);

    await tester.runAsync(() async {
      try {
        await importDataFromPath(
          context: ctx,
          store: store,
          path: missingPath,
        );
      } catch (e) {
        // Ожидается RepositoryIoException.
      }
    });
    await tester.pumpAndSettle();

    expect(find.textContaining('Не удалось прочитать'), findsOneWidget);
    expect(find.textContaining('Данные не изменены'), findsOneWidget);
    expect(store.categories.length, before);

    await drainSnackBarTimers(tester);
  });
}

/// Вариант `_FakeImporter`, запоминающий `deleteMissing` — для
/// проверки, что чекбокс variant C пробрасывается в `applyImport`.
class _RecordingFakeImporter extends _FakeImporter {
  bool? lastDeleteMissing;

  _RecordingFakeImporter({
    required super.store,
    required super.registry,
    required super.previewResult,
  }) : super(
          applyResult: ImportResult.success(
            added: 1,
            updated: 0,
            deleted: 1,
          ),
        );

  @override
  Future<ImportResult> applyImport(
    List<int> bytes,
    ExportFormat format, {
    required bool deleteMissing,
  }) async {
    lastDeleteMissing = deleteMissing;
    return super.applyImport(
      bytes,
      format,
      deleteMissing: deleteMissing,
    );
  }
}