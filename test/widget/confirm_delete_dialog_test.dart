import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/widgets/confirm_delete_dialog.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('content: строка — рендерится, кнопки работают',
      (tester) async {
    bool? result;
    await tester.pumpWidget(wrap(
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showConfirmDeleteDialog(
              context: context,
              title: 'Удалить?',
              content: 'Будет удалено 3 записи.',
            );
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Удалить?'), findsOneWidget);
    expect(find.text('Будет удалено 3 записи.'), findsOneWidget);

    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('contentWidget: Column — рендерится как есть',
      (tester) async {
    await tester.pumpWidget(wrap(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showConfirmDeleteDialog(
            context: context,
            title: 'Удалить?',
            contentWidget: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Строка 1'),
                Text('Строка 2'),
              ],
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Строка 1'), findsOneWidget);
    expect(find.text('Строка 2'), findsOneWidget);
  });

  testWidgets('очень длинный contentWidget — скроллится, не overflow',
      (tester) async {
    await tester.pumpWidget(wrap(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showConfirmDeleteDialog(
            context: context,
            title: 'Удалить?',
            contentWidget: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < 50; i++)
                  Text('Строка $i'),
              ],
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(SingleChildScrollView), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('«Отмена» → false', (tester) async {
    bool? result;
    await tester.pumpWidget(wrap(
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showConfirmDeleteDialog(
              context: context,
              title: 'Удалить?',
              content: 'x',
            );
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });

  testWidgets(
      'confirmLabel + confirmKey + confirmColor: кастомное подтверждение',
      (tester) async {
    bool? result;
    final key = UniqueKey();
    await tester.pumpWidget(wrap(
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showConfirmDeleteDialog(
              context: context,
              title: 'Перенести записи?',
              content: 'Будет перенесено 2 записи.',
              confirmLabel: 'Перенести',
              confirmColor: Colors.blue,
              confirmKey: key,
            );
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final button = tester.widget<TextButton>(
      find.byKey(key),
    );
    expect(
      button.style?.foregroundColor?.resolve(<WidgetState>{}),
      Colors.blue,
      reason: 'цвет подтверждения настраивается (не только красный)',
    );
    expect(find.text('Перенести'), findsOneWidget);

    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });
}