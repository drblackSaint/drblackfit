import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/utils/undo_action.dart';
import 'package:drblackfit/utils/undo_manager.dart';

void main() {
  group('UndoManager', () {
    Widget wrap(Widget child) => MaterialApp(
          home: Scaffold(body: child),
        );

    Future<BuildContext> pumpAndGetContext(WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(wrap(Builder(builder: (context) {
        ctx = context;
        return const SizedBox();
      })));
      return ctx;
    }

    /// Прокручивает все таймеры SnackBar (undo 5 сек + возможные
    /// info/error 2/4 сек), чтобы после теста не оставалось pending timers.
    Future<void> drainSnackBarTimers(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    }

    testWidgets('show отображает SnackBar с текстом и кнопкой «Отменить»',
        (tester) async {
      final ctx = await pumpAndGetContext(tester);

      final action = UndoAction<int>(
        items: [1],
        message: 'Удалено: 1',
        onRestore: (_) async {},
        onRefresh: () async {},
      );
      UndoManager.show(context: ctx, action: action);
      await tester.pumpAndSettle();

      expect(find.text('Удалено: 1'), findsOneWidget);
      expect(find.text(UndoManager.undoLabel), findsOneWidget);

      await drainSnackBarTimers(tester);
    });

    testWidgets(
        'нажатие «Отменить» вызывает execute и показывает «Восстановлено»',
        (tester) async {
      var restored = 0;
      var refreshed = 0;
      final ctx = await pumpAndGetContext(tester);

      final action = UndoAction<int>(
        items: [1, 2],
        message: 'Удалено: 2',
        onRestore: (_) async => restored++,
        onRefresh: () async => refreshed++,
      );
      UndoManager.show(context: ctx, action: action);
      await tester.pumpAndSettle();

      await tester.tap(find.text(UndoManager.undoLabel));
      await tester.pumpAndSettle();

      expect(restored, 2);
      expect(refreshed, 1);
      expect(find.text(UndoManager.successMessage), findsOneWidget);

      await drainSnackBarTimers(tester);
    });

    testWidgets('ошибка execute показывает сообщение об ошибке',
        (tester) async {
      final ctx = await pumpAndGetContext(tester);

      final action = UndoAction<int>(
        items: [1],
        message: 'Удалено: 1',
        onRestore: (_) async => throw StateError('boom'),
        onRefresh: () async {},
      );
      UndoManager.show(context: ctx, action: action);
      await tester.pumpAndSettle();

      await tester.tap(find.text(UndoManager.undoLabel));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(UndoManager.errorPrefix),
        findsOneWidget,
      );

      await drainSnackBarTimers(tester);
    });

    testWidgets('SnackBar исчезает по истечении 5 секунд без нажатия',
        (tester) async {
      final ctx = await pumpAndGetContext(tester);

      final action = UndoAction<int>(
        items: [1],
        message: 'Удалено: 1',
        onRestore: (_) async {},
        onRefresh: () async {},
      );
      UndoManager.show(context: ctx, action: action);
      await tester.pumpAndSettle();

      expect(find.text(UndoManager.undoLabel), findsOneWidget);

      // Fallback-таймер скрывает SnackBar через 5 секунд.
      await tester.pump(UndoManager.duration);
      await tester.pumpAndSettle();

      expect(find.text(UndoManager.undoLabel), findsNothing);
    });
  });
}