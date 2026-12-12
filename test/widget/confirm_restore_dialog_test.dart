import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/widgets/confirm_restore_dialog.dart';

void main() {
  /// Открывает диалог и складывает результат в [result].
  Future<void> pumpDialog(
    WidgetTester tester,
    void Function(bool?) onResult,
  ) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final value = await showConfirmRestoreDialog(
                context: context,
                archiveName: 'drblackfit_backup_1.zip',
                currentProfileName: 'Зал',
                activeWorkoutsCount: 3,
                activeMeasurementsCount: 2,
                activeTrainingDaysCount: 1,
                profilesCount: 2,
                exercisesCount: 22,
              );
              onResult(value);
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('показывает архив и счётчики', (tester) async {
    await pumpDialog(tester, (_) {});

    expect(find.text('Восстановить из копии?'), findsOneWidget);
    expect(find.text('drblackfit_backup_1.zip'), findsOneWidget);
    expect(find.text('Профиль «Зал»:'), findsOneWidget);
    expect(find.text('• Тренировок: 3'), findsOneWidget);
    expect(find.text('• Измерений: 2'), findsOneWidget);
    expect(find.text('• Тренировочных дней: 1'), findsOneWidget);
    expect(find.text('Всего в приложении:'), findsOneWidget);
    expect(find.text('• Профилей: 2'), findsOneWidget);
    expect(find.text('• Упражнений: 22'), findsOneWidget);
    expect(find.text('Отмена'), findsOneWidget);
    expect(find.text('Восстановить'), findsOneWidget);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
  });

  testWidgets('«Отмена» → false, «Восстановить» → true', (tester) async {
    bool? first;
    await pumpDialog(tester, (v) => first = v);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(first, isFalse);

    bool? second;
    await pumpDialog(tester, (v) => second = v);
    await tester.tap(find.text('Восстановить'));
    await tester.pumpAndSettle();
    expect(second, isTrue);
  });
}
