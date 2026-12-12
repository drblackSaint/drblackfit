import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../repositories/app_data_store.dart';
import '../data/measurement_entry.dart';
import '../data/measurement_category_entry.dart';
import '../widgets/gradient_scaffold.dart';
import '../widgets/glass_app_bar.dart';
import '../widgets/glass_button.dart';
import '../utils/message_notifier.dart';
import '../widgets/measurement_category_table.dart';
import '../widgets/progress_measurement_screen.dart';
import '../widgets/empty_state.dart';
import '../widgets/date_grouping.dart';
import '../dialogs/measurement_dialog.dart';
import '../utils/delete_controller.dart';
import '../utils/iterable_lookup.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

class MeasurementTable extends StatefulWidget {
  const MeasurementTable({super.key});

  @override
  State<MeasurementTable> createState() => _MeasurementTableState();
}

class _MeasurementTableState extends State<MeasurementTable> {
  late AppDataStore _store;
  List<MeasurementEntry> _entries = [];
  Map<int, String> _categoryIdToName = {};
  Map<int, double> _categoryIdToTarget = {};
  List<MeasurementCategoryEntry> _categories = [];
  bool _isLoading = true;
  List<YearGroup<MeasurementEntry>> _yearGroups = [];
  final Set<String> _expandedYears = {};
  final Set<String> _expandedMonths = {};
  final Set<String> _expandedDays = {};

  // для отслеживания выбранной записи (для редактирования)
  int? _selectedMeasurementId;

  @override
  void initState() {
    super.initState();
    _store = Provider.of<AppDataStore>(context, listen: false);
    _store.addListener(_onStoreChanged);
    _init();
  }

