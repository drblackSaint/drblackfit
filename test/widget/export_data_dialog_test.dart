import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/dialogs/export_data_dialog.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/exchange/data_exporter.dart';
import 'package:drblackfit/utils/exchange/exchange_sharing.dart';
import 'package:drblackfit/utils/exchange/export_format.dart';
import 'package:drblackfit/utils/exchange/payload_writer.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/sheet_registry.dart';

class _NullWriter implements PayloadWriter {
  @override
  Future<List<int>> write(SheetPayload payload) async => [1, 2, 3];
}

class _ThrowingWriter implements PayloadWriter {
  @override
  Future<List<int>> write(SheetPayload payload) async {
    throw StateError('boom');
  }
}

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_exp_ui_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
    ExchangeSharing.shareProvider =
        (_) async => ShareResult('', ShareResultStatus.success);
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    ExchangeSharing.reset();
    try {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    } catch (e) {
      // На Windows handle может держаться дольше — не валим тест.
      debugPrint('tearDown: tempDir cleanup failed: $e');
    }
  });

  Future<void> openDialog(
    WidgetTester tester, {
    required DataExporter exporter,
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

    // Не await — диалог открывается, future завершится после закрытия.
    // ignore: unawaited_futures
    showExportDataDialog(
      context: ctx,
      store: store,
      exporter: exporter,
    );
    await tester.pumpAndSettle();
  }

  DataExporter recorderExporter(List<ExportFormat> formats) => DataExporter(
        registry: SheetRegistry.standard(),
        writerFactory: (f) {
          formats.add(f);
          return _NullWriter();
        },
      );

  /// Гасит активный SnackBar: иначе на teardown остаётся pending Timer
  /// и `flutter_test` падает с «A Timer is still pending».
  Future<void> drainSnackBarTimers(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }

  testWidgets('открывается с counts, dropdown и кнопками', (tester) async {
    await openDialog(tester, exporter: recorderExporter([]));

    expect(find.text('Экспорт данных'), findsOneWidget);
    expect(find.textContaining('Тренировок: 0'), findsOneWidget);
    expect(find.textContaining('Измерений: 0'), findsOneWidget);
    expect(find.textContaining('Тренировочных дней: 0'), findsOneWidget);
    expect(find.text('Поделиться'), findsOneWidget);
    expect(find.text('Отмена'), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<ExportFormat>),
        findsOneWidget);
  });

  testWidgets('«Отмена» → диалог закрыт, exporter не вызван', (tester) async {
    final calls = <ExportFormat>[];
    await openDialog(tester, exporter: recorderExporter(calls));

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();

    expect(find.text('Экспорт данных'), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('«Поделиться» → exporter + share, диалог закрыт',
      (tester) async {
    final calls = <ExportFormat>[];
    ShareParams? captured;
    ExchangeSharing.shareProvider = (params) async {
      captured = params;
      return ShareResult('', ShareResultStatus.success);
    };

    await openDialog(tester, exporter: recorderExporter(calls));

    await tester.tap(find.text('Поделиться'));
    await tester.pumpAndSettle();

    expect(calls, [ExportFormat.xlsx]);
    expect(captured, isNotNull);
    expect(find.text('Экспорт данных'), findsNothing);

    await drainSnackBarTimers(tester);
  });

  testWidgets('shared → SnackBar «Экспорт готов»', (tester) async {
    ExchangeSharing.shareProvider =
        (_) async => ShareResult('', ShareResultStatus.success);
    await openDialog(tester, exporter: recorderExporter([]));

    await tester.tap(find.text('Поделиться'));
    await tester.pumpAndSettle();

    expect(find.text('Экспорт готов'), findsOneWidget);
    expect(find.text('Экспорт данных'), findsNothing);

    await drainSnackBarTimers(tester);
  });

  testWidgets('dismissed → SnackBar «Экспорт отменён»', (tester) async {
    ExchangeSharing.shareProvider =
        (_) async => ShareResult('', ShareResultStatus.dismissed);
    await openDialog(tester, exporter: recorderExporter([]));

    await tester.tap(find.text('Поделиться'));
    await tester.pumpAndSettle();

    expect(find.text('Экспорт отменён'), findsOneWidget);
    expect(find.text('Экспорт данных'), findsNothing);

    await drainSnackBarTimers(tester);
  });

  testWidgets('unavailable (Windows ≥ 10 1809) → «Экспорт готов», '
      'не «Экспорт отменён» (регресс)', (tester) async {
    ExchangeSharing.shareProvider =
        (_) async => ShareResult('', ShareResultStatus.unavailable);
    await openDialog(tester, exporter: recorderExporter([]));

    await tester.tap(find.text('Поделиться'));
    await tester.pumpAndSettle();

    expect(find.text('Экспорт готов'), findsOneWidget);
    expect(find.text('Экспорт отменён'), findsNothing);

    await drainSnackBarTimers(tester);
  });

  group('ExchangeSharing.shareBytes — классификация', () {
    Future<ShareOutcomeResult> share() => ExchangeSharing.shareBytes(
          bytes: const [1, 2, 3],
          fileName: 'data.zip',
          text: 'text',
        );

    test('success → shared', () async {
      ExchangeSharing.shareProvider =
          (_) async => ShareResult('', ShareResultStatus.success);
      expect((await share()).outcome, ShareOutcome.shared);
    });

    test('unavailable → shared (регресс: на master dismissed)', () async {
      ExchangeSharing.shareProvider =
          (_) async => ShareResult('', ShareResultStatus.unavailable);
      expect((await share()).outcome, ShareOutcome.shared);
    });

    test('dismissed → dismissed', () async {
      ExchangeSharing.shareProvider =
          (_) async => ShareResult('', ShareResultStatus.dismissed);
      expect((await share()).outcome, ShareOutcome.dismissed);
    });

    test('исключение → failed с error', () async {
      ExchangeSharing.shareProvider = (_) async => throw StateError('boom');
      final result = await share();
      expect(result.outcome, ShareOutcome.failed);
      expect(result.error, isNotNull);
    });
  });

  testWidgets('dropDown → zipCsv → exporter получает zipCsv',
      (tester) async {
    final calls = <ExportFormat>[];
    await openDialog(tester, exporter: recorderExporter(calls));

    // Открыть dropdown, выбрать ZIP с CSV.
    await tester.tap(find.text('XLSX (Excel)').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ZIP с CSV').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Поделиться'));
    await tester.pumpAndSettle();

    expect(calls, [ExportFormat.zipCsv]);

    await drainSnackBarTimers(tester);
  });

  testWidgets('ошибка writer → баннер, диалог не закрыт', (tester) async {
    await openDialog(
      tester,
      exporter: DataExporter(
        registry: SheetRegistry.standard(),
        writerFactory: (_) => _ThrowingWriter(),
      ),
    );

    await tester.tap(find.text('Поделиться'));
    await tester.pumpAndSettle();

    expect(find.text('Экспорт данных'), findsOneWidget);
    expect(find.textContaining('Не удалось собрать файл'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ошибка share → баннер', (tester) async {
    ExchangeSharing.shareProvider = (_) async {
      throw StateError('share failed');
    };
    await openDialog(tester, exporter: recorderExporter([]));

    await tester.tap(find.text('Поделиться'));
    // Серия коротких pump вместо pumpAndSettle — если что-то зависнет,
    // тест упадёт быстро и с понятным логом, а не с 10-секундным
    // таймаутом.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (find.textContaining('Не удалось поделиться').evaluate().isNotEmpty) {
        break;
      }
    }

    expect(find.text('Экспорт данных'), findsOneWidget);
    expect(find.textContaining('Не удалось поделиться'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      '«Поделиться» → ShareParams содержит fileNameOverrides с .xlsx',
      (tester) async {
    ShareParams? captured;
    ExchangeSharing.shareProvider = (params) async {
      captured = params;
      return ShareResult('', ShareResultStatus.success);
    };

    await openDialog(tester, exporter: recorderExporter([]));
    await tester.tap(find.text('Поделиться'));
    await tester.pumpAndSettle();

    expect(captured, isNotNull);
    expect(captured!.fileNameOverrides, isNotNull);
    expect(captured!.fileNameOverrides!.single, endsWith('.xlsx'));
    expect(
      captured!.files!.single.mimeType,
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );

    await drainSnackBarTimers(tester);
  });

  testWidgets(
      '«Поделиться» → fileNameOverrides с .zip при выборе ZIP с CSV',
      (tester) async {
    ShareParams? captured;
    ExchangeSharing.shareProvider = (params) async {
      captured = params;
      return ShareResult('', ShareResultStatus.success);
    };

    await openDialog(tester, exporter: recorderExporter([]));
    await tester.tap(find.text('XLSX (Excel)').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ZIP с CSV').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Поделиться'));
    await tester.pumpAndSettle();

    expect(captured!.fileNameOverrides!.single, endsWith('.zip'));
    expect(captured!.files!.single.mimeType, 'application/zip');

    await drainSnackBarTimers(tester);
  });

  group('предупреждение о неразрешённом карантине', () {
    setUp(() async {
      await File('${tempDir.path}/workouts.json')
          .writeAsBytes([0x5B, 0x7B, 0xFF, 0xFE, 0x7D, 0x5D]);
      store = await AppDataStore.createForTesting();
      expect(store.hasAnyUnresolvedQuarantine, isTrue);
    });

    testWidgets('показывает неблокирующее предупреждение, кнопка активна',
        (tester) async {
      await openDialog(tester, exporter: recorderExporter([]));

      expect(
        find.textContaining('Внимание: есть неразрешённый карантин. Экспорт '
            'содержит только текущие данные приложения и не заменяет '
            'восстановление повреждённых файлов.'),
        findsOneWidget,
      );
      expect(find.text('Поделиться'), findsOneWidget);
      expect(find.textContaining('Тренировок: 0'), findsOneWidget);
    });
  });

  testWidgets('без карантина предупреждения нет', (tester) async {
    await openDialog(tester, exporter: recorderExporter([]));

    expect(find.textContaining('неразрешённый карантин'), findsNothing);
  });
}