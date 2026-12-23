// lib/widgets/training_day_table.dart
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import '../repositories/app_data_store.dart';
import '../data/training_day_entry.dart';
import '../data/planned_exercise.dart';
import '../constants.dart';
import 'gradient_scaffold.dart';
import '../utils/message_notifier.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_app_bar.dart';
import 'day_category_table.dart';
import '../dialogs/training_day_dialog.dart';
import 'empty_state.dart';
import '../utils/delete_controller.dart';
import '../utils/store_call.dart';
import '../utils/iterable_lookup.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

class TrainingDayTable extends StatefulWidget {
  const TrainingDayTable({super.key});

  @override
  State<TrainingDayTable> createState() => _TrainingDayTableState();
}

class _TrainingDayTableState extends State<TrainingDayTable> {
  late AppDataStore _store;
  List<TrainingDayEntry> _days = [];
  Map<int, String> _exerciseIdToName = {};
  Map<int, bool> _exerciseIsCardio = {};
  int? _selectedId;
  bool _isLoading = true;
  final Set<int> _expandedDayCategories = {};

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
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _refreshData() async {
    if (!mounted) return;
    final days = _store.trainingDays;
    setState(() {
      _days = List.from(days)..sort((a, b) => a.name.compareTo(b.name));
      // Выбранный день мог исчезнуть: удаление из соседнего экрана,
      // restore/import, смена профиля.
      if (_selectedId != null &&
          firstWhereOrNull(_days, (d) => d.id == _selectedId) == null) {
        _selectedId = null;
      }
    });

    final exercises = _store.exercises;
    setState(() {
      _exerciseIdToName = {for (var e in exercises) e.id: e.name};
    });

    _exerciseIsCardio = _store.exerciseIsCardioMap;
  }

  /// Единая точка пересборки дня с новым списком упражнений.
  ///
  /// Гарантирует, что `comment`, `profileId` и `categoryId` сохраняются
  /// (через `TrainingDayEntry.copyWith`), и что `_refreshData` вызывается
  /// ровно один раз после `updateTrainingDay`.
  ///
  /// Заменяет 5 копий ручной сборки `TrainingDayEntry(...)`, которые
  /// теряли `comment` при правке упражнений.
  Future<void> _updateDayExercises(
    TrainingDayEntry day,
    List<PlannedExercise> exercises,
  ) async {
    final updated = day.copyWith(exercises: reindexPositions(exercises));
    final result = await safeStoreCall<void>(
      context: context,
      action: 'изменить упражнения дня',
      call: () => _store.updateTrainingDay(day.id, updated),
    );
    if (result is! Ok || !mounted) return;
    await _refreshData();
  }

  List<PlannedExercise> _sortedExercises(List<PlannedExercise> exercises) {
    final sorted = List<PlannedExercise>.from(exercises);
    sorted.sort((a, b) => a.position.compareTo(b.position));
    return sorted;
  }

  Future<void> _moveExerciseUp(
      TrainingDayEntry day, PlannedExercise exercise, int currentIndex) async {
    if (currentIndex == 0) return;
    // `currentIndex` — из отображаемого списка (по `position`), поэтому
    // менять нужно его же: сырой массив после импорта может быть не отсортирован.
    final updatedExercises = _sortedExercises(day.exercises);
    final temp = updatedExercises[currentIndex];
    updatedExercises[currentIndex] = updatedExercises[currentIndex - 1];
    updatedExercises[currentIndex - 1] = temp;
    await _updateDayExercises(day, updatedExercises);
  }

  Future<void> _moveExerciseDown(
      TrainingDayEntry day, PlannedExercise exercise, int currentIndex) async {
    if (currentIndex == day.exercises.length - 1) return;
    final updatedExercises = _sortedExercises(day.exercises);
    final temp = updatedExercises[currentIndex];
    updatedExercises[currentIndex] = updatedExercises[currentIndex + 1];
    updatedExercises[currentIndex + 1] = temp;
    await _updateDayExercises(day, updatedExercises);
  }

