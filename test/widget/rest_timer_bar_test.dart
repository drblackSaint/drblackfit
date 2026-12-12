import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/theme/app_themes.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/widgets/rest_timer_bar.dart';

void main() {
  late DateTime nowValue;
  late RestTimerController controller;

  setUp(() {
    nowValue = DateTime(2026, 1, 1, 12, 0, 0);
    controller = RestTimerController(now: () => nowValue);
  });

  tearDown(() {
    controller.dispose();
  });

  Widget wrap({VoidCallback? onCenterTap}) => MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: RestTimerBar(
            controller: controller,
            onCenterTap: onCenterTap,
          ),
        ),
      );

  testWidgets('неактивен и не завершён — плашка не отрисована',
      (tester) async {
    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    expect(find.text('Отдых'), findsNothing);
    expect(find.text('Отдых закончен'), findsNothing);
    expect(find.text('+15'), findsNothing);
    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets('isActive → MM:SS, кнопки +15 / −15 / ✕', (tester) async {
    controller.start(90);
    await tester.pumpWidget(wrap());
    await tester.pump();

    expect(find.text('01:30'), findsOneWidget);
    expect(find.text('+15'), findsOneWidget);
    expect(find.text('−15'), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);

    controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('тап +15 → addTime(+15)', (tester) async {
    controller.start(90);
    await tester.pumpWidget(wrap());
    await tester.pump();

    final before = controller.remaining;
    await tester.tap(find.text('+15'));
    await tester.pump();
    final after = controller.remaining;

    expect(after.inSeconds - before.inSeconds, closeTo(15, 1));

    controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('тап −15 при remaining < 15 → isActive == false',
      (tester) async {
    controller.start(10);
    nowValue = nowValue.add(const Duration(seconds: 5));
    await tester.pumpWidget(wrap());
    await tester.pump();

    await tester.tap(find.text('−15'));
    await tester.pumpAndSettle();

    expect(controller.isActive, isFalse);
    expect(controller.justFinished, isTrue);
  });

  testWidgets('тап ✕ → stop()', (tester) async {
    controller.start(90);
    await tester.pumpWidget(wrap());
    await tester.pump();

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(controller.isActive, isFalse);
    expect(controller.justFinished, isFalse);
  });

  testWidgets('после _finish → «Отдых закончен» + Ок → acknowledgeFinish()',
      (tester) async {
    controller.start(10);
    nowValue = nowValue.add(const Duration(seconds: 11));
    controller.onAppResumed();
    expect(controller.justFinished, isTrue);

    await tester.pumpWidget(wrap());
    await tester.pump();

    expect(find.text('Отдых закончен'), findsOneWidget);
    expect(find.text('Ок'), findsOneWidget);

    await tester.tap(find.text('Ок'));
    await tester.pumpAndSettle();

    expect(controller.justFinished, isFalse);
  });

  testWidgets('тап по центру круга → onCenterTap', (tester) async {
    controller.start(90);
    int taps = 0;
    await tester.pumpWidget(wrap(onCenterTap: () => taps++));
    await tester.pump();

    await tester.tap(find.text('01:30'));
    await tester.pump();

    expect(taps, 1);

    controller.stop();
    await tester.pumpAndSettle();
  });
}