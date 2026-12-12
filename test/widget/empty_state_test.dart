import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/widgets/empty_state.dart';

void main() {
  group('EmptyState', () {
    testWidgets('рендерит иконку, заголовок и сообщение', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: EmptyState(
              icon: Icons.fitness_center,
              title: 'Журнал пуст',
              message: 'Здесь будут ваши тренировки.',
            ),
          ),
        ),
      );

      expect(find.text('Журнал пуст'), findsOneWidget);
      expect(find.text('Здесь будут ваши тренировки.'), findsOneWidget);
      expect(find.byIcon(Icons.fitness_center), findsOneWidget);
    });

    testWidgets('не показывает кнопку, если action == null', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: EmptyState(
              icon: Icons.straighten,
              title: 'Пусто',
              message: 'Ничего нет.',
            ),
          ),
        ),
      );

      expect(find.byType(ElevatedButton), findsNothing);
    });

    testWidgets('показывает кнопку и реагирует на тап', (tester) async {
      var tapped = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmptyState(
              icon: Icons.add,
              title: 'Пусто',
              message: 'Нажмите кнопку.',
              action: ElevatedButton(
                onPressed: () => tapped++,
                child: const Text('Добавить'),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Добавить'), findsOneWidget);

      await tester.tap(find.text('Добавить'));
      await tester.pump();

      expect(tapped, 1);
    });
  });
}