  void _showMoveMenu(
      BuildContext context, TrainingDayEntry day, PlannedExercise exercise,
      int currentIndex) {
    final canMoveUp = currentIndex > 0;
    final canMoveDown = currentIndex < day.exercises.length - 1;

    // Перемещать некуда (единственное упражнение в дне) — не показываем
    // пустую шторку.
    if (!canMoveUp && !canMoveDown) return;

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (canMoveUp)
                ListTile(
                  leading: const Icon(Icons.arrow_upward),
                  title: const Text('Переместить вверх'),
                  onTap: () {
                    Navigator.pop(context);
                    _moveExerciseUp(day, exercise, currentIndex);
                  },
                ),
              if (canMoveDown)
                ListTile(
                  leading: const Icon(Icons.arrow_downward),
                  title: const Text('Переместить вниз'),
                  onTap: () {
                    Navigator.pop(context);
                    _moveExerciseDown(day, exercise, currentIndex);
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  void _showCopyMenu(TrainingDayEntry day) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Создать копию'),
              onTap: () {
                Navigator.pop(context);
                _copyDay(day);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _copyDay(TrainingDayEntry day) async {
    final savedId = await showTrainingDayDialog(
      context: context,
      store: _store,
      initialName: '${day.name} (копия)',
      // Копия повторяет видимый порядок дня, а не сырой массив после импорта.
      initialExercises: _sortedExercises(day.exercises),
      initialCategoryId: day.categoryId,
      initialComment: day.comment,
    );
    if (savedId != null) await _refreshData();
  }

  void _addDay() async {
    final savedId = await showTrainingDayDialog(
      context: context,
      store: _store,
    );
    if (savedId != null) await _refreshData();
  }

  void _editDay() async {
    final id = _selectedId;
    if (id == null) {
      MessageNotifier.showInfo('Выберите день', context);
      return;
    }
    final day = firstWhereOrNull(_days, (d) => d.id == id);
    if (day == null) return;
    final savedId = await showTrainingDayDialog(
      context: context,
      store: _store,
      initialDay: day,
    );
    if (savedId != null) await _refreshData();
  }

  Future<void> _deleteDay() async {
    final id = _selectedId;
    if (id == null) {
      MessageNotifier.showInfo('Выберите день', context);
      return;
    }

    final deleted = firstWhereOrNull(_days, (d) => d.id == id);
    if (deleted == null) return;

    final controller = DeleteController<TrainingDayEntry>(
      context: context,
      deleteOne: (d) => _store.deleteTrainingDay(d.id),
      restoreOne: _store.restoreTrainingDay,
      refresh: _refreshData,
    );

    final ok = await controller.delete(
      items: [deleted],
      title: 'Удалить день?',
      content: 'Все упражнения внутри дня будут удалены. '
          'Это действие можно будет отменить.',
      successMessage: 'День удалён',
    );

    if (ok) _selectedId = null;
  }

  Future<void> _editExerciseInDay(
      TrainingDayEntry day, PlannedExercise exercise, int index) async {
    final isCardio = _exerciseIsCardio[exercise.exerciseId] ?? false;
    final edited = await showEditExerciseDialog(
      context: context,
      exercise: exercise,
      isCardio: isCardio,
      exerciseIdToName: _exerciseIdToName,
      exerciseIsCardio: _exerciseIsCardio,
    );
    if (edited != null) {
      // `index` — из отображаемого списка по `position` (см. build).
      final updatedExercises = _sortedExercises(day.exercises);
      updatedExercises[index] = edited;
      await _updateDayExercises(day, updatedExercises);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    // Группировка дней по категориям
    final grouped = <int, List<TrainingDayEntry>>{};
    for (var day in _days) {
      final catId = day.categoryId;
      grouped.putIfAbsent(catId, () => []).add(day);
    }
    // Сортировка ключей: сначала категории с id > 0, затем 0 ("Без категории")
    final sortedKeys = grouped.keys.toList()..sort((a, b) {
      if (a == 0) return 1;
      if (b == 0) return -1;
      return a.compareTo(b);
    });

    // Получаем словарь для быстрого поиска названия категории
    final categoryNames = {for (var c in _store.dayCategories) c.id: c.name};

    return GradientScaffold(
      appBar: GlassAppBar(
        title: 'Тренировочные дни',
        baseColor: const Color.fromARGB(255, 146, 105, 153),
        elevation: 0,
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (value) {
              if (value == 'categories') {
                Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const DayCategoryTable()));
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem<String>(
                value: 'categories',
                child: Row(
                  children: [
                    Icon(Icons.category),
                    SizedBox(width: 12),
                    Text('Категории дней'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _days.isEmpty
                ? EmptyState(
                    icon: Icons.calendar_today,
                    title: 'Нет тренировочных дней',
                    message:
                        'Тренировочные дни — это ваши готовые планы. '
                        'Создайте один раз, потом просто добавляйте его в журнал.',
                    action: ElevatedButton.icon(
                      onPressed: _store.canMutate ? _addDay : null,
                      icon: const Icon(Icons.add),
                      label: const Text('Создать день'),
                    ),
                  )
                : ListView.builder(
                    itemCount: sortedKeys.length,
                    itemBuilder: (context, catIndex) {
                      final catId = sortedKeys[catIndex];
                      final daysInCategory = grouped[catId]!;
                      final categoryName = (catId == 0)
                          ? 'Без категории'
                          : (categoryNames[catId] ?? '?');
                      final isExpanded =
                          _expandedDayCategories.contains(catId);
                      final typo = AppTypography.of(context);

                      return Card(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 4),
                        child: Column(
                          children: [
                            ListTile(
                              leading: Icon(isExpanded
                                  ? Icons.expand_less
                                  : Icons.expand_more),
                              title: Text(
                                '$categoryName (${daysInCategory.length})',
                                style: TextStyle(fontSize: typo.year),
                              ),
                              onTap: () {
                                setState(() {
                                  if (isExpanded) {
                                    _expandedDayCategories.remove(catId);
                                  } else {
                                    _expandedDayCategories.add(catId);
                                  }
                                });
                              },
                            ),
                            if (isExpanded)
                              ...daysInCategory.map((day) {
                                final sortedExercises =
                                    _sortedExercises(day.exercises);
                                return Card(
                                  margin: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 4),
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onLongPress: () => _showCopyMenu(day),
                                    // Правый клик мыши (desktop) = long-press.
                                    onSecondaryTap: () => _showCopyMenu(day),
                                    child: ExpansionTile(
                                      leading: day.id == _selectedId
                                          ? Icon(Icons.check_circle,
                                              color: AppColors.of(context)
                                                  .successBorder)
                                          : null,
                                      title: Text(
                                        day.name,
                                        // День — второй уровень дерева,
                                        // как месяц в журнале (дельта § 2.4).
                                        style: TextStyle(
                                          fontSize: typo.month,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      subtitle: Text(
                                        '${sortedExercises.length} упражнений',
                                        style: TextStyle(
                                          fontSize: typo.entryDetails,
                                        ),
                                      ),
                                      onExpansionChanged: (expanded) {
                                        setState(() {
                                          if (expanded) {
                                            _selectedId = day.id;
                                          } else if (_selectedId == day.id) {
                                            _selectedId = null;
                                          }
                                        });
                                      },
                                      children: [
                                        Column(
                                          children: sortedExercises
                                              .asMap()
                                              .entries
                                              .map((entry) {
                                            final idx = entry.key;
                                            final exercise = entry.value;
                                            final exerciseName =
                                                _exerciseIdToName[
                                                        exercise.exerciseId] ??
                                                    '?';
                                            final isCardio =
                                                _exerciseIsCardio[
                                                        exercise.exerciseId] ??
                                                    false;
                                            final subtitle = isCardio
                                                ? 'Интенсивность: ${exercise.intensity}/10  |  Длительность: ${exercise.duration} мин'
                                                : '${exercise.sets}×${exercise.reps}  вес: ${exercise.weight} кг${exercise.targetWeight > 0 ? '  (цель: ${exercise.targetWeight} кг)' : ''}';
                                            return GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onLongPress: () => _showMoveMenu(
                                                  context,
                                                  day,
                                                  exercise,
                                                  idx),
                                              // Правый клик мыши (desktop) = long-press.
                                              onSecondaryTap: () => _showMoveMenu(
                                                  context,
                                                  day,
                                                  exercise,
                                                  idx),
                                              child: ListTile(
                                                title: Text(
                                                  isCardio ? '$exerciseName (кардио)' : exerciseName,
                                                  style: TextStyle(
                                                    fontSize: typo
                                                        .trainingDayExerciseTitle,
                                                  ),
                                                ),
                                                subtitle: Text(
                                                  subtitle,
                                                  style: TextStyle(
                                                    fontSize: typo.entryDetails,
                                                  ),
                                                ),
                                                trailing: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    IconButton(
                                                      icon: const Icon(
                                                          Icons.edit,
                                                          color: Colors.blue),
                                                      onPressed: () =>
                                                          _editExerciseInDay(
                                                              day,
                                                              exercise,
                                                              idx),
                                                    ),
                                                    IconButton(
                                                      icon: const Icon(
                                                          Icons.delete,
                                                          color: Colors.red),
                                                      onPressed: () async {
                                                        // `idx` — из отображаемого
                                                        // списка по `position`.
                                                        final updatedExercises =
                                                            _sortedExercises(
                                                                day.exercises);
                                                        updatedExercises
                                                            .removeAt(idx);
                                                        await _updateDayExercises(
                                                            day,
                                                            updatedExercises);
                                                      },
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            );
                                          }).toList(),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 16, vertical: 8),
                                          child: ElevatedButton.icon(
                                            onPressed: () async {
                                              final newExercise =
                                                  await showAddExerciseDialog(
                                                context: context,
                                                exerciseIdToName:
                                                    _exerciseIdToName,
                                                exerciseIsCardio:
                                                    _exerciseIsCardio,
                                              );
                                              if (newExercise != null) {
                                                // Новый список — в отображаемом
                                                // порядке: reindexPositions ниже
                                                // иначе переставил бы существующих.
                                                final updatedExercises =
                                                    _sortedExercises(
                                                        day.exercises);
                                                final maxPos =
                                                    updatedExercises.isEmpty
                                                        ? 0
                                                        : updatedExercises
                                                            .map((e) =>
                                                                e.position)
                                                            .reduce((a, b) =>
                                                                a > b
                                                                    ? a
                                                                    : b);
                                                final positioned =
                                                    PlannedExercise(
                                                  id: 0,
                                                  exerciseId: newExercise
                                                      .exerciseId,
                                                  sets: newExercise.sets,
                                                  reps: newExercise.reps,
                                                  weight: newExercise.weight,
                                                  position: maxPos + 1,
                                                  targetWeight: newExercise
                                                      .targetWeight,
                                                  intensity: newExercise
                                                      .intensity,
                                                  duration: newExercise
                                                      .duration,
                                                );
                                                updatedExercises
                                                    .add(positioned);
                                                await _updateDayExercises(
                                                    day, updatedExercises);
                                              }
                                            },
                                            icon: const Icon(Icons.add),
                                            label: const Text(
                                                'Добавить упражнение'),
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                          ],
                        ),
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
                  onPressed: _store.canMutate ? _addDay : null,
                  icon: Icons.add,
                  label: 'Добавить день',
                  color: addButton,
                ),
                if (_selectedId != null) ...[
                  GlassButton(
                    onPressed: _store.canMutate ? _editDay : null,
                    icon: Icons.edit,
                    label: 'Изменить день',
                    color: editButton,
                  ),
                  GlassButton(
                    onPressed: _store.canMutate ? _deleteDay : null,
                    icon: Icons.delete,
                    label: 'Удалить день',
                    color: deleteButton,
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