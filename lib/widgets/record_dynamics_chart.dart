// lib/widgets/record_dynamics_chart.dart
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../utils/pr_format.dart';
import '../utils/pr_records.dart';

/// Евклидово расстояние между касанием и точкой в пикселях.
///
/// Вынесено отдельно: политика попадания — часть контракта виджета, и её
/// можно проверить тестом, не завися от геометрии `fl_chart`.
double prChartDistance(Offset touchPoint, Offset spotPixel) {
  final dx = touchPoint.dx - spotPixel.dx;
  final dy = touchPoint.dy - spotPixel.dy;
  return math.sqrt(dx * dx + dy * dy);
}

/// Границы оси Y: не схлопываются и не уходят в бесконечность.
({double minY, double maxY}) prChartBounds(Iterable<double> values) {
  final list = values.toList();
  final maxValue = list.reduce(math.max);
  final minValue = list.reduce(math.min);
  final span = maxValue - minValue;
  final rawPadding = span > 0 ? span * 0.15 : 1.0;
  final padding = rawPadding.isFinite && rawPadding > 0 ? rawPadding : 1.0;

  // Выше максимального конечного double уходить нельзя: сумма с запасом
  // округлилась бы до +Infinity.
  var maxY = maxValue + padding;
  if (!maxY.isFinite || maxY <= maxValue) maxY = maxValue;

  var minY = minValue - padding;
  if (minY < 0) minY = 0;
  if (!minY.isFinite || minY >= maxY) {
    // На экстремальных значениях отступаем вниз от maxY: прибавление
    // к maxY уже невозможно без переполнения.
    minY = maxY - math.max(1.0, maxY.abs() * 1e-9);
    if (minY < 0) minY = 0;
  }
  return (minY: minY, maxY: maxY);
}

/// График динамики одного вида рекорда по выбранному упражнению.
///
/// Точка — событие «новый рекорд». Короткий тап по точке открывает
/// тренировку, где рекорд установлен; удержание показывает значение.
class RecordDynamicsChart extends StatelessWidget {
  /// Записи одной метрики, хронологически (`recordsForMetric`).
  final List<PrRecord> records;

  final PrMetric metric;

  /// Вызывается при тапе по точке.
  final ValueChanged<PrRecord> onRecordTap;

  const RecordDynamicsChart({
    super.key,
    required this.records,
    required this.metric,
    required this.onRecordTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);

    if (records.isEmpty) {
      return Text(
        'По этой метрике пока нет рекордов.',
        style: TextStyle(
          fontSize: typo.entryDetails,
          color: colors.neutralBorder,
        ),
      );
    }
    if (records.length == 1) {
      return Text(
        'Нужен ещё один рекорд, чтобы построить график.',
        style: TextStyle(
          fontSize: typo.entryDetails,
          color: colors.neutralBorder,
        ),
      );
    }

    final bounds = prChartBounds(records.map((r) => r.value));
    final spots = <FlSpot>[
      for (var i = 0; i < records.length; i++)
        FlSpot(i.toDouble(), records[i].value),
    ];
    // Не больше пяти подписей по датам.
    final labelStep = math.max(1, (records.length / 4).ceil());
    // Если история пересекает годы, без года даты неразличимы.
    final firstYear = DateTime.tryParse(records.first.date)?.year;
    final lastYear = DateTime.tryParse(records.last.date)?.year;
    final labelPattern =
        firstYear != null && lastYear != null && firstYear != lastYear
        ? 'dd.MM.yy'
        : 'dd.MM';

    return Semantics(
      label:
          'График динамики: ${records.length} рекордов, '
          'с ${formatPrDate(records.first.date)} '
          'по ${formatPrDate(records.last.date)}',
      child: SizedBox(
        height: 220,
        child: LineChart(
          LineChartData(
            minX: 0,
            maxX: (records.length - 1).toDouble(),
            minY: bounds.minY,
            maxY: bounds.maxY,
            lineBarsData: [
              LineChartBarData(
                spots: spots,
                isCurved: false,
                color: colors.warningText,
                barWidth: 2,
                dotData: const FlDotData(show: true),
                belowBarData: BarAreaData(
                  show: true,
                  color: colors.warningText.withValues(alpha: 0.12),
                ),
              ),
            ],
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              rightTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 48,
                  getTitlesWidget: (value, meta) => Text(
                    value.toStringAsFixed(0),
                    style: const TextStyle(fontSize: 10),
                  ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  interval: 1,
                  reservedSize: 28,
                  getTitlesWidget: (value, meta) {
                    final index = value.round();
                    if ((value - index).abs() > 0.001) {
                      return const SizedBox.shrink();
                    }
                    if (index < 0 || index >= records.length) {
                      return const SizedBox.shrink();
                    }
                    if (index % labelStep != 0 &&
                        index != records.length - 1) {
                      return const SizedBox.shrink();
                    }
                    final date = DateTime.tryParse(records[index].date);
                    if (date == null) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        DateFormat(labelPattern).format(date),
                        style: const TextStyle(fontSize: 10),
                      ),
                    );
                  },
                ),
              ),
            ),
            gridData: const FlGridData(show: true),
            borderData: FlBorderData(
              show: true,
              border: Border.all(
                color: Theme.of(context).colorScheme.outline,
                width: 1,
              ),
            ),
            lineTouchData: LineTouchData(
              // Больше стандартных 10 px: по точке нужно попасть пальцем.
              touchSpotThreshold: 24,
              // Стандартный калькулятор считает только расстояние по X —
              // тап в пустой полосе на уровне точки открывал бы журнал.
              distanceCalculator: prChartDistance,
              touchTooltipData: LineTouchTooltipData(
                getTooltipItems: (touchedSpots) => [
                  for (final spot in touchedSpots)
                    LineTooltipItem(
                      '${formatPrDate(records[spot.spotIndex].date)}\n'
                      '${formatPrValue(metric, records[spot.spotIndex])}',
                      const TextStyle(fontWeight: FontWeight.bold),
                    ),
                ],
              ),
              touchCallback: (event, response) {
                if (event is! FlTapUpEvent) return;
                final hit = response?.lineBarSpots;
                if (hit == null || hit.isEmpty) return;
                final index = hit.first.spotIndex;
                if (index < 0 || index >= records.length) return;
                onRecordTap(records[index]);
              },
            ),
          ),
        ),
      ),
    );
  }
}
