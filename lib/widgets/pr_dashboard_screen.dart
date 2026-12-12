import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/workout_entry.dart';
import '../repositories/app_data_store.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../utils/label_sort.dart';
import '../utils/pluralize.dart';
import '../utils/pr_format.dart';
import '../utils/pr_records.dart';
import 'empty_state.dart';
import 'gradient_scaffold.dart';
import 'glass_app_bar.dart';
import 'journal_screen.dart';
import 'record_dynamics_chart.dart';

/// Экран личных рекордов по силовым упражнениям.
///
/// Данные только читаются: рекорды пересчитываются из `store.workouts` и не
/// сохраняются в JSON/backup/export.
class PrDashboardScreen extends StatefulWidget {
  final int? initialExerciseId;

  const PrDashboardScreen({super.key, this.initialExerciseId});

  @override
  State<PrDashboardScreen> createState() => _PrDashboardScreenState();
}

class _PrDashboardScreenState extends State<PrDashboardScreen> {
  late AppDataStore _store;

  List<WorkoutEntry> _workouts = [];
  Map<int, String> _exerciseIdToName = {};
  Map<int, bool> _exerciseIsCardio = {};
  PersonalRecords _records = const PersonalRecords(
    history: {},
    latest: {},
    bestOverall: {},
  );

  int? _selectedExerciseId;

  /// Метрика, выбранная для графика динамики.
  PrMetric _chartMetric = PrMetric.oneRm;
  bool _firstLoad = true;
  bool _hasCompletedStrengthInput = false;

  int _lastWorkoutsVersion = -1;
  int _lastExercisesVersion = -1;
  int _lastCategoriesVersion = -1;
  int _lastCurrentProfileId = -1;

  @override
  void initState() {
    super.initState();
    _store = Provider.of<AppDataStore>(context, listen: false);
    _store.addListener(_onStoreChanged);
    _loadData();
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (!mounted) return;
    final profileChanged = _lastCurrentProfileId != _store.currentProfileId;
    if (!profileChanged &&
        _lastWorkoutsVersion == _store.workoutsVersion &&
        _lastExercisesVersion == _store.exercisesVersion &&
        _lastCategoriesVersion == _store.categoriesVersion) {
      return;
    }
    _loadData();
    setState(() {});
  }

  void _loadData() {
    _lastWorkoutsVersion = _store.workoutsVersion;
    _lastExercisesVersion = _store.exercisesVersion;
    _lastCategoriesVersion = _store.categoriesVersion;
    _lastCurrentProfileId = _store.currentProfileId;

    _workouts = _store.workouts;
    _exerciseIsCardio = _store.exerciseIsCardioMap;
    _exerciseIdToName = {
      for (final exercise in _store.exercises) exercise.id: exercise.name,
    };

    _hasCompletedStrengthInput = _workouts.any(
      (w) => w.isExec && !(_exerciseIsCardio[w.exerciseId] ?? false),
    );

    _records = buildPersonalRecords(
      workouts: _workouts,
      isCardio: _exerciseIsCardio,
    );

    if (_firstLoad) {
      _firstLoad = false;
      final initial = widget.initialExerciseId;
      if (initial != null &&
          _exerciseIdToName.containsKey(initial) &&
          !(_exerciseIsCardio[initial] ?? false)) {
        _selectedExerciseId = initial;
      }
    }

    if (_selectedExerciseId != null &&
        (!_exerciseIdToName.containsKey(_selectedExerciseId) ||
            (_exerciseIsCardio[_selectedExerciseId] ?? false))) {
      _selectedExerciseId = null;
    }
  }

  List<int> get _strengthExerciseIds {
    final ids =
        _exerciseIdToName.entries
            .where((entry) => !(_exerciseIsCardio[entry.key] ?? false))
            .map((entry) => entry.key)
            .toList()
          ..sort(
            (a, b) => compareByLabel(
              _exerciseIdToName[a] ?? '',
              _exerciseIdToName[b] ?? '',
            ),
          );
    return ids;
  }

  List<PrRecord> get _visibleHistory {
    final selected = _selectedExerciseId;
    final records = selected == null
        ? _records.history.values.expand((items) => items).toList()
        : (_records.history[selected] ?? const <PrRecord>[]);
    return records.toList()..sort((a, b) {
      final byDate = b.date.compareTo(a.date);
      if (byDate != 0) return byDate;
      final byOrder = b.order.compareTo(a.order);
      if (byOrder != 0) return byOrder;
      return b.workoutEntryId.compareTo(a.workoutEntryId);
    });
  }

  Map<PrMetric, PrRecord> get _visibleLatest {
    final selected = _selectedExerciseId;
    if (selected == null) return _records.bestOverall;
    return _records.latest[selected] ?? const <PrMetric, PrRecord>{};
  }

