import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/widgets/notifications_banner.dart';

void main() {
  testWidgets('показывает предупреждение о выключенных уведомлениях', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: NotificationsBanner()),
    ));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.notifications_off_outlined), findsOneWidget);
    expect(find.textContaining('Уведомления для DrBlackFit отключены'),
        findsOneWidget);
  });
}
