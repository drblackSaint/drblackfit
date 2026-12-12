import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:fl_chart/fl_chart.dart';
import '../data/workout_entry.dart';
import 'gradient_scaffold.dart';
import 'package:provider/provider.dart';
import '../repositories/app_data_store.dart';
import '../widgets/glass_app_bar.dart';
import '../utils/calorie_calculator.dart';
import '../utils/store_call.dart';
import '../utils/label_sort.dart';
import '../utils/iterable_lookup.dart';
import '../constants.dart';
import 'pr_dashboard_screen.dart';

class ProgressChartScreen extends StatefulWidget {
  final int? initialExerciseId;
  const ProgressChartScreen({
    super.key,
    this.initialExerciseId,
  });

  @override
  State<ProgressChartScreen> createState() => _ProgressChartScreenState();
}

class _ProgressChartScreenState extends State<ProgressChartScreen> {
  late AppDataStore _store;
  List<WorkoutEntry> _workoutEntries = [];
  List<String> _exerciseNames = [];
  Map<int, String> _exerciseIdToName = {};
  Map<int, bool> _exerciseIsCardio = {};
  int? _selectedExerciseId;
  int? _initialExerciseId;

  bool _showWeight = true;
  bool _showSets = false;
  bool _showReps = false;
  bool _showTonnage = false;
  bool _showOneRM = false;
  bool _showFiveRM = false;

  List<FlSpot> _weightSpots = [];
  List<FlSpot> _setsSpots = [];
  List<FlSpot> _repsSpots = [];
  List<FlSpot> _tonnageSpots = [];
  List<FlSpot> _oneRMsp = [];
  List<FlSpot> _fiveRMsp = [];

  bool _isLoading = true;
  List<String> _xLabels = [];
  int _xLabelsInterval = 1;

  /// Флаг: первый ли это запуск `_loadData()`. Используется, чтобы
  /// применить `_initialExerciseId` только один раз — при открытии экрана.
  /// При последующих обновлениях store выбранное пользователем упражнение
  /// должно оставаться неизменным.
  bool _firstLoad = true;

  // Снимки версий store. Пропускаем `_onStoreChanged`, если ни одна
  // из релевантных групп не менялась — это избавляет от полного
  // O(N)-пересчёта на каждый `notifyListeners` (например, при
  // `switchProfile`, изменении настроек, миграциях и т.д.).
  int _lastWorkoutsVersion = -1;
  int _lastExercisesVersion = -1;
  int _lastCategoriesVersion = -1;
  int _lastSettingsVersion = -1;
  int _lastCurrentProfileId = -1;

  // Диапазон дат
  DateTime? _startDate;
  DateTime? _endDate;

