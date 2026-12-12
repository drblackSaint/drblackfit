import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/widgets/skipped_records_banner.dart';

void main() {
  Future<void> pumpBanner(
    WidgetTester tester, {
    required int count,
    VoidCallback? onTap,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SkippedRecordsBanner(
            count: count,
            onTap: onTap ?? () {},
          ),
        ),
      ),
    );
  }

  group('SkippedRecordsBanner', () {
    testWidgets('текст с плюрализацией: 1 → «1 запись», '
        '3 → «3 записи», 11 → «11 записей»', (tester) async {
      await pumpBanner(tester, count: 1);
      expect(find.textContaining('1 запись не прочитана'), findsOneWidget);
      expect(
        find.textContaining('перезаписан без неё'),
        findsOneWidget,
      );

      await pumpBanner(tester, count: 3);
      expect(find.textContaining('3 записи не прочитаны'), findsOneWidget);
      expect(
        find.textContaining('перезаписан без них'),
        findsOneWidget,
      );

      await pumpBanner(tester, count: 11);
      expect(find.textContaining('11 записей не прочитано'), findsOneWidget);
      expect(
        find.textContaining('перезаписан без них'),
        findsOneWidget,
      );
    });

    testWidgets('тап вызывает onTap; отсутствует крестик '
        '(не dismissible)', (tester) async {
      var taps = 0;
      await pumpBanner(tester, count: 2, onTap: () => taps++);

      await tester.tap(find.byType(SkippedRecordsBanner));
      await tester.pump();

      expect(taps, 1);
      // Non-dismissible: никаких кнопок закрытия внутри баннера.
      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.byType(IconButton), findsNothing);
    });
  });
}
