import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:drblackfit/utils/pr_records.dart';
import 'package:drblackfit/widgets/record_dynamics_chart.dart';

void main() {
  PrRecord rec(double value, String date, {int id = 1}) => PrRecord(
    exerciseId: 1,
    metric: PrMetric.weight,
    value: value,
    weight: value,
    reps: 5,
    sets: 3,
    date: date,
    workoutEntryId: id,
    order: 1,
  );

  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  RecordDynamicsChart chart(
    List<PrRecord> records, {
    ValueChanged<PrRecord>? onTap,
  }) => RecordDynamicsChart(
    records: records,
    metric: PrMetric.weight,
    onRecordTap: onTap ?? (_) {},
  );

  testWidgets('две точки — график с двумя spot', (tester) async {
    await tester.pumpWidget(
      wrap(
        chart([rec(100, '2026-01-01', id: 1), rec(110, '2026-02-01', id: 2)]),
      ),
    );

    final lineChart = tester.widget<LineChart>(find.byType(LineChart));
    expect(lineChart.data.lineBarsData.single.spots.length, 2);
    expect(lineChart.data.lineBarsData.single.spots.last.y, 110);
  });

  testWidgets('нет рекордов и один рекорд — разные подсказки', (tester) async {
    await tester.pumpWidget(wrap(chart(const [])));
    expect(find.textContaining('пока нет рекордов'), findsOneWidget);
    expect(find.byType(LineChart), findsNothing);

    await tester.pumpWidget(wrap(chart([rec(100, '2026-01-01')])));
    expect(find.textContaining('ещё один рекорд'), findsOneWidget);
    expect(find.byType(LineChart), findsNothing);
  });

  testWidgets('тап в пустой середине графика не вызывает навигацию', (
    tester,
  ) async {
    PrRecord? tapped;
    await tester.pumpWidget(
      wrap(
        chart(
          [rec(100, '2026-01-01'), rec(110, '2026-02-01')],
          onTap: (record) => tapped = record,
        ),
      ),
    );

    // Точки стоят по краям оси X; центр далеко от обеих (порог 24 px).
    await tester.tapAt(tester.getCenter(find.byType(LineChart)));
    await tester.pumpAndSettle();

    expect(tapped, isNull);
  });
}