  @override
  void initState() {
    super.initState();
    _initialExerciseId = widget.initialExerciseId;
    _store = Provider.of<AppDataStore>(context, listen: false);
    _store.addListener(_onStoreChanged);
    _init();
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  Future<void> _init() async {
    await _loadData();
    await _refreshChartData();
    if (mounted) setState(() => _isLoading = false);
  }

  void _onStoreChanged() {
    if (!mounted) return;

    final profileChanged = _lastCurrentProfileId != _store.currentProfileId;
    final needDataReload = profileChanged ||
        _lastWorkoutsVersion != _store.workoutsVersion ||
        _lastExercisesVersion != _store.exercisesVersion ||
        _lastCategoriesVersion != _store.categoriesVersion;
    final needSettingsReload = profileChanged ||
        _lastSettingsVersion != _store.settingsVersion;

    if (!needDataReload && !needSettingsReload) return;

    _reloadIfNeeded(needDataReload, needSettingsReload);
  }

  Future<void> _reloadIfNeeded(bool dataChanged, bool settingsChanged) async {
    if (dataChanged) {
      await _loadData();
      await _refreshChartData();
    } else if (settingsChanged) {
      _loadSettings();
      if (mounted) setState(() {});
    }
  }

  Future<void> _loadData() async {
    _lastWorkoutsVersion = _store.workoutsVersion;
    _lastExercisesVersion = _store.exercisesVersion;
    _lastCategoriesVersion = _store.categoriesVersion;
    _lastCurrentProfileId = _store.currentProfileId;

    _workoutEntries = _store.workouts;
    final exercises = _store.exercises;
    // Единственный источник правила «кардио = категория с cardio == 1» —
    // геттер store; локальная копия разошлась бы с ним при правках.
    _exerciseIsCardio = _store.exerciseIsCardioMap;
    _exerciseIdToName = {};
    _exerciseNames = [];
    for (final e in exercises) {
      // Кардио не попадает в dropdown выбора упражнения — на графике
      // для него нет силовых метрик (см. progress_chart_screen_test).
      if (_exerciseIsCardio[e.id] ?? false) continue;
      _exerciseIdToName[e.id] = e.name;
      _exerciseNames.add(e.name);
    }
    // Сортируем список
    _exerciseNames.sort(compareByLabel); 

    // Если выбранное упражнение больше не существует (удалено) — сбрасываем.
    if (_selectedExerciseId != null &&
        !_exerciseIdToName.containsKey(_selectedExerciseId)) {
      _selectedExerciseId = null;
    }

    // `_initialExerciseId` применяем только при первой загрузке.
    // При последующих вызовах `_loadData` (после notifyListeners)
    // выбор пользователя не трогаем.
    if (_firstLoad) {
      if (_initialExerciseId != null &&
          _exerciseIdToName.containsKey(_initialExerciseId)) {
        _selectedExerciseId = _initialExerciseId;
      }
      _firstLoad = false;
    }

    _loadSettings();
  }

  void _loadSettings() {
    _lastSettingsVersion = _store.settingsVersion;
    final settings = _store.settings;
    if (settings != null) {
      _showWeight = settings.showWeight;
      _showSets = settings.showSets;
      _showReps = settings.showReps;
      _showTonnage = settings.showTonnage;
      _showOneRM = settings.showOneRM;
      _showFiveRM = settings.showFiveRM;
    }
  }

  Future<void> _saveFilterState() async {
    await safeStoreCall<void>(
      context: context,
      action: 'сохранить настройки графика',
      call: () => _store.saveChartFilterState(
        showWeight: _showWeight,
        showSets: _showSets,
        showReps: _showReps,
        showTonnage: _showTonnage,
        showOneRM: _showOneRM,
        showFiveRM: _showFiveRM,
      ),
    );
  }

  Future<void> _refreshChartData() async {
    if (!mounted) return;
    final Map<String, DateTime> dateCache = {};
    for (final entry in _workoutEntries) {
      if (!dateCache.containsKey(entry.date)) {
        dateCache[entry.date] = DateTime.parse(entry.date);
      }
    }

    final executedEntries = _workoutEntries
        .where((e) =>
            e.isExec == true && !(_exerciseIsCardio[e.exerciseId] ?? false))
        .toList();

    final dateFiltered = executedEntries.where((entry) {
      final entryDate = dateCache[entry.date]!;
      if (_startDate != null && entryDate.isBefore(_startDate!)) return false;
      if (_endDate != null && entryDate.isAfter(_endDate!)) return false;
      return true;
    }).toList();

    List<WorkoutEntry> filteredEntries;
    if (_selectedExerciseId == null) {
      filteredEntries = dateFiltered;
    } else {
      filteredEntries = dateFiltered
          .where((entry) => entry.exerciseId == _selectedExerciseId)
          .toList();
    }

    if (filteredEntries.isEmpty) {
      _clearSpots();
      return;
    }

    final Map<String, List<WorkoutEntry>> groupedByDate = {};
    for (final entry in filteredEntries) {
      groupedByDate.putIfAbsent(entry.date, () => []).add(entry);
    }

    final sortedDates = groupedByDate.keys.toList()..sort();
    _xLabels = sortedDates;

    const maxLabels = 10;
    if (_xLabels.length > maxLabels) {
      _xLabelsInterval = (_xLabels.length / maxLabels).ceil();
    } else {
      _xLabelsInterval = 1;
    }

    final weightSpots = <FlSpot>[];
    final setsSpots = <FlSpot>[];
    final repsSpots = <FlSpot>[];
    final tonnageSpots = <FlSpot>[];
    final oneRMsp = <FlSpot>[];
    final fiveRMsp = <FlSpot>[];

    for (int i = 0; i < sortedDates.length; i++) {
      final date = sortedDates[i];
      final entriesOnDate = groupedByDate[date]!;
      double avgWeight = 0;
      double avgSets = 0;
      double avgReps = 0;
      double totalTonnage = 0;
      int totalReps = 0;
      int totalSets = 0;
      double sum1RM = 0;
      double sum5RM = 0;
      int count = 0;

      if (entriesOnDate.isNotEmpty) {
        count = entriesOnDate.length;

        for (var e in entriesOnDate) {
          final tonnage = e.weight * e.reps * e.sets;
          totalTonnage += tonnage;
          totalReps += e.reps * e.sets;
          totalSets += e.sets;

          // Расчет 1ПМ и 5ПМ
          final oneRM = CalorieCalculator.calculate1RM(e.weight, e.reps);
          final fiveRM = CalorieCalculator.calculate5RM(e.weight, e.reps);
          sum1RM += oneRM;
          sum5RM += fiveRM;
        }

        // Средневзвешенный вес на одно повторение
        avgWeight = totalReps > 0 ? totalTonnage / totalReps : 0;

        // Среднее количество повторов в одном подходе
        avgReps = totalSets > 0 ? totalReps / totalSets : 0;

        if (_selectedExerciseId != null) {
          // Конкретное упражнение — общее количество подходов
          avgSets = totalSets.toDouble();
        } else {
          // Вся тренировка — среднее количество подходов на одно упражнение
          final uniqueExercisesCount =
              entriesOnDate.map((e) => e.exerciseId).toSet().length;
          avgSets =
              uniqueExercisesCount > 0 ? totalSets / uniqueExercisesCount : 0;
        }
      }

      weightSpots.add(FlSpot(i.toDouble(), avgWeight));
      setsSpots.add(FlSpot(i.toDouble(), avgSets));
      repsSpots.add(FlSpot(i.toDouble(), avgReps));
      tonnageSpots.add(FlSpot(i.toDouble(), totalTonnage));
      oneRMsp.add(FlSpot(i.toDouble(), count > 0 ? sum1RM / count : 0));
      fiveRMsp.add(FlSpot(i.toDouble(), count > 0 ? sum5RM / count : 0));
    }

    setState(() {
      _weightSpots = weightSpots;
      _setsSpots = setsSpots;
      _repsSpots = repsSpots;
      _tonnageSpots = tonnageSpots;
      _oneRMsp = oneRMsp;
      _fiveRMsp = fiveRMsp;
    });
  }

  void _clearSpots() {
    setState(() {
      _weightSpots = [];
      _setsSpots = [];
      _repsSpots = [];
      _tonnageSpots = [];
      _oneRMsp = [];
      _fiveRMsp = [];
    });
  }

  Widget _buildLegend() {
    final legendItems = <Widget>[];
    if (_showWeight && _weightSpots.isNotEmpty) {
      legendItems.add(_legendItem(Colors.blue, 'Ср. вес/повтор (кг)'));
    }
    if (_showSets && _setsSpots.isNotEmpty) {
      legendItems.add(_legendItem(
        Colors.green,
        _selectedExerciseId != null ? 'Подходы (всего)' : 'Ср. подходов/упр.',
      ));
    }
    if (_showReps && _repsSpots.isNotEmpty) {
      legendItems.add(_legendItem(Colors.orange, 'Ср. повторов/подход'));
    }
    if (_showTonnage && _tonnageSpots.isNotEmpty) {
      legendItems.add(_legendItem(Colors.purple, 'Тоннаж (кг)'));
    }
    if (_showOneRM && _oneRMsp.isNotEmpty) {
      legendItems.add(_legendItem(Colors.red, '1ПМ (кг)'));
    }
    if (_showFiveRM && _fiveRMsp.isNotEmpty) {
      legendItems.add(_legendItem(Colors.brown, '5ПМ (кг)'));
    }
    if (legendItems.isEmpty) {
      return const SizedBox.shrink();
    }
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      alignment: WrapAlignment.center,
      children: legendItems,
    );
  }

