import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/widgets/workout_tips_banner.dart';

void main() {
  group('WorkoutTipsBanner', () {
    testWidgets('рендерит текст подсказки', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkoutTipsBanner(onDismiss: () {}),
          ),
        ),
      );

      expect(
        find.textContaining('Дважды коснитесь карточки'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Долгое нажатие откроет меню действий.'),
        findsOneWidget,
      );
    });

    testWidgets('нажатие крестика вызывает onDismiss', (tester) async {
      var dismissed = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkoutTipsBanner(onDismiss: () => dismissed++),
          ),
        ),
      );

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();

      expect(dismissed, 1);
    });
  });
}