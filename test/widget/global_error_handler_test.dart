import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/utils/global_error_handler.dart';
import 'package:drblackfit/utils/store_call.dart';

const _errorColor = Color(0xFFB00020);
const _warningColor = Color(0xFFE65100);

/// Поднимает дерево с глобальным `scaffoldMessengerKey` — иначе
/// `GlobalErrorHandler` не найдёт messenger и только напечатает `debugPrint`.
Future<void> _pumpHost(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      scaffoldMessengerKey: GlobalErrorHandler.messengerKey,
      home: const Scaffold(body: SizedBox.shrink()),
    ),
  );
  await tester.pump();
}

/// Текст внутри SnackBar (content).
String _snackBarText(WidgetTester tester) {
  final text = tester.widget<Text>(
    find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)),
  );
  return text.data ?? '';
}

/// Гасит активный SnackBar: иначе на teardown остаётся pending Timer
/// и `flutter_test` падает с «A Timer is still pending».
///
/// Шагаем по 600 мс, а не одним прыжком: таймер показа создаётся в build
/// на кадре, где анимация входа завершилась, поэтому нужен кадр после
/// каждого завершения анимации.
Future<void> _drainSnackBars(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 600));
    if (find.byType(SnackBar).evaluate().isEmpty) break;
  }
  expect(find.byType(SnackBar), findsNothing);
}

void main() {
  setUp(GlobalErrorHandler.resetForTesting);

  group('showError', () {
    testWidgets('PendingWriteExceptionBase → оранжевый warning без «Ошибка:»',
        (tester) async {
      await _pumpHost(tester);

      const pending = PendingWriteExceptionVoid(pendingBases: ['workouts.json']);
      GlobalErrorHandler.showError(pending, stack: StackTrace.current);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snackBar.backgroundColor, _warningColor);
      expect(snackBar.behavior, SnackBarBehavior.floating);
      expect(snackBar.duration, const Duration(seconds: 4));

      final text = _snackBarText(tester);
      expect(text, contains('Сохранено, но не в основной файл'));
      expect(text, contains('workouts.json'));
      expect(text, isNot(contains('Ошибка:')));
      expect(text, isNot(startsWith('Ошибка')));

      await _drainSnackBars(tester);
    });

    testWidgets('PendingWriteException<int> тоже warning, не ошибка',
        (tester) async {
      await _pumpHost(tester);

      const pending = PendingWriteException<int>(
        result: 7,
        pendingBases: ['settings.json'],
      );
      GlobalErrorHandler.showError(pending);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snackBar.backgroundColor, _warningColor);
      expect(_snackBarText(tester), isNot(contains('Ошибка:')));

      await _drainSnackBars(tester);
    });

    testWidgets('RepositoryIoException → красный SnackBar с «Ошибка:»',
        (tester) async {
      await _pumpHost(tester);

      const error = RepositoryIoException(
        fileName: 'workouts.json',
        operation: 'save',
      );
      GlobalErrorHandler.showError(error, stack: StackTrace.current);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snackBar.backgroundColor, _errorColor);
      expect(snackBar.behavior, SnackBarBehavior.floating);
      expect(snackBar.duration, const Duration(seconds: 4));

      expect(
        _snackBarText(tester),
        'Ошибка: ${describeRepositoryException(error)}',
      );

      await _drainSnackBars(tester);
    });

    testWidgets('StateError → красный с человекочитаемым текстом',
        (tester) async {
      await _pumpHost(tester);

      GlobalErrorHandler.showError(StateError('Нет активного профиля'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).backgroundColor,
        _errorColor,
      );
      expect(_snackBarText(tester), 'Ошибка: Нет активного профиля');

      await _drainSnackBars(tester);
    });

    testWidgets('произвольный объект → toString() с префиксом', (tester) async {
      await _pumpHost(tester);

      GlobalErrorHandler.showError(const FormatException('bad json'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(_snackBarText(tester), 'Ошибка: FormatException: bad json');

      await _drainSnackBars(tester);
    });
  });

  group('дедупликация', () {
    testWidgets('повтор того же текста в пределах 2 сек не показывает новый',
        (tester) async {
      await _pumpHost(tester);

      const error = RepositoryIoException(
        fileName: 'workouts.json',
        operation: 'save',
      );

      GlobalErrorHandler.showError(error);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final first = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(find.byType(SnackBar), findsOneWidget);

      // Второй вызов — внутри окна дедупликации: тот же самый SnackBar,
      // без clearSnackBars и без перезапуска 4-секундного таймера.
      GlobalErrorHandler.showError(error);
      await tester.pump();
      final second = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(identical(first, second), isTrue);
      expect(find.byType(SnackBar), findsOneWidget);

      // Если бы дедупликации не было, таймер перезапустился бы и плашка
      // жила бы до ~4.5 сек после второго показа. Здесь она гаснет по
      // таймеру ПЕРВОГО показа.
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('разные тексты не дедуплицируются', (tester) async {
      await _pumpHost(tester);

      GlobalErrorHandler.showError(const FormatException('first'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      GlobalErrorHandler.showError(const FormatException('second'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // clearSnackBars сработал, показывается последнее сообщение.
      expect(find.byType(SnackBar), findsOneWidget);
      expect(_snackBarText(tester), 'Ошибка: FormatException: second');

      await _drainSnackBars(tester);
    });

    testWidgets('resetForTesting сбрасывает окно дедупликации',
        (tester) async {
      await _pumpHost(tester);

      GlobalErrorHandler.showError(const FormatException('dup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final first = tester.widget<SnackBar>(find.byType(SnackBar));

      GlobalErrorHandler.resetForTesting();
      GlobalErrorHandler.showError(const FormatException('dup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final second = tester.widget<SnackBar>(find.byType(SnackBar));

      expect(identical(first, second), isFalse);
      expect(_snackBarText(tester), 'Ошибка: FormatException: dup');

      await _drainSnackBars(tester);
    });
  });
}