  int get _visibleRecordCount {
    final selected = _selectedExerciseId;
    if (selected == null) return _records.totalRecords;
    return _records.history[selected]?.length ?? 0;
  }

  String? get _visibleLatestDate {
    final selected = _selectedExerciseId;
    if (selected != null) {
      final history = _records.history[selected];
      return history == null || history.isEmpty ? null : history.last.date;
    }
    return _records.latestDate;
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final typo = AppTypography.of(context);

    return GradientScaffold(
      appBar: GlassAppBar(
        title: 'Рекорды',
        baseColor: Colors.amber,
        elevation: 0,
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            sliver: SliverToBoxAdapter(
              child: DropdownButtonFormField<int>(
                key: const Key('prExerciseFilter'),
                initialValue: _selectedExerciseId ?? -1,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Упражнение',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem<int>(
                    value: -1,
                    child: Text('Все упражнения'),
                  ),
                  ..._strengthExerciseIds.map(
                    (id) => DropdownMenuItem<int>(
                      value: id,
                      child: Text(
                        _exerciseIdToName[id] ?? '?',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() {
                    _selectedExerciseId = value == -1 ? null : value;
                  });
                },
              ),
            ),
          ),
          if (_records.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _buildGlobalEmptyState(),
            )
          else ...[
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(child: _buildSummary(context, colors, typo)),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              sliver: SliverToBoxAdapter(
                child: _buildDynamics(context, colors, typo),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              sliver: SliverToBoxAdapter(
                child: Text(
                  'История рекордов',
                  style: TextStyle(
                    fontSize: typo.entryTitle,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            if (_visibleHistory.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.emoji_events_outlined,
                  title: 'Пока нет рекордов',
                  message:
                      'У этого упражнения ещё нет выполненных записей '
                      'с весом, повторениями и подходами.',
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                sliver: SliverList(
                  // Тот же ключ, что был у прежнего списка: на него
                  // опираются существующие тесты.
                  key: const Key('prHistoryList'),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => Padding(
                      padding: EdgeInsets.only(
                        bottom: index == _visibleHistory.length - 1 ? 0 : 8,
                      ),
                      child: _buildHistoryTile(
                        context,
                        _visibleHistory[index],
                        colors,
                        typo,
                      ),
                    ),
                    childCount: _visibleHistory.length,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildSummary(
    BuildContext context,
    AppColors colors,
    AppTypography typo,
  ) {
    final selected = _selectedExerciseId;
    final count = _visibleRecordCount;
    final latestDate = _visibleLatestDate;
    final summary = selected == null
        ? '${_records.latest.length} '
              '${pluralRu(_records.latest.length, 'упражнение', 'упражнения', 'упражнений')}'
              ' · $count ${pluralRu(count, 'рекорд', 'рекорда', 'рекордов')}'
              '${latestDate == null ? '' : ' · последний ${_formatDate(latestDate)}'}'
        : '$count ${pluralRu(count, 'рекорд', 'рекорда', 'рекордов')}'
              '${latestDate == null ? '' : ' · последний ${_formatDate(latestDate)}'}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          summary,
          style: TextStyle(
            fontSize: typo.entryDetails,
            color: colors.neutralBorder,
          ),
        ),
        const SizedBox(height: 12),
        // Каждая метрика — на всю ширину: на узком экране плитки в ряд
        // сжимались бы до нечитаемого вида.
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildMetricCard(context, PrMetric.oneRm, colors, typo),
            const SizedBox(height: 8),
            _buildMetricCard(context, PrMetric.weight, colors, typo),
            const SizedBox(height: 8),
            _buildMetricCard(context, PrMetric.tonnage, colors, typo),
          ],
        ),
      ],
    );
  }

  /// Секция «Динамика»: переключатель метрики и график по выбранному
  /// упражнению. Для «Все упражнения» график не имеет смысла — подсказка,
  /// а чипы метрики скрыты.
  Widget _buildDynamics(
    BuildContext context,
    AppColors colors,
    AppTypography typo,
  ) {
    final selected = _selectedExerciseId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Динамика',
          style: TextStyle(
            fontSize: typo.entryTitle,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        if (selected == null)
          Text(
            'Выберите упражнение, чтобы увидеть динамику рекордов.',
            style: TextStyle(
              fontSize: typo.entryDetails,
              color: colors.neutralBorder,
            ),
          )
        else ...[
          Wrap(
            spacing: 8,
            children: [
              for (final metric in PrMetric.values)
                ChoiceChip(
                  label: Text(_metricChipTitle(metric)),
                  selected: _chartMetric == metric,
                  onSelected: (_) => setState(() => _chartMetric = metric),
                ),
            ],
          ),
          const SizedBox(height: 8),
          RecordDynamicsChart(
            records: recordsForMetric(
              _records.history[selected] ?? const [],
              _chartMetric,
            ),
            metric: _chartMetric,
            onRecordTap: (record) =>
                _openWorkout(context, record.workoutEntryId),
          ),
        ],
      ],
    );
  }

  String _metricChipTitle(PrMetric metric) => switch (metric) {
    PrMetric.oneRm => '1ПМ',
    PrMetric.weight => 'Подход',
    PrMetric.tonnage => 'Тоннаж',
  };

  Widget _buildMetricCard(
    BuildContext context,
    PrMetric metric,
    AppColors colors,
    AppTypography typo,
  ) {
    final record = _visibleLatest[metric];
    final (label, icon) = switch (metric) {
      PrMetric.oneRm => ('1ПМ', Icons.emoji_events),
      PrMetric.weight => ('Лучший подход', Icons.fitness_center),
      PrMetric.tonnage => ('Тоннаж', Icons.scale),
    };
    final valueText = record == null ? '—' : _formatMetric(metric, record);
    final exercise = record == null
        ? 'Нет данных'
        : (_selectedExerciseId == null
              ? '${_exerciseIdToName[record.exerciseId] ?? '?'} · '
                    '${_formatDate(record.date)}'
              : _formatDate(record.date));

    return SizedBox(
      key: Key('prMetricCard_${metric.name}'),
      width: double.infinity,
      child: Semantics(
        label: '$label: $valueText, $exercise',
        button: record != null,
        child: Card(
          margin: EdgeInsets.zero,
          // InkWell — внутри Card: иначе всплеск нажатия рисуется на Material
          // страницы (под карточкой) и визуального отклика не видно.
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: record == null
                ? null
                : () => _openWorkout(context, record.workoutEntryId),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 18, color: colors.warningText),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          label,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    valueText,
                    style: TextStyle(
                      fontSize: typo.entryTitle,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    exercise,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: typo.entryDetails,
                      color: colors.neutralBorder,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Открывает журнал тренировок на конкретной записи.
  ///
  /// Пуш, а не `pop` + `push`: «Рекорды» остаются под журналом, поэтому
  /// кнопка «Назад» возвращает именно сюда.
  void _openWorkout(BuildContext context, int workoutEntryId) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => JournalScreen(initialWorkoutEntryId: workoutEntryId),
      ),
    );
  }

  Widget _buildHistoryTile(
    BuildContext context,
    PrRecord record,
    AppColors colors,
    AppTypography typo,
  ) {
    final (label, icon) = switch (record.metric) {
      PrMetric.oneRm => ('1ПМ', Icons.emoji_events),
      PrMetric.weight => ('Лучший подход', Icons.fitness_center),
      PrMetric.tonnage => ('Тоннаж', Icons.scale),
    };
    final exercise = _selectedExerciseId == null
        ? '${_exerciseIdToName[record.exerciseId] ?? '?'} · '
        : '';
    final title = '$exercise$label';
    final delta = record.previousValue == null
        ? 'первый'
        : '${record.value - record.previousValue! >= 0 ? '+' : ''}'
              '${(record.value - record.previousValue!).toStringAsFixed(1)} кг';

    return Semantics(
      button: true,
      label:
          '$title, ${_formatDate(record.date)}, '
          '${_formatMetric(record.metric, record)}, $delta',
      child: Card(
        margin: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openWorkout(context, record.workoutEntryId),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            // Плитка занимает всю строку: слева иконка и текст, справа
            // значение. Горизонтальная раскладка не переполняется при
            // крупных шрифтах — текст усекается, значение остаётся.
            child: Row(
              children: [
                Icon(icon, size: 18, color: colors.warningText),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_formatDate(record.date)} · $delta',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: typo.entryDetails,
                          color: colors.neutralBorder,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _formatMetric(record.metric, record),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: typo.entryTitle,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGlobalEmptyState() {
    if (_hasCompletedStrengthInput) {
      return const EmptyState(
        icon: Icons.emoji_events_outlined,
        title: 'Нет корректных силовых записей',
        message: 'Для рекорда нужны вес, повторения и подходы больше 0.',
      );
    }
    return const EmptyState(
      icon: Icons.emoji_events_outlined,
      title: 'Пока нет рекордов',
      message:
          'Отметьте тренировку выполненной — здесь появятся личные '
          'рекорды по силовым упражнениям.',
    );
  }

  String _formatMetric(PrMetric metric, PrRecord record) =>
      formatPrValue(metric, record);

  String _formatDate(String isoDate) => formatPrDate(isoDate);
}
