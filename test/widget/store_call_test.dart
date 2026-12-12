import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/theme/app_colors.dart';
import 'package:drblackfit/utils/store_call.dart';

/// Поднимает дерево со `Scaffold` и отдаёт `BuildContext` под ним:
/// `safeStoreCall` требует `context.mounted` и `ScaffoldMessenger`.
Future<BuildContext> _pumpAndGetContext(WidgetTester tester) async {
  late BuildContext ctx;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          ctx = context;
          return const SizedBox.shrink();
        }),
      ),
    ),
  );
  return ctx;
}

/// Текст внутри SnackBar (content).
String _snackBarText(WidgetTester tester) {
  final text = tester.widget<Text>(
    find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)),
  );
  return text.data ?? '';
}

/// Гасит активный SnackBar: иначе на teardown останется pending Timer
/// и `flutter_test` упадёт с «A Timer is still pending».
Future<void> _drainSnackBars(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 600));
    if (find.byType(SnackBar).evaluate().isEmpty) break;
  }
  expect(find.byType(SnackBar), findsNothing);
}

/// Показывает SnackBar и даёт анимации входа завершиться.
Future<void> _settleSnackBar(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  group('safeStoreCall — pending не ошибка', () {
    testWidgets(
        'safeStoreCall<void> ловит PendingWriteException<int> (B7) → Ok + warning',
        (tester) async {
      final ctx = await _pumpAndGetContext(tester);

      final result = await safeStoreCall<void>(
        context: ctx,
        action: 'выполнить',
        call: () async {
          throw const PendingWriteException<int>(
            result: 1,
            pendingBases: ['workouts.json'],
          );
        },
      );

      expect(result, isA<Ok<void>>());

      await _settleSnackBar(tester);
      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      final colors = AppColors.light();
      expect(snackBar.backgroundColor, colors.warningBg);
      expect(snackBar.behavior, SnackBarBehavior.floating);
      expect(snackBar.duration, const Duration(seconds: 4));
      expect(
        (snackBar.content as Text).style?.color,
        colors.warningText,
        reason: 'warning — оранжевый текст (AppColors.warningText)',
      );

      final text = _snackBarText(tester);
      expect(text, contains('Сохранено, но не в основной файл'));
      expect(text, contains('workouts.json'));
      expect(text, isNot(contains('Ошибка:')));

      await _drainSnackBars(tester);
    });

    testWidgets('PendingWriteExceptionVoid в safeStoreCall<void> → Ok',
        (tester) async {
      final ctx = await _pumpAndGetContext(tester);

      final result = await safeStoreCall<void>(
        context: ctx,
        action: 'выполнить',
        call: () async {
          throw const PendingWriteExceptionVoid(
            pendingBases: ['settings.json'],
          );
        },
      );

      expect(result, isA<Ok<void>>());

      await _settleSnackBar(tester);
      expect(_snackBarText(tester), contains('settings.json'));

      await _drainSnackBars(tester);
    });

    testWidgets('PendingWriteException<int> в safeStoreCall<int> → Ok(result)',
        (tester) async {
      final ctx = await _pumpAndGetContext(tester);

      final result = await safeStoreCall<int>(
        context: ctx,
        action: 'добавить',
        call: () async {
          throw const PendingWriteException<int>(
            result: 42,
            pendingBases: ['exercises.json'],
          );
        },
      );

      expect(result, isA<Ok<int>>());
      expect((result as Ok<int>).value, 42);

      await _settleSnackBar(tester);
      expect(_snackBarText(tester), contains('exercises.json'));

      await _drainSnackBars(tester);
    });

    testWidgets(
        'PendingWriteExceptionVoid в safeStoreCall<int> → Err, не молчаливый void',
        (tester) async {
      final ctx = await _pumpAndGetContext(tester);

      final result = await safeStoreCall<int>(
        context: ctx,
        action: 'добавить',
        call: () async {
          throw const PendingWriteExceptionVoid(
            pendingBases: ['workouts.json'],
          );
        },
      );

      expect(result, isA<Err<int>>());
      expect(
        (result as Err<int>).error,
        isA<RepositoryUnexpectedException>(),
      );

      await _settleSnackBar(tester);
      expect(_snackBarText(tester), contains('Сохранено, но не в основной файл'));

      await _drainSnackBars(tester);
    });
  });

  group('safeStoreCall — ошибки', () {
    testWidgets('RepositoryIoException → Err + красный SnackBar', (tester) async {
      final ctx = await _pumpAndGetContext(tester);
      const error = RepositoryIoException(
        fileName: 'x.json',
        operation: 'save',
      );

      final result = await safeStoreCall<void>(
        context: ctx,
        action: 'удалить',
        call: () async => throw error,
      );

      expect(result, isA<Err<void>>());
      expect((result as Err<void>).error, same(error));

      await _settleSnackBar(tester);
      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      final scheme = Theme.of(ctx).colorScheme;
      expect(snackBar.backgroundColor, scheme.errorContainer);
      expect(snackBar.backgroundColor, isNot(AppColors.light().warningBg));
      expect(
        (snackBar.content as Text).style?.color,
        scheme.onErrorContainer,
      );
      expect(
        _snackBarText(tester),
        'Не удалось удалить: ${describeRepositoryException(error)}',
      );

      await _drainSnackBars(tester);
    });

    testWidgets('RepositoryQuarantinedException → Err + текст карантина',
        (tester) async {
      final ctx = await _pumpAndGetContext(tester);
      const error = RepositoryQuarantinedException(fileName: 'x.json');

      final result = await safeStoreCall<void>(
        context: ctx,
        action: 'удалить',
        call: () async => throw error,
      );

      expect(result, isA<Err<void>>());
      expect((result as Err<void>).error, same(error));

      await _settleSnackBar(tester);
      final text = _snackBarText(tester);
      expect(text, startsWith('Нельзя выполнить: '));
      expect(text, contains('повреждён'));

      await _drainSnackBars(tester);
    });

    testWidgets('RepositoryNotReadyException → Err + «Профиль не загружен»',
        (tester) async {
      final ctx = await _pumpAndGetContext(tester);
      const error = RepositoryNotReadyException(reason: 'нет профиля');

      final result = await safeStoreCall<void>(
        context: ctx,
        action: 'удалить',
        call: () async => throw error,
      );

      expect(result, isA<Err<void>>());
      expect((result as Err<void>).error, same(error));

      await _settleSnackBar(tester);
      expect(
        _snackBarText(tester),
        describeRepositoryException(error),
      );
      expect(_snackBarText(tester), contains('Профиль не загружен'));

      await _drainSnackBars(tester);
    });

    testWidgets('StateError → Err(RepositoryUnexpectedException) + текст',
        (tester) async {
      final ctx = await _pumpAndGetContext(tester);

      final result = await safeStoreCall<void>(
        context: ctx,
        action: 'удалить',
        call: () async => throw StateError('Нет активного профиля'),
      );

      expect(result, isA<Err<void>>());
      final error = (result as Err<void>).error;
      expect(error, isA<RepositoryUnexpectedException>());
      expect(error.cause, isA<StateError>());

      await _settleSnackBar(tester);
      expect(
        _snackBarText(tester),
        'Нельзя выполнить: Нет активного профиля',
      );

      await _drainSnackBars(tester);
    });

    testWidgets('произвольное исключение → Err(RepositoryUnexpectedException)',
        (tester) async {
      final ctx = await _pumpAndGetContext(tester);
      const error = FormatException('bad json');

      final result = await safeStoreCall<void>(
        context: ctx,
        action: 'выполнить',
        call: () async => throw error,
      );

      expect(result, isA<Err<void>>());
      final repoError = (result as Err<void>).error;
      expect(repoError, isA<RepositoryUnexpectedException>());
      expect(repoError.cause, same(error));
      expect(repoError.stackTrace, isNotNull);

      await _settleSnackBar(tester);
      expect(
        _snackBarText(tester),
        'Не удалось выполнить: FormatException: bad json',
      );

      await _drainSnackBars(tester);
    });
  });
}
