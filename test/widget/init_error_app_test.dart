import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/utils/store_call.dart';
import 'package:drblackfit/widgets/init_error_app.dart';

void main() {
  group('InitErrorApp._humanize', () {
    testWidgets('RepositoryIoException → текст из describeRepositoryException',
        (tester) async {
      const error = RepositoryIoException(
        fileName: 'workouts.json',
        operation: 'save',
      );
      await tester.pumpWidget(const InitErrorApp(error: error));

      expect(find.text('Ошибка запуска'), findsOneWidget);
      expect(find.text('Приложение не смогло запуститься.'), findsOneWidget);
      expect(find.text(describeRepositoryException(error)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RepositoryQuarantinedException → текст из describe',
        (tester) async {
      const error = RepositoryQuarantinedException(fileName: 'profiles.json');
      await tester.pumpWidget(const InitErrorApp(error: error));

      expect(find.text(describeRepositoryException(error)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PendingWriteExceptionVoid → текст из describe',
        (tester) async {
      const error = PendingWriteExceptionVoid(pendingBases: ['workouts.json']);
      await tester.pumpWidget(const InitErrorApp(error: error));

      expect(find.text(describeRepositoryException(error)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('StateError → текст из describeStateError', (tester) async {
      final error = StateError('Нет активного профиля');
      await tester.pumpWidget(InitErrorApp(error: error));

      expect(find.text(describeStateError(error)), findsOneWidget);
      expect(find.text('Нет активного профиля'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('StateError с пустым message → фолбэк describeStateError',
        (tester) async {
      final error = StateError('');
      await tester.pumpWidget(InitErrorApp(error: error));

      expect(
        find.text('Операция невозможна в текущем состоянии'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('произвольная строка → toString()', (tester) async {
      await tester.pumpWidget(const InitErrorApp(error: 'boom'));

      expect(find.text('boom'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('произвольный объект → toString()', (tester) async {
      await tester.pumpWidget(InitErrorApp(error: _CustomError()));

      expect(find.text('custom error'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('техдетали показывают error и stack', (tester) async {
      const error = RepositoryIoException(
        fileName: 'workouts.json',
        operation: 'save',
      );
      final stack = StackTrace.fromString('#0 test frame');
      await tester.pumpWidget(InitErrorApp(error: error, stack: stack));

      expect(find.text('Технические детали:'), findsOneWidget);
      expect(find.text('$error\n\n$stack'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

class _CustomError {
  @override
  String toString() => 'custom error';
}
