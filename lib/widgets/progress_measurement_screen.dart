import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:provider/provider.dart';
import '../repositories/app_data_store.dart';
import '../data/measurement_entry.dart';
import '../data/measurement_category_entry.dart';
import 'gradient_scaffold.dart';
import '../widgets/glass_app_bar.dart';
import '../utils/iterable_lookup.dart';
import '../constants.dart';

class ProgressMeasurementScreen extends StatefulWidget {
  const ProgressMeasurementScreen({super.key});

  @override
  State<ProgressMeasurementScreen> createState() => _ProgressMeasurementScreenState();
}

class _ProgressMeasurementScreenState extends State<ProgressMeasurementScreen> {
  late AppDataStore _store;
  List<MeasurementCategoryEntry> _categories = [];
  List<MeasurementEntry> _allMeasurements = [];
  
  // Множество выбранных ID категорий (для UI)
  final Set<int> _selectedCategoryIds = {};
  
  // Список активных категорий (порядок соответствует _chartLines)
  List<int> _activeCategoryIds = [];
  
  // Список линий для графика
  List<LineChartBarData> _chartLines = [];
  
  // Все уникальные даты (для оси X)
  List<DateTime> _allDates = [];
  
  // Интервал для подписей оси X (макс. 10 подписей)
  int _xLabelsInterval = 1;
  
  bool _isLoading = true;

  int _lastMeasurementsVersion = -1;
  int _lastMeasurementCategoriesVersion = -1;
  int _lastCurrentProfileId = -1;

  // Диапазон дат
  DateTime? _startDate;
  DateTime? _endDate;

  @override
  void initState() {
    super.initState();
    _store = Provider.of<AppDataStore>(context, listen: false);
    _store.addListener(_onStoreChanged);
    _init();
  }

  void _onStoreChanged() {
    if (!mounted) return;

    final needReload =
        _lastMeasurementsVersion != _store.measurementsVersion ||
            _lastMeasurementCategoriesVersion != _store.measurementCategoriesVersion ||
            _lastCurrentProfileId != _store.currentProfileId;

    if (!needReload) return;

    _reloadIfNeeded();
  }

  Future<void> _reloadIfNeeded() async {
    await _loadData();
    await _refreshChart();
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  Future<void> _init() async {
    await _loadData();
    // По умолчанию НИ ОДНА категория не выбрана
    await _refreshChart();
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _loadData() async {
    _lastMeasurementsVersion = _store.measurementsVersion;
    _lastMeasurementCategoriesVersion = _store.measurementCategoriesVersion;
    _lastCurrentProfileId = _store.currentProfileId;
    
    _allMeasurements = _store.measurements;
    _categories = _store.measurementCategories;
    
    // Удаляем из выбранных категорий те, которых больше нет в списке
    final existingIds = _categories.map((c) => c.id).toSet();
    _selectedCategoryIds.removeWhere((id) => !existingIds.contains(id));
    
    if (mounted) setState(() {});
  }

  Color _getColorForIndex(int index) {
    // Используем золотое сечение для равномерного распределения оттенков
    final double hue = (index * 0.618033988749895) % 1.0;
    return HSLColor.fromAHSL(1.0, hue * 360, 0.7, 0.5).toColor();
  }

  Future<void> _refreshChart() async {
    _chartLines = [];
    _activeCategoryIds = [];
    _allDates = [];
    
    // Шаг 1: собрать все уникальные даты из всех выбранных категорий
    // Оптимизация: предварительно парсим даты и сохраняем в Map
    final Map<String, DateTime> parsedDatesCache = {};
    for (final m in _allMeasurements) {
      if (!parsedDatesCache.containsKey(m.date)) {
        parsedDatesCache[m.date] = DateTime.parse(m.date);
      }
    }

    final Set<DateTime> dateSet = {};
    for (final catId in _selectedCategoryIds) {
      final measurements = _allMeasurements
          .where((m) => m.categoryId == catId)
          .where((m) {
            final date = parsedDatesCache[m.date]!;
            if (_startDate != null && date.isBefore(_startDate!)) return false;
            if (_endDate != null && date.isAfter(_endDate!)) return false;
            return true;
          })
          .toList();
      for (final m in measurements) {
        dateSet.add(parsedDatesCache[m.date]!);
      }
    }
    
    // Сортируем даты
    _allDates = dateSet.toList()..sort();
    
    // Вычисляем интервал для подписей: максимум 10 подписей
    const maxLabels = 10;
    _xLabelsInterval = _allDates.length > maxLabels
        ? (_allDates.length / maxLabels).ceil()
        : 1;
    
    // Если нет дат – выходим
    if (_allDates.isEmpty) {
      if (mounted) setState(() {});
      return;
    }

    // Шаг 2: для каждой категории строим точки, сопоставляя с общими датами
    int colorIndex = 0;
    for (final catId in _selectedCategoryIds) {
      // Собираем измерения для этой категории в Map<дата, значение>
      final measurementsMap = <String, double>{};
      for (final m in _allMeasurements.where((m) => m.categoryId == catId)) {
        final dateStr = m.date;
        final date = parsedDatesCache[dateStr]!;
        if (_startDate != null && date.isBefore(_startDate!)) continue;
        if (_endDate != null && date.isAfter(_endDate!)) continue;
        measurementsMap[dateStr] = m.value;
      }

      final spots = <FlSpot>[];
      for (int i = 0; i < _allDates.length; i++) {
        final dateStr = DateFormat('yyyy-MM-dd').format(_allDates[i]);
        final value = measurementsMap[dateStr];
        if (value != null) {
          spots.add(FlSpot(i.toDouble(), value));
        }
        // если null – точку не добавляем, линия будет прерываться
      }

      if (spots.isEmpty) continue;

      // Запоминаем, что эта категория имеет данные
      _activeCategoryIds.add(catId);
      
      final color = _getColorForIndex(colorIndex++);
      _chartLines.add(
        LineChartBarData(
          spots: spots,
          isCurved: true,
          color: color,
          barWidth: 3,
          isStrokeCapRound: true,
          dotData: const FlDotData(show: true),
          belowBarData: BarAreaData(show: false),
        ),
      );
    }

    if (mounted) setState(() {});
  }

  // Переключение выбора категории
  void _toggleCategory(int catId) {
    setState(() {
      if (_selectedCategoryIds.contains(catId)) {
        _selectedCategoryIds.remove(catId);
      } else {
        _selectedCategoryIds.add(catId);
      }
    });
    _refreshChart();
  }

  // Сброс всех выбранных категорий
  void _clearAllCategories() {
    setState(() {
      _selectedCategoryIds.clear();
    });
    _refreshChart();
  }

  Future<void> _selectStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      locale: kAppLocale,
    );
    if (!mounted) return;
    if (picked != null) {
      setState(() {
        _startDate = picked;
        _isLoading = true;
      });
      await _refreshChart();
      if (!mounted) return;
      setState(() => _isLoading = false);
    }
  }

