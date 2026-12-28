import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/day_category_entry.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/measurement_category_entry.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/dialogs/corruption_dialog.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/theme/app_themes.dart';
import 'package:drblackfit/utils/corruption_recovery.dart';
import 'package:drblackfit/utils/exchange/exchange_sharing.dart';
import 'package:drblackfit/widgets/corruption_banner.dart';

/// Widget-тесты 5.2 — только **отображение** и открытие поддиалогов.
///
/// File I/O (`writeAsString`, `refreshCorruptionInfo`, `deleteCorruptFile`)
/// **нельзя** делать в `testWidgets`: fake-async не продвигает реальный
/// I/O, `await` висит до таймаута (см. `08-testing.md`).
///
/// Действия, меняющие ФС (delete, dismiss), покрыты unit-тестами:
///  * `deleteCorruptFile` / `dismissQuarantine` — `data_manager_test`,
///    `app_data_store_test`;
///  * `ExchangeSharing.shareBytes` — `export_data_dialog_test`-паттерн.
/// Исключение — «Выгрузить как есть» в `RecoveryPreviewDialog`: чтение
/// файла подменяется `recoveryPreviewFileReader`, исход share —
/// `ExchangeSharing.shareProvider`; реального I/O в тесте нет.
/// Здесь — открытие подтверждений («Удалить», «Разрешить»):
/// это не I/O, `showDialog` — in-memory. Вызов `dismissQuarantine`
/// проверяется через `_DismissSpyStore` — без записи на диск.
void main() {
  late Directory tempDir;

  setUp(() async {
    DataManager.persistChanges = false;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_cd_');
    DataManager.directoryProvider = () async => tempDir;
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Widget wrap(AppDataStore store, Widget child) =>
      ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(body: child),
        ),
      );

  Widget openButton(AppDataStore store) => Builder(
        builder: (context) => TextButton(
          onPressed: () =>
              showCorruptionDialog(context: context, store: store),
          child: const Text('open'),
        ),
      );

  group('пустое состояние', () {
    late AppDataStore store;

    setUp(() async {
      store = await AppDataStore.createForTesting();
    });

    testWidgets('без карантинов: «Карантинов нет», «Очистить все» '
        'не показывается', (tester) async {
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Повреждённые файлы'), findsOneWidget);
      expect(find.text('Карантинов нет.'), findsOneWidget);
      expect(find.text('Очистить все…'), findsNothing);
    });
  });

  group('main-карантин workouts', () {
    late AppDataStore store;

    setUp(() async {
      await File(
        '${tempDir.path}/workouts.corrupt-2026-01-01T10-00-00.json',
      ).writeAsString('[]');
      store = await AppDataStore.createForTesting();
    });

    testWidgets('имя файла, размер, кнопки «Выгрузить»/«Удалить»',
        (tester) async {
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('workouts.json'), findsOneWidget);
      expect(
        find.textContaining('workouts.corrupt-'),
        findsOneWidget,
      );
      expect(find.text('Выгрузить'), findsOneWidget);
      expect(find.text('Удалить'), findsOneWidget);
      expect(find.text('Очистить все…'), findsOneWidget);
    });

    testWidgets('«Удалить» → открывается диалог подтверждения '
        '(файл не трогаем)', (tester) async {
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      expect(find.text('Удалить файл карантина?'), findsOneWidget);
      expect(find.textContaining('будет убран'),
          findsOneWidget);
      // Отменяем — без I/O.
      await tester.tap(find.widgetWithText(TextButton, 'Отмена').last);
      await tester.pumpAndSettle();
      expect(find.text('Удалить файл карантина?'), findsNothing);
    });
  });

  group('reference-таблица profiles', () {
    late AppDataStore store;

    setUp(() async {
      await File(
        '${tempDir.path}/profiles.corrupt-2026-01-01T10-00-00.json',
      ).writeAsString('[]');
      store = await AppDataStore.createForTesting();
    });

    testWidgets('помечена как справочник, «Автовосстановление недоступно»',
        (tester) async {
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('profiles.json'), findsOneWidget);
      expect(find.text('(справочник, FK)'), findsOneWidget);
      expect(
        find.textContaining('Автовосстановление недоступно'),
        findsOneWidget,
      );
    });
  });

  group('pending-блок', () {
    late AppDataStore store;

    setUp(() async {
      // Битый main + pending.
      await File('${tempDir.path}/workouts.json').writeAsString('not json');
      await File('${tempDir.path}/workouts.json.recovery-pending.json')
          .writeAsString(
        '[{"id":1,"profileId":1,"date":"2026-11-04","exerciseId":1,'
        '"sets":3,"reps":10,"weight":50.0,"calories":0.0,'
        '"isExtra":false,"isExec":false,"order":1,'
        '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]',
      );
      store = await AppDataStore.createForTesting();
    });

    testWidgets('показывает блок pending и кнопку «Разрешить»',
        (tester) async {
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('несохранённые изменения после повреждения'),
        findsOneWidget,
      );
      expect(find.text('Разрешить'), findsOneWidget);
    });
  });

  group('pending-corrupt', () {
    late AppDataStore store;

    setUp(() async {
      // Битый pending + битый main → оба в карантине; pending-corrupt
      // в отдельной строке.
      await File('${tempDir.path}/workouts.json').writeAsString('not json');
      await File('${tempDir.path}/workouts.json.recovery-pending.json')
          .writeAsString('also not json');
      store = await AppDataStore.createForTesting();
    });

    testWidgets('pending-corrupt помечен «pending потерян»',
        (tester) async {
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('pending потерян'),
        findsOneWidget,
      );
    });
  });

  group('CorruptionBanner', () {
    late AppDataStore store;

    setUp(() async {
      store = await AppDataStore.createForTesting();
    });

    testWidgets('плюрализация: 1 файл', (tester) async {
      await tester.pumpWidget(wrap(
        store,
        const CorruptionBanner(count: 1, onTap: _noop),
      ));
      expect(find.textContaining('1 файл повреждён'), findsOneWidget);
    });

    testWidgets('плюрализация: N файлов', (tester) async {
      await tester.pumpWidget(wrap(
        store,
        const CorruptionBanner(count: 3, onTap: _noop),
      ));
      expect(find.textContaining('3 файлов повреждено'), findsOneWidget);
    });

    testWidgets('плюрализация: 11 файлов — как в текущем коде',
        (tester) async {
      await tester.pumpWidget(wrap(
        store,
        const CorruptionBanner(count: 11, onTap: _noop),
      ));
      expect(find.textContaining('11 файлов повреждено'), findsOneWidget);
    });

    testWidgets('count = 0 + hasPending → текст про несохранённые '
        'изменения', (tester) async {
      await tester.pumpWidget(wrap(
        store,
        const CorruptionBanner(count: 0, hasPending: true, onTap: _noop),
      ));
      expect(
        find.textContaining('Есть несохранённые изменения (pending)'),
        findsOneWidget,
      );
      expect(find.textContaining('повреждённые файлы'), findsNothing);
    });

    testWidgets('count = 0, hasPending = false — fallback-текст',
        (tester) async {
      await tester.pumpWidget(wrap(
        store,
        const CorruptionBanner(count: 0, onTap: _noop),
      ));
      expect(find.textContaining('Есть повреждённые файлы'), findsOneWidget);
    });

    testWidgets('tap вызывает onTap, крестика нет', (tester) async {
      var taps = 0;
      await tester.pumpWidget(wrap(
        store,
        CorruptionBanner(count: 1, onTap: () => taps++),
      ));

      await tester.tap(find.byType(CorruptionBanner));
      expect(taps, 1);
      // Non-dismissible: ни `IconButton`, ни `close`-иконки.
      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.byType(IconButton), findsNothing);
    });
  });

  group('RecoveryPreviewDialog', () {
    late AppDataStore store;

    setUp(() async {
      store = await AppDataStore.createForTesting();
    });

    tearDown(() {
      ExchangeSharing.reset();
      recoveryPreviewFileReader = (file) => file.readAsBytes();
    });

    RecoveryAttempt<dynamic> sampleAttempt({
      int totalFound = 3,
      int skipped = 1,
      String strategy = 'trim-tail',
    }) =>
        RecoveryAttempt<dynamic>(
          success: true,
          recovered: const [{'id': 1}],
          totalFound: totalFound,
          skipped: skipped,
          strategy: strategy,
        );

    Widget openPreview(
      AppDataStore store,
      RecoveryAttempt<dynamic> attempt,
    ) =>
        ChangeNotifierProvider<AppDataStore>.value(
          value: store,
          child: MaterialApp(
            theme: buildLightTheme(),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showRecoveryPreview(
                    context: context,
                    store: store,
                    corruptFile: CorruptFile(
                      file: File('${tempDir.path}/workouts.corrupt-x.json'),
                      baseName: 'workouts',
                      timestamp: DateTime(2026, 1, 1),
                      sizeBytes: 10,
                      isPendingCorrupt: false,
                    ),
                    attempt: attempt,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );

    testWidgets('показывает стратегию, «M из N», «пропущено»',
        (tester) async {
      await tester.pumpWidget(
        openPreview(store, sampleAttempt()),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(
        find.text('Восстановление из карантина'),
        findsOneWidget,
      );
      expect(
        find.text('Стратегия: «обрезан хвост»'),
        findsOneWidget,
      );
      expect(find.text('Восстановлено: 1 из 3'), findsOneWidget);
      expect(find.text('Не удалось прочитать: 1 запись'),
          findsOneWidget);
      expect(find.text('Применить'), findsOneWidget);
      expect(find.text('Выгрузить как есть'), findsOneWidget);
      expect(find.text('Отмена'), findsOneWidget);
    });

    testWidgets('«Отмена» → pop(null)', (tester) async {
      bool? result = true;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppDataStore>.value(
          value: store,
          child: MaterialApp(
            theme: buildLightTheme(),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showRecoveryPreview(
                      context: context,
                      store: store,
                      corruptFile: CorruptFile(
                        file: File(
                            '${tempDir.path}/workouts.corrupt-x.json'),
                        baseName: 'workouts',
                        timestamp: DateTime(2026, 1, 1),
                        sizeBytes: 10,
                        isPendingCorrupt: false,
                      ),
                      attempt: sampleAttempt(),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();

      expect(result, isNull);
    });

    testWidgets('«Применить» → pop(true), без I/O',
        (tester) async {
      bool? result;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppDataStore>.value(
          value: store,
          child: MaterialApp(
            theme: buildLightTheme(),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showRecoveryPreview(
                      context: context,
                      store: store,
                      corruptFile: CorruptFile(
                        file: File(
                            '${tempDir.path}/workouts.corrupt-x.json'),
                        baseName: 'workouts',
                        timestamp: DateTime(2026, 1, 1),
                        sizeBytes: 10,
                        isPendingCorrupt: false,
                      ),
                      attempt: sampleAttempt(),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Применить'));
      await tester.pumpAndSettle();

      expect(result, isTrue);
    });

    testWidgets('«Выгрузить как есть»: share вернул failed → баннер в диалоге',
        (tester) async {
      // `shareBytes` не бросает: исход приходит в `ShareOutcomeResult`.
      // Раньше он игнорировался, и падение share было тишиной.
      // Чтение файла подменяем: в fake-async реальный `readAsBytes`
      // не завершается (и оставляет занятый файл до teardown).
      //
      // Ошибка показывается баннером внутри диалога, а не SnackBar'ом:
      // `SnackBar` рисуется `Scaffold`-ом под маршрутом диалога и не
      // виден, пока диалог открыт.
      recoveryPreviewFileReader = (_) async => const [1, 2, 3];
      ExchangeSharing.shareProvider = (_) async =>
          throw StateError('share недоступен');

      await tester.pumpWidget(openPreview(store, sampleAttempt()));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Выгрузить как есть'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Не удалось поделиться файлом'),
        findsOneWidget,
      );
      // Диалог остаётся открытым — выгрузка не закрывает preview,
      // а баннер виден в нём же.
      expect(find.text('Восстановление из карантина'), findsOneWidget);
    });
  });

  group('кнопка «Восстановить» — leaf (workouts)', () {
    late AppDataStore store;

    setUp(() async {
      await File(
        '${tempDir.path}/workouts.corrupt-2026-01-01T10-00-00.json',
      ).writeAsString('[]');
      store = await AppDataStore.createForTesting();
    });

    testWidgets('видна', (tester) async {
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Восстановить'), findsOneWidget);
    });
  });

  group('кнопка «Восстановить» — reference (profiles)', () {
    late AppDataStore store;

    setUp(() async {
      await File(
        '${tempDir.path}/profiles.corrupt-2026-01-01T10-00-00.json',
      ).writeAsString('[]');
      store = await AppDataStore.createForTesting();
    });

    testWidgets('не видна', (tester) async {
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Восстановить'), findsNothing);
    });
  });

  group('подтверждение перед «Разрешить»', () {
    late _DismissSpyStore store;

    setUp(() {
      store = _DismissSpyStore([
        const CorruptionInfo(
          base: 'workouts',
          corruptFiles: [],
          hasPending: true,
          wasQuarantined: true,
          isReferenceTable: false,
        ),
      ]);
    });

    Future<void> openDialogAndTapDismiss(WidgetTester tester) async {
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Разрешить'));
      await tester.pumpAndSettle();
    }

    testWidgets('«Разрешить» открывает подтверждение '
        '(barrierDismissible: false)', (tester) async {
      await openDialogAndTapDismiss(tester);

      expect(
        find.text('Отклонить несохранённые изменения?'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Pending для workouts.json'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextButton, 'Отмена'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextButton, 'Отклонить'),
        findsOneWidget,
      );

      // Подтверждение — верхний диалог, его барьер не закрывает окно
      // тапом мимо. `DialogRoute` с ненулевым barrierColor строит
      // `AnimatedModalBarrier` (не `ModalBarrier`).
      final barriers = tester.widgetList<AnimatedModalBarrier>(
        find.byType(AnimatedModalBarrier),
      );
      expect(
        barriers.any((b) => b.dismissible == false),
        isTrue,
        reason: 'у подтверждения barrierDismissible должен быть false',
      );

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(
        find.text('Отклонить несохранённые изменения?'),
        findsOneWidget,
        reason: 'тап мимо окна не должен закрывать подтверждение',
      );
      expect(store.dismissCalls, isEmpty);
    });

    testWidgets('«Отмена» не вызывает dismissQuarantine', (tester) async {
      await openDialogAndTapDismiss(tester);

      await tester.tap(find.widgetWithText(TextButton, 'Отмена'));
      await tester.pumpAndSettle();

      expect(
        find.text('Отклонить несохранённые изменения?'),
        findsNothing,
      );
      // Родительский диалог остался открытым, dismiss не выполнялся.
      expect(find.text('Повреждённые файлы'), findsOneWidget);
      expect(store.dismissCalls, isEmpty);
      expect(
        find.textContaining('несохранённые изменения после повреждения'),
        findsOneWidget,
      );
    });

    testWidgets('«Отклонить» вызывает dismissQuarantine ровно один раз',
        (tester) async {
      await openDialogAndTapDismiss(tester);

      await tester.tap(find.widgetWithText(TextButton, 'Отклонить'));
      await tester.pumpAndSettle();

      expect(store.dismissCalls, ['workouts']);
      expect(store.dismissCalls, hasLength(1));
    });
  });

  // P1-2 § 3.3 п. 9: текст подтверждения «Удалить» зависит от случая.
  group('подтверждение «Удалить» — leaf/reference/pending', () {
    CorruptFile fileFor(String base) => CorruptFile(
          file: File(
            '${tempDir.path}/$base.corrupt-2026-01-01T10-00-00.json',
          ),
          baseName: base,
          timestamp: DateTime(2026, 1, 1, 10),
          sizeBytes: 2,
          isPendingCorrupt: false,
        );

    CorruptionInfo infoFor(
      String base, {
      required bool isReferenceTable,
      bool hasPending = false,
      bool mainQuarantined = true,
    }) =>
        CorruptionInfo(
          base: base,
          corruptFiles: [fileFor(base)],
          hasPending: hasPending,
          wasQuarantined: true,
          isReferenceTable: isReferenceTable,
          mainQuarantined: mainQuarantined,
        );

    Future<_DismissSpyStore> openDelete(
      WidgetTester tester,
      CorruptionInfo info,
    ) async {
      final store = _DismissSpyStore([info]);
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      return store;
    }

    testWidgets('leaf, последняя main-копия → main заменён текущими '
        'данными, без обещания «Данные не пропадут»', (tester) async {
      final store = await openDelete(
        tester,
        infoFor('workouts', isReferenceTable: false),
      );

      expect(
        find.textContaining('Основной файл будет заменён текущими данными '
            'приложения (возможно, пустым списком)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Если основного файла нет, он будет создан из '
            'этих данных'),
        findsOneWidget,
      );
      expect(
        find.textContaining('останутся в снимке `pre-dismiss-*` и в '
            '`.resolved-*`'),
        findsOneWidget,
      );
      expect(find.textContaining('Данные не пропадут'), findsNothing);

      await tester.tap(find.widgetWithText(TextButton, 'Отмена').last);
      await tester.pumpAndSettle();
      expect(store.deleteCalls, isEmpty);
    });

    testWidgets('reference active → карантин останется, последняя копия '
        'защищена', (tester) async {
      final store = await openDelete(
        tester,
        infoFor('profiles', isReferenceTable: true),
      );

      expect(
        find.textContaining('Карантин справочника активен: последняя копия '
            'не удаляется'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Выгрузите её и восстановите данные вручную '
            'или из резервной копии'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Заменить основной файл…'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Отмена').last);
      await tester.pumpAndSettle();
      expect(store.deleteCalls, isEmpty);
    });

    testWidgets('reference inactive → копия переносится в .resolved-*, '
        'основной файл не изменится', (tester) async {
      final info = CorruptionInfo(
        base: 'profiles',
        corruptFiles: [fileFor('profiles')],
        hasPending: false,
        wasQuarantined: false,
        isReferenceTable: true,
        mainQuarantined: false,
      );
      final store = await openDelete(tester, info);

      expect(
        find.textContaining('Копия будет перенесена в `.resolved-*` '
            '(не удалена); основной файл не изменится.'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Отмена').last);
      await tester.pumpAndSettle();
      expect(store.deleteCalls, isEmpty);
    });

    testWidgets('pending-corrupt → снимок, pending не меняется', (tester) async {
      final pendingCopy = CorruptFile(
        file: File(
          '${tempDir.path}/workouts.recovery-pending.corrupt-2026-01-01T10-00-00.json',
        ),
        baseName: 'workouts.recovery-pending',
        timestamp: DateTime(2026, 1, 1, 10),
        sizeBytes: 2,
        isPendingCorrupt: true,
      );
      final info = CorruptionInfo(
        base: 'workouts',
        corruptFiles: [fileFor('workouts'), pendingCopy],
        hasPending: true,
        wasQuarantined: true,
        isReferenceTable: false,
        mainQuarantined: true,
      );
      final store = _DismissSpyStore([info]);
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      // Две строки: main-копия и pending-corrupt. «Удалить» — вторая.
      await tester.tap(find.text('Удалить').last);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Перед удалением будет создан снимок '
            '`pre-dismiss-*`; активный pending-файл не изменится.'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Отмена').last);
      await tester.pumpAndSettle();
      expect(store.deleteCalls, isEmpty);
    });

    testWidgets('не последняя main-копия → снимок, другая копия останется',
        (tester) async {
      final info = CorruptionInfo(
        base: 'workouts',
        corruptFiles: [
          fileFor('workouts'),
          CorruptFile(
            file: File(
              '${tempDir.path}/workouts.corrupt-2026-01-02T10-00-00.json',
            ),
            baseName: 'workouts',
            timestamp: DateTime(2026, 1, 2, 10),
            sizeBytes: 2,
            isPendingCorrupt: false,
          ),
        ],
        hasPending: false,
        wasQuarantined: true,
        isReferenceTable: false,
        mainQuarantined: true,
      );
      final store = _DismissSpyStore([info]);
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      // Две main-копии → две кнопки «Удалить»; берём первую.
      await tester.tap(find.text('Удалить').first);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Перед удалением будет создан снимок '
            '`pre-dismiss-*`; другая main-копия останется.'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Отмена').last);
      await tester.pumpAndSettle();
      expect(store.deleteCalls, isEmpty);
    });

    testWidgets('pending существует → карантин снимается «Разрешить»',
        (tester) async {
      await openDelete(
        tester,
        infoFor('workouts', isReferenceTable: false, hasPending: true),
      );

      expect(
        find.textContaining('Сначала разрешите несохранённые'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Отмена').last);
      await tester.pumpAndSettle();
    });
  });

  group('read-only блок: новые тексты', () {
    testWidgets('mainQuarantined без копий → «копия удалена, карантин не '
        'разрешён…»', (tester) async {
      final store = _DismissSpyStore([
        const CorruptionInfo(
          base: 'workouts',
          corruptFiles: [],
          hasPending: false,
          wasQuarantined: true,
          isReferenceTable: false,
          mainQuarantined: true,
        ),
      ]);
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Копия удалена, карантин не разрешён. Если '
            'основной файл ещё на диске, следующий запуск создаст копию '
            'заново; если основной файл отсутствует, автоматически '
            'восстановить его нельзя — используйте снимки или резервные '
            'копии.'),
        findsOneWidget,
      );
      expect(find.text('Удалить'), findsNothing);
      expect(find.text('Разрешить'), findsNothing);
    });

    testWidgets('mainQuarantined=false без копий → прежний текст',
        (tester) async {
      final store = _DismissSpyStore([
        const CorruptionInfo(
          base: 'workouts',
          corruptFiles: [],
          hasPending: false,
          wasQuarantined: false,
          isReferenceTable: false,
          mainQuarantined: false,
        ),
      ]);
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Файлы карантина удалены, карантин не разрешён. '
            'Перезапустите приложение.'),
        findsOneWidget,
      );
    });
  });

  group('reference-pending: явная замена main', () {
    CorruptFile fileFor() => CorruptFile(
          file: File(
            '${tempDir.path}/profiles.corrupt-2026-01-01T10-00-00.json',
          ),
          baseName: 'profiles',
          timestamp: DateTime(2026, 1, 1, 10),
          sizeBytes: 2,
          isPendingCorrupt: false,
        );

    testWidgets('кнопка «Заменить основной файл…», отдельный текст и '
        'отдельное подтверждение', (tester) async {
      final store = _DismissSpyStore([
        CorruptionInfo(
          base: 'profiles',
          corruptFiles: [fileFor()],
          hasPending: true,
          wasQuarantined: true,
          isReferenceTable: true,
          mainQuarantined: true,
        ),
      ]);
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Автоматического восстановления/слияния нет: '
            'замена основного файла выполняется только вручную'),
        findsOneWidget,
      );
      expect(find.text('Заменить основной файл…'), findsOneWidget);
      expect(find.text('Разрешить'), findsNothing);

      await tester.tap(find.text('Заменить основной файл…'));
      await tester.pumpAndSettle();

      expect(find.text('Заменить основной файл справочника?'), findsOneWidget);
      expect(
        find.textContaining('Основной файл `profiles.json` будет заменён '
            'текущими данными приложения (pending)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('новый pending-профиль (например, id 1) '
            'заменит активные профили'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
            'журнал/измерения/дни старого профиля могут скрыться'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextButton, 'Заменить основной файл'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Отмена'));
      await tester.pumpAndSettle();
      expect(store.dismissCalls, isEmpty);
      expect(find.text('Повреждённые файлы'), findsOneWidget);

      await tester.tap(find.text('Заменить основной файл…'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(TextButton, 'Заменить основной файл'),
      );
      await tester.pumpAndSettle();
      expect(store.dismissCalls, ['profiles']);
      expect(store.dismissCalls, hasLength(1));
    });
  });

  group('«Очистить все» и reference', () {
    CorruptFile fileFor(String base) => CorruptFile(
          file: File(
            '${tempDir.path}/$base.corrupt-2026-01-01T10-00-00.json',
          ),
          baseName: base,
          timestamp: DateTime(2026, 1, 1, 10),
          sizeBytes: 2,
          isPendingCorrupt: false,
        );

    testWidgets('reference-pending не dismiss-ится пакетно, leaf — да, '
        'сообщение показано', (tester) async {
      final store = _DismissSpyStore([
        CorruptionInfo(
          base: 'profiles',
          corruptFiles: [fileFor('profiles')],
          hasPending: true,
          wasQuarantined: true,
          isReferenceTable: true,
          mainQuarantined: true,
        ),
        CorruptionInfo(
          base: 'workouts',
          corruptFiles: [fileFor('workouts')],
          hasPending: true,
          wasQuarantined: true,
          isReferenceTable: false,
          mainQuarantined: true,
        ),
      ]);
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Очистить все…'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Pending справочников не заменяет основной файл '
            'пакетно'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Неактивные копии (в т.ч. справочников) '
            'переносятся в `.resolved-*`'),
        findsOneWidget,
      );
      expect(
        find.textContaining('активные последние копии справочников защищены'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Очистить'));
      await tester.pumpAndSettle();

      expect(store.dismissCalls, ['workouts']);
      expect(store.dismissCalls, isNot(contains('profiles')));
      // reference-копия обработана существующим циклом delete.
      expect(store.deleteCalls, hasLength(2));
      expect(
        find.textContaining('pending справочника не заменяет основной файл '
            'пакетно; откройте запись и подтвердите замену отдельно.'),
        findsOneWidget,
      );
    });

    testWidgets('reference inactive: «Удалить» говорит про .resolved-*, '
        '«Очистить все» не даёт ложной ошибки', (tester) async {
      final store = _DismissSpyStore([
        CorruptionInfo(
          base: 'profiles',
          corruptFiles: [fileFor('profiles')],
          hasPending: false,
          wasQuarantined: false,
          isReferenceTable: true,
          mainQuarantined: false,
        ),
      ]);
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Копия будет перенесена в `.resolved-*` '
            '(не удалена); основной файл не изменится.'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(TextButton, 'Отмена').last);
      await tester.pumpAndSettle();
      expect(store.deleteCalls, isEmpty);

      await tester.tap(find.text('Очистить все…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Очистить'));
      await tester.pumpAndSettle();

      expect(store.deleteCalls, hasLength(1));
      expect(store.dismissCalls, isEmpty);
      expect(find.textContaining('Не удалось обработать'), findsNothing);
    });
  });

  group('UTF-8 failure UI через spy', () {
    testWidgets('«Восстановить» → баннер с сообщением, preview не открыт',
        (tester) async {
      final copy = CorruptFile(
        file: File(
          '${tempDir.path}/workouts.corrupt-2026-01-01T10-00-00.json',
        ),
        baseName: 'workouts',
        timestamp: DateTime(2026, 1, 1, 10),
        sizeBytes: 2,
        isPendingCorrupt: false,
      );
      final store = _DismissSpyStore(
        [
          CorruptionInfo(
            base: 'workouts',
            corruptFiles: [copy],
            hasPending: false,
            wasQuarantined: true,
            isReferenceTable: false,
            mainQuarantined: true,
          ),
        ],
        recoveryResult: RecoveryAttempt<dynamic>.failure(
          'Файл содержит невалидный UTF-8 и не может быть восстановлен '
          'автоматически. Используйте «Выгрузить» и восстановите вручную.',
        ),
      );
      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Восстановить'), findsOneWidget);
      await tester.tap(find.text('Восстановить'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Файл содержит невалидный UTF-8'),
        findsOneWidget,
      );
      expect(find.textContaining('Используйте «Выгрузить»'), findsOneWidget);
      expect(find.text('Восстановление из карантина'), findsNothing);
      // Кнопка «Восстановить» остаётся (нет нового async-признака UI).
      expect(find.text('Восстановить'), findsOneWidget);
    });
  });

  group('UTF-8 активный карантин после двух init (real I/O в setUp)', () {
    late AppDataStore store;

    setUp(() async {
      await File('${tempDir.path}/workouts.json')
          .writeAsBytes([0x5B, 0x7B, 0xFF, 0xFE, 0x7D, 0x5D]);
      await AppDataStore.createForTesting();
      store = await AppDataStore.createForTesting();
    });

    testWidgets('corruptionCache активен после второго init, строка и '
        'кнопки есть, read-only не показан', (tester) async {
      final info = store.corruptionCache!
          .singleWhere((i) => i.base == 'workouts');
      expect(info.wasQuarantined, isTrue);
      expect(info.mainQuarantined, isTrue);
      expect(info.corruptFiles, hasLength(1));

      await tester.pumpWidget(wrap(store, openButton(store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('workouts.json'), findsOneWidget);
      expect(find.text('Восстановить'), findsOneWidget);
      expect(find.text('Выгрузить'), findsOneWidget);
      expect(find.text('Удалить'), findsOneWidget);
      expect(
        find.textContaining('Копия удалена, карантин не разрешён'),
        findsNothing,
      );
    });
  });
}

/// Store без I/O для проверки подтверждения «Разрешить»: реальные
/// `dismissQuarantine`/`refreshCorruptionInfo` пишут на диск, а в
/// `testWidgets` (FakeAsync) такой `await` не завершается (см. шапку
/// файла). Здесь считаем вызовы и отдаём подготовленный `corruptionCache`.
class _DismissSpyStore extends AppDataStore {
  _DismissSpyStore(this._infos, {this.recoveryResult})
      : super.withManagers(
          exerciseManager: DataManager<ExerciseEntry>(
            kExercisesFileName,
            ExerciseEntry.fromMap,
          ),
          categoryManager: DataManager<CategoryEntry>(
            kCategoriesFileName,
            CategoryEntry.fromMap,
          ),
          trainingDayManager: DataManager<TrainingDayEntry>(
            kTrainingDayFileName,
            TrainingDayEntry.fromMap,
          ),
          workoutManager: DataManager<WorkoutEntry>(
            kWorkoutsFileName,
            WorkoutEntry.fromMap,
          ),
          settingsManager: DataManager<SettingsEntry>(
            kSettingsFileName,
            SettingsEntry.fromMap,
          ),
          measurementCategoryManager: DataManager<MeasurementCategoryEntry>(
            kMeasurementCategoriesFileName,
            MeasurementCategoryEntry.fromMap,
          ),
          measurementManager: DataManager<MeasurementEntry>(
            kMeasurementsFileName,
            MeasurementEntry.fromMap,
          ),
          dayCategoryManager: DataManager<DayCategoryEntry>(
            kDayCategoriesFileName,
            DayCategoryEntry.fromMap,
          ),
          profileManager: DataManager<ProfileEntry>(
            kProfilesFileName,
            ProfileEntry.fromMap,
          ),
          appStateManager: DataManager<AppState>(
            kAppStateFileName,
            AppState.fromMap,
          ),
        );

  final List<CorruptionInfo> _infos;

  /// Результат `tryRecoverCorrupt` для UI-проводки без реального I/O.
  final RecoveryAttempt<dynamic>? recoveryResult;

  /// base'ы, для которых вызван `dismissQuarantine`, в порядке вызовов.
  final List<String> dismissCalls = [];

  /// Файлы, переданные в `deleteCorruptFile`, в порядке вызовов.
  final List<File> deleteCalls = [];

  @override
  List<CorruptionInfo>? get corruptionCache => _infos;

  @override
  Future<void> refreshCorruptionInfo({StorageLease? lease}) async {}

  @override
  Future<void> dismissQuarantine(String base, {StorageLease? lease}) async {
    dismissCalls.add(base);
  }

  @override
  Future<void> deleteCorruptFile(
    String base,
    File f, {
    StorageLease? lease,
  }) async {
    deleteCalls.add(f);
  }

  @override
  Future<RecoveryAttempt<dynamic>> tryRecoverCorrupt(
    String base,
    File corruptFile,
  ) async =>
      recoveryResult ??
      RecoveryAttempt<dynamic>.failure('spy: результат не задан');
}

void _noop() {}