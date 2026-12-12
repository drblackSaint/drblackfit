import 'package:material_ui/material_ui.dart';
import '../data/exercise_entry.dart';
import 'gradient_scaffold.dart';
import '../constants.dart';
import 'package:provider/provider.dart';
import '../repositories/app_data_store.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_app_bar.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../utils/iterable_lookup.dart';
import 'category_table.dart';
import 'empty_state.dart';
import '../dialogs/exercise_dialog.dart';
import 'confirm_delete_dialog.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

class ExerciseTable extends StatefulWidget {
  const ExerciseTable({super.key});

  @override
  State<ExerciseTable> createState() => _ExerciseTableState();
}

class _ExerciseTableState extends State<ExerciseTable> {
  late AppDataStore _store;
  List<ExerciseEntry> _entries = [];
  Map<int, String> _categoryIdToName = {};
  int? _selectedId;
  bool _isLoading = true;

  // Для группировки: категория -> список упражнений
  Map<int, List<ExerciseEntry>> _groupedExercises = {};
  final Set<int> _expandedCategories = {};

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
    final exercises = _store.exercises;
    final categories = _store.categories;

    setState(() {
      _entries = exercises;
      // Выбранное упражнение могло исчезнуть: каскадное удаление из
      // соседнего экрана, restore/import, смена профиля.
      if (_selectedId != null &&
          firstWhereOrNull(_entries, (e) => e.id == _selectedId) == null) {
        _selectedId = null;
      }
      _categoryIdToName = {for (var c in categories) c.id: c.name};

      // Группируем упражнения по categoryId (0 – без категории)
      _groupedExercises = {};
      for (var ex in exercises) {
        final catId = ex.categoryId != 0 ? ex.categoryId : 0;
        _groupedExercises.putIfAbsent(catId, () => []).add(ex);
      }
      // Сортируем упражнения внутри каждой группы по названию
      for (var catId in _groupedExercises.keys) {
        _groupedExercises[catId]!.sort((a, b) => a.name.compareTo(b.name));
      }
    });
  }

  Future<void> _showEntryDialog({ExerciseEntry? entry}) async {
    final savedId = await showExerciseDialog(
      context: context,
      store: _store,
      initial: entry,
    );
    if (savedId == null) return;
    _selectedId = savedId;
    await _refreshData();
  }

  void _addEntry() => _showEntryDialog();

  void _editEntry() {
    final id = _selectedId;
    if (id == null) {
      if (mounted) {
        MessageNotifier.showInfo('Сначала выберите упражнение', context);
      }
      return;
    }
    final entry = firstWhereOrNull(_entries, (e) => e.id == id);
    if (entry == null) return;
    _showEntryDialog(entry: entry);
  }

  Future<void> _deleteEntry() async {
    final id = _selectedId;
    if (id == null) {
      if (mounted) {
        MessageNotifier.showInfo('Сначала выберите упражнение', context);
      }
      return;
    }

    final entry = firstWhereOrNull(_entries, (e) => e.id == id);
    if (entry == null) return;
    final workoutCount = _store.countWorkoutsForExercise(id);
    final dayCount = _store.countTrainingDaysForExercise(id);
    final hasLinks = workoutCount > 0 || dayCount > 0;

    final String content;
    if (hasLinks) {
      final buffer = StringBuffer()
        ..writeln('«${entry.name}» будет удалено из справочника.')
        ..writeln()
        ..writeln('Также будет безвозвратно удалено:');
      if (workoutCount > 0) {
        buffer.writeln(
          '• Записей в журнале: $workoutCount (во всех профилях)',
        );
      }
      if (dayCount > 0) {
        buffer.writeln(
          '• Используется в $dayCount тренировочных днях (во всех профилях)',
        );
      }
      buffer
        ..writeln()
        ..write('Это действие нельзя отменить.');
      content = buffer.toString();
    } else {
      content = '«${entry.name}» будет удалено из справочника.\n\n'
          'Это действие нельзя отменить.';
    }

    final ok = await showConfirmDeleteDialog(
      context: context,
      title: 'Удалить упражнение?',
      content: content,
    );

    if (ok) {
      // После await диалога виджет мог размонтироваться
      // (`use_build_context_synchronously`).
      if (!mounted) return;
      // Каскадное удаление (журнал + дни во всех профилях) — ошибка не
      // должна теряться: safeStoreCall покажет SnackBar, Undo тут нет.
      final result = await safeStoreCall<void>(
        context: context,
        action: 'удалить упражнение',
        call: () => _store.deleteExercise(id),
      );
      if (result is! Ok) return;
      _selectedId = null;
      if (mounted) {
        MessageNotifier.showInfo('Упражнение удалено', context);
      }
    }
  }

  void _openCategories() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CategoryTable()),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    // Сортируем ключи категорий: сначала категории, потом "Без категории" (id = 0) в конце
    final sortedCategoryIds = _groupedExercises.keys.toList()
      ..sort((a, b) {
        if (a == 0) return 1;
        if (b == 0) return -1;
        final nameA = _categoryIdToName[a] ?? '';
        final nameB = _categoryIdToName[b] ?? '';
        return nameA.compareTo(nameB);
      });

    return GradientScaffold(
      appBar: GlassAppBar(
        title: 'Упражнения',
        baseColor: Colors.blueGrey,
        elevation: 0,
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (value) {
              if (value == 'categories') {
                _openCategories();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem<String>(
                value: 'categories',
                child: Row(
                  children: [
                    Icon(Icons.category),
                    SizedBox(width: 12),
                    Text('Категории упражнений'),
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
            child: sortedCategoryIds.isEmpty
              ? EmptyState(
                  icon: Icons.fitness_center,
                  title: 'Справочник упражнений пуст',
                  message:
                      'Добавьте упражнения, которые используете в '
                      'тренировках. Они будут доступны во всех профилях.',
                  action: ElevatedButton.icon(
                    onPressed: _store.canMutateReference ? _addEntry : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Добавить упражнение'),
                  ),
                )
            : ListView.builder(
              itemCount: sortedCategoryIds.length,
              itemBuilder: (context, catIndex) {
                final catId = sortedCategoryIds[catIndex];
                final exercises = _groupedExercises[catId]!;
                final categoryName = (catId == 0)
                    ? 'Без категории'
                    : _categoryIdToName[catId] ?? '?';
                final isExpanded = _expandedCategories.contains(catId);
                final typo = AppTypography.of(context);

                return Card(
                  margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Column(
                    children: [
                      ListTile(
                        leading: Icon(isExpanded ? Icons.expand_less : Icons.expand_more),
                        title: Text(
                          '$categoryName (${exercises.length})',
                          // Вес не добавляем: L1 в журнале/измерениях —
                          // bold-год, но у категории справочника исторически
                          // обычный вес.
                          style: TextStyle(fontSize: typo.year),
                        ),
                        onTap: () {
                          setState(() {
                            if (isExpanded) {
                              _expandedCategories.remove(catId);
                            } else {
                              _expandedCategories.add(catId);
                            }
                          });
                        },
                      ),
                      if (isExpanded)
                        Column(
                          children: exercises.map((exercise) {
                            final isSelected = _selectedId == exercise.id;
                            final colors = AppColors.of(context);
                            return Card(
                              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                              color: isSelected ? colors.selectedBg : null,
                              child: InkWell(
                                onTap: () {
                                  setState(() {
                                    _selectedId = exercise.id;
                                  });
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              exercise.name,
                                              style: TextStyle(
                                                fontSize: typo.entryTitle,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Row(
                                              children: [
                                                Icon(
                                                  Icons.category,
                                                  size: 14,
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .onSurface
                                                      .withAlpha(140),
                                                ),
                                                const SizedBox(width: 4),
                                                // `Flexible`: мета теперь
                                                // пользовательский размер
                                                // (до 34 px) — без него Row
                                                // переполняется при большом
                                                // шрифте и длинной категории.
                                                Flexible(
                                                  child: Text(
                                                    categoryName,
                                                    softWrap: true,
                                                    style: TextStyle(
                                                      fontSize: typo.entryMeta,
                                                      color: Theme.of(context)
                                                          .colorScheme
                                                          .onSurface
                                                          .withAlpha(140),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (isSelected)
                                        Icon(
                                          Icons.check_circle,
                                          color: Theme.of(context).primaryColor,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: Wrap(
                spacing: 16,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  GlassButton(
                    onPressed: _store.canMutateReference ? _addEntry : null,
                    icon: Icons.add,
                    label: 'Добавить',
                    color: addButton,
                  ),
                  if (_selectedId != null) ...[
                    GlassButton(
                      onPressed: _store.canMutateReference ? _editEntry : null,
                      icon: Icons.edit,
                      label: 'Изменить',
                      color: editButton,
                    ),
                    GlassButton(
                      onPressed: _store.canMutateReference ? _deleteEntry : null,
                      icon: Icons.delete,
                      label: 'Удалить',
                      color: deleteButton,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}