  Future<void> _selectEndDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _endDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      locale: kAppLocale,
    );
    if (!mounted) return;
    if (picked != null) {
      setState(() {
        _endDate = picked;
        _isLoading = true;
      });
      await _refreshChart();
      if (!mounted) return;
      setState(() => _isLoading = false);
    }
  }

  void _clearDateRange() {
    setState(() {
      _startDate = null;
      _endDate = null;
      _isLoading = true;
    });
    _refreshChart().then((_) {
      if (mounted) setState(() => _isLoading = false);
    });
  }

  // Построение легенды (используем _activeCategoryIds)
  Widget _buildLegend() {
    if (_chartLines.isEmpty) return const SizedBox.shrink();
    final legendItems = <Widget>[];
    for (int i = 0; i < _activeCategoryIds.length; i++) {
      final catId = _activeCategoryIds[i];
      final cat = firstWhereOrNull(_categories, (c) => c.id == catId);
      // Категорию удалили из соседнего экрана — строку легенды не рисуем.
      if (cat == null) continue;
      final color = _chartLines[i].color ?? Colors.grey;
      legendItems.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 16, height: 16, color: color),
            const SizedBox(width: 4),
            Text(cat.name, style: const TextStyle(fontSize: 12)),
          ],
        ),
      );
    }
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      children: legendItems,
    );
  }

  @override
  Widget build(BuildContext context) {
    return GradientScaffold(
      appBar: GlassAppBar(
        title: 'Прогресс измерений',
        baseColor: Colors.purple,
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                children: [
                  // Выбор категорий (чипсы)
                  Container(
                    constraints: const BoxConstraints(maxHeight: 140),
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 2.0,
                        runSpacing: 1.0,
                        children: [
                          ..._categories.map((cat) {
                            final isSelected = _selectedCategoryIds.contains(cat.id);
                            return ChoiceChip(
                              label: Text(
                                cat.name,
                                style: const TextStyle(fontSize: 10),
                              ),
                              selected: isSelected,
                              onSelected: (_) => _toggleCategory(cat.id),
                              selectedColor: Colors.purple.shade100,
                              backgroundColor:
                                  Theme.of(context).colorScheme.surfaceContainerHighest,
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              labelStyle: TextStyle(
                                fontSize: 10,
                                color: isSelected
                                    ? const Color(0xFF3E2751)   // тёмный фиолетовый
                                    : Theme.of(context).colorScheme.onSurface.withAlpha(200),
                              ),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            );
                          }),
                          if (_selectedCategoryIds.isNotEmpty)
                            ActionChip(
                              label: const Text(
                                'Сбросить все',
                                style: TextStyle(fontSize: 11),
                              ),
                              onPressed: _clearAllCategories,
                              backgroundColor: Colors.red.shade100,
                              labelStyle: const TextStyle(
                                color: Color(0xFF7A1C1C),  // тёмный красный
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),

                  // Выбор диапазона дат
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _selectStartDate,
                          child: Text(
                            _startDate == null
                                ? 'Дата от'
                                : DateFormat('dd.MM.yyyy').format(_startDate!),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _selectEndDate,
                          child: Text(
                            _endDate == null
                                ? 'Дата до'
                                : DateFormat('dd.MM.yyyy').format(_endDate!),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: _clearDateRange,
                        tooltip: 'Сбросить диапазон',
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // График
                  Expanded(
                    child: _selectedCategoryIds.isEmpty
                        ? const Center(
                            child: Text(
                              'Выберите категории для отображения',
                              style: TextStyle(fontSize: 16),
                            ),
                          )
                        : _chartLines.isEmpty
                            ? const Center(
                                child: Text(
                                  'Нет данных для выбранных категорий в указанном диапазоне',
                                  textAlign: TextAlign.center,
                                ),
                              )
                            : LineChart(
                                LineChartData(
                                  lineBarsData: _chartLines,
                                  titlesData: FlTitlesData(
                                    bottomTitles: AxisTitles(
                                      sideTitles: SideTitles(
                                        showTitles: true,
                                        interval: 1,
                                        getTitlesWidget: (value, meta) {
                                          final index = value.toInt();
                                          if (value != index.toDouble()) return const Text('');
                                          if (index < 0 || index >= _allDates.length) return const Text('');
                                          // Показываем подпись только если индекс кратен интервалу
                                          if (index % _xLabelsInterval != 0) return const Text('');
                                          return Padding(
                                            padding: const EdgeInsets.only(top: 8.0),
                                            child: Text(
                                              DateFormat('dd.MM').format(_allDates[index]),
                                              style: const TextStyle(fontSize: 10),
                                            ),
                                          );
                                        },
                                        reservedSize: 30,
                                      ),
                                    ),
                                    leftTitles: AxisTitles(
                                      sideTitles: SideTitles(
                                        showTitles: true,
                                        getTitlesWidget: (value, meta) =>
                                            Text(value.toStringAsFixed(1)),
                                        reservedSize: 40,
                                      ),
                                    ),
                                    topTitles: const AxisTitles(
                                        sideTitles: SideTitles(showTitles: false)),
                                    rightTitles: const AxisTitles(
                                        sideTitles: SideTitles(showTitles: false)),
                                  ),
                                  gridData: const FlGridData(show: true),
                                  borderData: FlBorderData(
                                    show: true,
                                    border: Border.all(
                                      color: Theme.of(context).colorScheme.outline,
                                      width: 1,
                                    ),
                                  ),
                                  // Tooltip при касании
                                  lineTouchData: LineTouchData(
                                    enabled: true,
                                    touchTooltipData: LineTouchTooltipData(
                                      getTooltipItems: (touchedSpots) {
                                        return touchedSpots.asMap().entries.map((entry) {
                                          final isFirst = entry.key == 0;
                                          final spot = entry.value;

                                          final lineIndex = spot.barIndex;
                                          final catId = _activeCategoryIds[lineIndex];
                                          final catName = firstWhereOrNull(
                                                _categories,
                                                (c) => c.id == catId,
                                              )?.name ??
                                              '?';

                                          final valueStr = spot.y.toStringAsFixed(1);

                                          if (isFirst) {
                                            // Дата только в первом tooltip.
                                            final date = _getDateForIndex(spot.spotIndex);
                                            final dateStr = date != null
                                                ? DateFormat('dd.MM.yyyy').format(date)
                                                : '';
                                            return LineTooltipItem(
                                              '$catName\n$dateStr\n$valueStr',
                                              const TextStyle(color: Colors.white),
                                            );
                                          } else {
                                            return LineTooltipItem(
                                              '$catName\n$valueStr',
                                              const TextStyle(color: Colors.white),
                                            );
                                          }
                                        }).toList();
                                      },
                                    ),
                                  ),
                                ),
                              ),
                  ),
                  const SizedBox(height: 16),
                  // Легенда
                  _buildLegend(),
                  const SizedBox(height: 8),
                ],
              ),
            ),
    );
  }

  // Вспомогательный метод для получения даты по индексу
  DateTime? _getDateForIndex(int index) {
    if (index >= 0 && index < _allDates.length) {
      return _allDates[index];
    }
    return null;
  }
}