  Widget _legendItem(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 12, height: 12, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(fontSize: 10),
        ),
      ],
    );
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
      await _refreshChartData();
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
      await _refreshChartData();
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
    _refreshChartData().then((_) {
      if (mounted) setState(() => _isLoading = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // Для выбранных чипсов фон всегда пастельный (blue.shade100 и т.п.),
    // поэтому текст должен быть тёмным в обеих темах. Для невыбранных —
    // onSurface темы.
    Color chipTextColor(bool selected) =>
        selected ? const Color(0xFF1A1A1A) : colorScheme.onSurface;

    return GradientScaffold(
      appBar: GlassAppBar(
        title: 'Прогресс упражнений',
        baseColor: Colors.teal,
        elevation: 0,
        actions: [
          IconButton(
            key: const Key('progressRecordsButton'),
            tooltip: 'Рекорды',
            icon: const Icon(Icons.emoji_events),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PrDashboardScreen(
                  initialExerciseId: _selectedExerciseId,
                ),
              ),
            ),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                children: [
                  DropdownButtonFormField<String>(
                    style: TextStyle(
                      fontSize: 14,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Упражнение',
                      border: OutlineInputBorder(),
                    ),
                    isExpanded: true,
                    initialValue: _selectedExerciseId == null
                        ? 'Все упражнения'
                        : _exerciseIdToName[_selectedExerciseId],
                    items: [
                      DropdownMenuItem<String>(
                        value: 'Все упражнения',
                        child: Text(
                          'Все упражнения',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                      ..._exerciseNames.map((name) {
                        return DropdownMenuItem<String>(
                          value: name,
                          child: Text(
                            name,
                            style: TextStyle(
                              fontSize: 14,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                            overflow: TextOverflow.ellipsis,
                            softWrap: false,
                          ),
                        );
                      }),
                    ],
                    onChanged: (newValue) async {
                      if (newValue == 'Все упражнения') {
                        setState(() {
                          _selectedExerciseId = null;
                          _isLoading = true;
                        });
                      } else if (newValue != null) {
                        // Упражнение могло исчезнуть, пока открыт список:
                        // тогда выбор — «Все упражнения», а не мёртвый id.
                        // `_isLoading` пересоздаёт поле: `DropdownButtonFormField`
                        // не должен остаться со значением вне `items`.
                        final match = firstWhereOrNull(
                          _exerciseIdToName.entries,
                          (e) => e.value == newValue,
                        );
                        setState(() {
                          _selectedExerciseId = match?.key;
                          _isLoading = true;
                        });
                      }
                      await _refreshChartData();
                      if (!mounted) return;
                      setState(() => _isLoading = false);
                    },
                  ),
                  const SizedBox(height: 16),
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
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    alignment: WrapAlignment.center,
                    children: [
                      FilterChip(
                        label: const Text('Вес'),
                        selected: _showWeight,
                        onSelected: (selected) {
                          setState(() => _showWeight = selected);
                          _saveFilterState();
                        },
                        selectedColor: Colors.blue.shade100,
                        labelStyle: TextStyle(
                          fontSize: 10,
                          color: chipTextColor(_showWeight),
                        ),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                      ),
                      FilterChip(
                        label: const Text('Подходы'),
                        selected: _showSets,
                        onSelected: (selected) {
                          setState(() => _showSets = selected);
                          _saveFilterState();
                        },
                        selectedColor: Colors.green.shade100,
                        labelStyle: TextStyle(
                          fontSize: 10,
                          color: chipTextColor(_showSets),
                        ),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                      ),
                      FilterChip(
                        label: const Text('Повторения'),
                        selected: _showReps,
                        onSelected: (selected) {
                          setState(() => _showReps = selected);
                          _saveFilterState();
                        },
                        selectedColor: Colors.orange.shade100,
                        labelStyle: TextStyle(
                          fontSize: 10,
                          color: chipTextColor(_showReps),
                        ),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                      ),
                      FilterChip(
                        label: const Text('Тоннаж'),
                        selected: _showTonnage,
                        onSelected: (selected) {
                          setState(() => _showTonnage = selected);
                          _saveFilterState();
                        },
                        selectedColor: Colors.purple.shade100,
                        labelStyle: TextStyle(
                          fontSize: 10,
                          color: chipTextColor(_showTonnage),
                        ),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                      ),
                      FilterChip(
                        label: const Text('1ПМ'),
                        selected: _showOneRM,
                        onSelected: (selected) {
                          setState(() => _showOneRM = selected);
                          _saveFilterState();
                        },
                        selectedColor: Colors.red.shade100,
                        labelStyle: TextStyle(
                          fontSize: 10,
                          color: chipTextColor(_showOneRM),
                        ),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                      ),
                      FilterChip(
                        label: const Text('5ПМ'),
                        selected: _showFiveRM,
                        onSelected: (selected) {
                          setState(() => _showFiveRM = selected);
                          _saveFilterState();
                        },
                        selectedColor: Colors.brown.shade100,
                        labelStyle: TextStyle(
                          fontSize: 10,
                          color: chipTextColor(_showFiveRM),
                        ),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Expanded(
                    child: _buildChart(),
                  ),
                  const SizedBox(height: 16),
                  _buildLegend(),
                  const SizedBox(height: 8),
                ],
              ),
            ),
    );
  }

  Widget _buildChart() {
    final List<LineChartBarData> bars = [];
    final List<String> metricLabels = [];

    if (_showWeight && _weightSpots.isNotEmpty) {
      bars.add(LineChartBarData(
        spots: _weightSpots,
        isCurved: true,
        color: Colors.blue,
        barWidth: 3,
        isStrokeCapRound: true,
        dotData: FlDotData(show: true),
        belowBarData: BarAreaData(show: false),
      ));
      metricLabels.add('Ср. вес/повтор (кг)');
    }
    if (_showSets && _setsSpots.isNotEmpty) {
      bars.add(LineChartBarData(
        spots: _setsSpots,
        isCurved: true,
        color: Colors.green,
        barWidth: 3,
        isStrokeCapRound: true,
        dotData: FlDotData(show: true),
        belowBarData: BarAreaData(show: false),
      ));
      metricLabels.add(_selectedExerciseId != null
          ? 'Подходы (всего)'
          : 'Ср. подходов/упр.');
    }
    if (_showReps && _repsSpots.isNotEmpty) {
      bars.add(LineChartBarData(
        spots: _repsSpots,
        isCurved: true,
        color: Colors.orange,
        barWidth: 3,
        isStrokeCapRound: true,
        dotData: FlDotData(show: true),
        belowBarData: BarAreaData(show: false),
      ));
      metricLabels.add('Ср. повторов/подход');
    }
    if (_showTonnage && _tonnageSpots.isNotEmpty) {
      bars.add(LineChartBarData(
        spots: _tonnageSpots,
        isCurved: true,
        color: Colors.purple,
        barWidth: 3,
        isStrokeCapRound: true,
        dotData: FlDotData(show: true),
        belowBarData: BarAreaData(show: false),
      ));
      metricLabels.add('Тоннаж (кг)');
    }
    if (_showOneRM && _oneRMsp.isNotEmpty) {
      bars.add(LineChartBarData(
        spots: _oneRMsp,
        isCurved: true,
        color: Colors.red,
        barWidth: 3,
        isStrokeCapRound: true,
        dotData: FlDotData(show: true),
        belowBarData: BarAreaData(show: false),
      ));
      metricLabels.add('1ПМ (кг)');
    }
    if (_showFiveRM && _fiveRMsp.isNotEmpty) {
      bars.add(LineChartBarData(
        spots: _fiveRMsp,
        isCurved: true,
        color: Colors.brown,
        barWidth: 3,
        isStrokeCapRound: true,
        dotData: FlDotData(show: true),
        belowBarData: BarAreaData(show: false),
      ));
      metricLabels.add('5ПМ (кг)');
    }

    if (bars.isEmpty) {
      return const Center(child: Text('Нет данных для отображения'));
    }

    return LineChart(
      LineChartData(
        lineBarsData: bars,
        titlesData: FlTitlesData(
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: 1,
              getTitlesWidget: (value, meta) {
                final index = value.toInt();
                if (value != index.toDouble()) return const Text('');
                if (index < 0 || index >= _xLabels.length) {
                  return const Text('');
                }
                if (index % _xLabelsInterval != 0) return const Text('');
                try {
                  return Padding(
                    padding: const EdgeInsets.only(top: 8.0),
                    child: Text(
                      DateFormat('dd.MM')
                          .format(DateTime.parse(_xLabels[index])),
                      style: const TextStyle(fontSize: 10),
                    ),
                  );
                } catch (_) {
                  return const Text('');
                }
              },
              reservedSize: 30,
            ),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, meta) =>
                  Text(value.toStringAsFixed(0)),
              reservedSize: 40,
            ),
          ),
          topTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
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
          enabled: true,
          touchTooltipData: LineTouchTooltipData(
            getTooltipItems: (touchedSpots) {
              return touchedSpots.asMap().entries.map((entry) {
                final isFirst = entry.key == 0;
                final spot = entry.value;

                final metricLabel =
                    (spot.barIndex >= 0 && spot.barIndex < metricLabels.length)
                        ? metricLabels[spot.barIndex]
                        : '';

                String dateStr = '';
                if (isFirst) {
                  final index = spot.spotIndex;
                  if (index >= 0 && index < _xLabels.length) {
                    try {
                      dateStr = DateFormat('dd.MM.yyyy')
                          .format(DateTime.parse(_xLabels[index]));
                    } catch (_) {
                      dateStr = '';
                    }
                  }
                }

                final yValue = spot.y.toDouble();
                final valueStr = yValue.toStringAsFixed(1);

                if (isFirst) {
                  return LineTooltipItem(
                    '$dateStr\n$metricLabel\n$valueStr',
                    const TextStyle(color: Colors.white),
                  );
                } else {
                  return LineTooltipItem(
                    '$metricLabel\n$valueStr',
                    const TextStyle(color: Colors.white),
                  );
                }
              }).toList();
            },
          ),
        ),
      ),
    );
  }
}