  void _onStoreChanged() {
    if (mounted) _refreshData();
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  Future<void> _init() async {
    await _refreshData();
    _expandToDate(DateTime.now());
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _refreshData() async {
    if (!mounted) return;
    final measurements = _store.measurements;
    _entries = List.from(measurements)
      ..sort((a, b) => a.date.compareTo(b.date));
    // Выбранное измерение могло исчезнуть: каскад категории,
    // restore/import, смена профиля.
    final selectedId = _selectedMeasurementId;
    if (selectedId != null &&
        firstWhereOrNull(_entries, (m) => m.id == selectedId) == null) {
      _selectedMeasurementId = null;
    }
    _categories = _store.measurementCategories;
    _categoryIdToName = {for (var c in _categories) c.id: c.name};
    _categoryIdToTarget = {for (var c in _categories) c.id: c.targetValue};

    // Группировка
    final Map<String, Map<String, Map<String, List<MeasurementEntry>>>>
        grouped = {};
    for (final m in _entries) {
      final date = DateTime.parse(m.date);
      final yearKey = date.year.toString();
      final monthKey = '${date.year}-${date.month.toString().padLeft(2, '0')}';
      final dayKey = m.date;
      grouped.putIfAbsent(yearKey, () => {});
      grouped[yearKey]!.putIfAbsent(monthKey, () => {});
      grouped[yearKey]![monthKey]!.putIfAbsent(dayKey, () => []).add(m);
    }

    final List<YearGroup<MeasurementEntry>> yearGroups = [];
    final years = grouped.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final yearKey in years) {
      final months = grouped[yearKey]!;
      final monthKeys = months.keys.toList()..sort((a, b) => b.compareTo(a));
      final monthGroupList = <MonthGroup<MeasurementEntry>>[];
      for (final monthKey in monthKeys) {
        final daysInMonth = months[monthKey]!;
        final dayKeys = daysInMonth.keys.toList()..sort();
        final dayGroupList = <DayGroup<MeasurementEntry>>[];
        for (final dayKey in dayKeys) {
          final dayMeasurements = daysInMonth[dayKey]!;
          dayMeasurements.sort((a, b) => a.date.compareTo(b.date));
          dayGroupList.add(
            DayGroup<MeasurementEntry>(date: dayKey, items: dayMeasurements),
          );
        }
        final parts = monthKey.split('-');
        final year = int.parse(parts[0]);
        final month = int.parse(parts[1]);
        monthGroupList.add(
          MonthGroup<MeasurementEntry>(
            year: year,
            month: month,
            days: dayGroupList,
          ),
        );
      }
      yearGroups.add(
        YearGroup<MeasurementEntry>(
          year: int.parse(yearKey),
          months: monthGroupList,
        ),
      );
    }

    _yearGroups = yearGroups;
    setState(() {});
  }

  void _expandToDate(DateTime date) {
    _expandedYears.add(date.year.toString());
    _expandedMonths.add('${date.year}-${date.month.toString().padLeft(2, '0')}');
    _expandedDays.add(DateFormat('yyyy-MM-dd').format(date));
  }

  Future<void> _showMeasurementDialog({MeasurementEntry? entry}) async {
    final savedId = await showMeasurementDialog(
      context: context,
      store: _store,
      initial: entry,
    );
    if (savedId == null) return;
    _selectedMeasurementId = savedId;
    await _refreshData();
    if (!mounted) return;
    // Раскрываем день сохранённого измерения (для нового — сегодня).
    final saved = firstWhereOrNull(_entries, (m) => m.id == savedId);
    if (saved == null) {
      // Запись исчезла между сохранением и перечитыванием — сбрасываем
      // выбор, иначе кнопка «Изменить» осталась бы на мёртвом id.
      setState(() => _selectedMeasurementId = null);
      return;
    }
    _expandToDate(DateTime.parse(saved.date));
    if (mounted) setState(() {});
  }

  void _addMeasurement() => _showMeasurementDialog();

  void _editMeasurement() {
    final id = _selectedMeasurementId;
    if (id == null) {
      MessageNotifier.showInfo('Сначала выберите измерение', context);
      return;
    }
    final measurement = firstWhereOrNull(_entries, (m) => m.id == id);
    if (measurement == null) {
      // Выбор пережил удаление записи — не падаем и снимаем выбор.
      setState(() => _selectedMeasurementId = null);
      return;
    }
    _showMeasurementDialog(entry: measurement);
  }

  Future<void> _deleteMeasurement(int id) async {
    final measurement = firstWhereOrNull(_entries, (m) => m.id == id);
    if (measurement == null) return;

    final controller = DeleteController<MeasurementEntry>(
      context: context,
      deleteOne: (m) => _store.deleteMeasurement(m.id),
      restoreOne: _store.restoreMeasurement,
      refresh: _refreshData,
    );

    final ok = await controller.delete(
      items: [measurement],
      title: 'Удалить измерение?',
      content: 'Это действие можно будет отменить.',
      successMessage: 'Измерение удалено',
    );

    if (ok && _selectedMeasurementId == id) {
      _selectedMeasurementId = null;
      if (mounted) setState(() {});
    }
  }

  void _openCategories() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const MeasurementCategoryTable()),
    );
  }

  void _openProgress() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ProgressMeasurementScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    return GradientScaffold(
      appBar: GlassAppBar(
        title: 'Измерения',
        baseColor: Colors.indigo,
        elevation: 0,
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (value) {
              if (value == 'categories') _openCategories();
              if (value == 'progress') _openProgress();
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                  value: 'categories', child: Text('Категории измерений')),
              PopupMenuItem(
                  value: 'progress', child: Text('Прогресс измерений')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _yearGroups.isEmpty
                ? EmptyState(
                    icon: Icons.straighten,
                    title: 'Измерений пока нет',
                    message:
                        'Здесь будут ваши замеры тела — объёмы, вес, процент '
                        'жира. Нажмите «Добавить», чтобы внести первый замер.',
                    action: ElevatedButton.icon(
                      key: const Key('measurement_add_empty_button'),
                      onPressed: _store.canMutate ? _addMeasurement : null,
                      icon: const Icon(Icons.add),
                      label: const Text('Добавить измерение'),
                    ),
                  )
                : ListView.builder(
                    itemCount: _yearGroups.length,
                    itemBuilder: (context, yearIndex) {
                      final yearGroup = _yearGroups[yearIndex];
                      final yearKey = yearGroup.year.toString();
                      final isYearExpanded = _expandedYears.contains(yearKey);
                      final typo = AppTypography.of(context);
                      return Column(
                        children: [
                          ListTile(
                            leading: Icon(isYearExpanded
                                ? Icons.expand_less
                                : Icons.expand_more),
                            title: Text(
                              yearGroup.year.toString(),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: typo.year,
                              ),
                            ),
                            onTap: () => setState(() {
                              if (isYearExpanded) {
                                _expandedYears.remove(yearKey);
                              } else {
                                _expandedYears.add(yearKey);
                              }
                            }),
                          ),
                          if (isYearExpanded)
                            Column(
                              children: yearGroup.months.map((monthGroup) {
                                final monthKey =
                                    '${monthGroup.year}-${monthGroup.month}';
                                final isMonthExpanded =
                                    _expandedMonths.contains(monthKey);
                                final monthName = DateFormat('MMMM', 'ru')
                                    .format(DateTime(2000, monthGroup.month));
                                return Column(
                                  children: [
                                    ListTile(
                                      leading: Icon(isMonthExpanded
                                          ? Icons.expand_less
                                          : Icons.expand_more),
                                      title: Text(
                                        '${monthName.toUpperCase()} (${monthGroup.days.length} дн.)',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: typo.month,
                                        ),
                                      ),
                                      onTap: () => setState(() {
                                        if (isMonthExpanded) {
                                          _expandedMonths.remove(monthKey);
                                        } else {
                                          _expandedMonths.add(monthKey);
                                        }
                                      }),
                                    ),
                                    if (isMonthExpanded)
                                      Column(
                                        children: monthGroup.days.map((dayGroup) {
                                          final dayKey = dayGroup.date;
                                          final isDayExpanded =
                                              _expandedDays.contains(dayKey);
                                          final formattedDate =
                                              DateFormat('dd MMMM yyyy', 'ru')
                                                  .format(DateTime.parse(dayKey));
                                          return Column(
                                            children: [
                                              ListTile(
                                                leading: Icon(isDayExpanded
                                                    ? Icons.expand_less
                                                    : Icons.expand_more),
                                                title: Text(
                                                  formattedDate,
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w500,
                                                    fontSize: typo.day,
                                                  ),
                                                ),
                                                onTap: () => setState(() {
                                                  if (isDayExpanded) {
                                                    _expandedDays
                                                        .remove(dayKey);
                                                  } else {
                                                    _expandedDays.add(dayKey);
                                                  }
                                                }),
                                                visualDensity:
                                                    VisualDensity.compact,
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 12,
                                                  vertical: 2,
                                                ),
                                                dense: true,
                                              ),
                                              if (isDayExpanded)
                                                ...dayGroup.items.map((m) {
                                                  final colors =
                                                      AppColors.of(context);
                                                  final typo =
                                                      AppTypography.of(context);
                                                  return GestureDetector(
                                                    onTap: () {
                                                      setState(() {
                                                        if (_selectedMeasurementId ==
                                                            m.id) {
                                                          _selectedMeasurementId =
                                                              null;
                                                        } else {
                                                          _selectedMeasurementId =
                                                              m.id;
                                                        }
                                                      });
                                                    },
                                                    child: Card(
                                                      margin: const EdgeInsets
                                                          .symmetric(
                                                        horizontal: 16,
                                                        vertical: 4,
                                                      ),
                                                      color: _selectedMeasurementId ==
                                                              m.id
                                                          ? colors.selectedBg
                                                          : null,
                                                      child: ListTile(
                                                        title: Text(
                                                          _categoryIdToName[
                                                                  m.categoryId] ??
                                                              '?',
                                                          style: TextStyle(
                                                            fontSize:
                                                                typo.entryTitle,
                                                          ),
                                                        ),
                                                        subtitle: () {
                                                          final List<TextSpan>
                                                              spans = [];
                                                          spans.add(TextSpan(
                                                            text:
                                                                '${m.value.toStringAsFixed(1)} ',
                                                          ));
                                                          final target =
                                                              _categoryIdToTarget[
                                                                  m.categoryId];
                                                          if (target != null &&
                                                              target > 0) {
                                                            final diff =
                                                                m.value - target;
                                                            final diffText =
                                                                (diff != 0)
                                                                    ? ', ${diff > 0 ? '+' : ''}${diff.toStringAsFixed(1)} '
                                                                    : '';
                                                            spans.add(TextSpan(
                                                              text:
                                                                  ' (цель: ${target.toStringAsFixed(1)} $diffText)',
                                                              style: TextStyle(
                                                                fontStyle:
                                                                    FontStyle
                                                                        .italic,
                                                                color: diff < 0
                                                                    ? const Color(
                                                                        0xFF6C61C2)
                                                                    : (diff > 0
                                                                        ? const Color(
                                                                            0xFF50D3B0)
                                                                        : null),
                                                              ),
                                                            ));
                                                          }
                                                          if (m.comment !=
                                                                  null &&
                                                              m.comment!
                                                                  .isNotEmpty) {
                                                            spans.add(TextSpan(
                                                              text:
                                                                  '  (${m.comment})',
                                                            ));
                                                          }
                                                          return RichText(
                                                            // `RichText` по
                                                            // умолчанию
                                                            // `noScaling`:
                                                            // системный масштаб
                                                            // шрифта не работал.
                                                            textScaler:
                                                                MediaQuery
                                                                    .textScalerOf(
                                                                        context),
                                                            text: TextSpan(
                                                              style: DefaultTextStyle
                                                                      .of(context)
                                                                  .style
                                                                  .copyWith(
                                                                fontSize: typo
                                                                    .entryDetails,
                                                              ),
                                                              children: spans,
                                                            ),
                                                          );
                                                        }(),
                                                        trailing: IconButton(
                                                          key: Key(
                                                            'measurement_delete_${m.id}',
                                                          ),
                                                          icon: const Icon(
                                                            Icons.delete,
                                                            color: Colors.red,
                                                          ),
                                                          onPressed:
                                                              _store.canMutate
                                                                  ? () =>
                                                                      _deleteMeasurement(
                                                                          m.id)
                                                                  : null,
                                                        ),
                                                      ),
                                                    ),
                                                  );
                                                }),
                                            ],
                                          );
                                        }).toList(),
                                      ),
                                  ],
                                );
                              }).toList(),
                            ),
                        ],
                      );
                    },
                  ),
          ),
          Container(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 16,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              children: [
                GlassButton(
                  key: const Key('measurement_add_button'),
                  onPressed: _store.canMutate ? _addMeasurement : null,
                  icon: Icons.add,
                  label: 'Добавить',
                  color: Colors.green,
                ),
                if (_selectedMeasurementId != null) ...[
                  GlassButton(
                    key: const Key('measurement_edit_button'),
                    onPressed: _store.canMutate ? _editMeasurement : null,
                    icon: Icons.edit,
                    label: 'Изменить',
                    color: Colors.orange,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}