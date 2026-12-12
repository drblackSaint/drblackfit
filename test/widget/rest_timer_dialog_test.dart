import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/dialogs/rest_timer_dialog.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/data/repository_exceptions.dart';

void main() {
  late RestTimerController controller;
  late DateTime nowValue;
  late int savedDefault;
  late bool saveCalled;

  setUp(() {
    nowValue = DateTime(2026, 1, 1, 12, 0, 0);
    controller = RestTimerController(now: () => nowValue);
    savedDefault = -1;
    saveCalled = false;
  });

  tearDown(() {
    controller.dispose();
  });

  Future<void> openDialog(
    WidgetTester tester, {
    int initialSeconds = 90,
    Future<void> Function(int)? onSave,
    bool settle = true,
  }) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showRestTimerDialog(
                context: ctx,
                controller: controller,
                initialSeconds: initialSeconds,
                onSaveDefault: onSave ??
                    (v) async {
                      saveCalled = true;
                      savedDefault = v;
                    },
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets('выбор пресета 90 → Старт → контроллер запущен', (tester) async {
    await openDialog(tester, initialSeconds: 90);
    // 90 — пресет, уже выбран в initState
    expect(find.widgetWithText(ChoiceChip, '90 с'), findsOneWidget);

    await tester.tap(find.text('Старт'));
    await tester.pumpAndSettle();

    expect(controller.isActive, isTrue);
    expect(controller.totalSeconds, 90);

    controller.stop();
  });

  testWidgets('ввод «Своё» = 45 → Старт → totalSeconds == 45',
      (tester) async {
    await openDialog(tester, initialSeconds: 90);
    await tester.enterText(find.byType(TextField), '45');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Старт'));
    await tester.pumpAndSettle();

    expect(controller.isActive, isTrue);
    expect(controller.totalSeconds, 45);

    controller.stop();
  });

  testWidgets('ввод «Своё» = 5 → Старт неактивен, баннер', (tester) async {
    await openDialog(tester, initialSeconds: 90);
    await tester.enterText(find.byType(TextField), '5');
    await tester.pumpAndSettle();

    final btn = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Старт'),
    );
    expect(btn.onPressed, isNull);
    expect(find.textContaining('от 10 до 3600'), findsOneWidget);
  });

  testWidgets('«Запомнить» + «Старт» → onSaveDefault вызван', (tester) async {
    await openDialog(tester, initialSeconds: 90);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Старт'));
    await tester.pumpAndSettle();

    expect(saveCalled, isTrue);
    expect(savedDefault, 90);
    expect(controller.isActive, isTrue);

    controller.stop();
  });

  testWidgets('«Отмена» → контроллер не тронут', (tester) async {
    await openDialog(tester, initialSeconds: 90);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(controller.isActive, isFalse);
  });

  testWidgets('при активном таймере — оставшееся время и +15/−15/Стоп',
      (tester) async {
    controller.start(90);
    await openDialog(tester, settle: false);

    expect(find.text('+15 с'), findsOneWidget);
    expect(find.text('−15 с'), findsOneWidget);
    expect(find.text('Стоп'), findsOneWidget);
    expect(find.text('Старт'), findsNothing);
    expect(find.text('01:30'), findsOneWidget);

    // Останавливаем, чтобы tearDown/pumpAndSettle не зависли.
    await tester.tap(find.text('Стоп'));
    await tester.pumpAndSettle();
    expect(controller.isActive, isFalse);
  });

  testWidgets('pending при «Запомнить» → таймер стартует, диалог закрыт',
      (tester) async {
    await openDialog(
      tester,
      initialSeconds: 90,
      onSave: (v) async => throw const PendingWriteExceptionVoid(
        pendingBases: ['settings'],
      ),
    );

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Старт'));
    await tester.pumpAndSettle();

    expect(controller.isActive, isTrue);
    expect(controller.totalSeconds, 90);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);

    // Warning-SnackBar живёт 4 секунды и заводит `Timer`: без слива
    // тест упадёт с «A Timer is still pending».
    await tester.pump(const Duration(seconds: 5));

    controller.stop();
  });
}