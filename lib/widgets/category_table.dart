import 'package:material_ui/material_ui.dart';
import '../data/category_entry.dart';
import 'gradient_scaffold.dart';
import '../constants.dart';
import 'package:provider/provider.dart';
import '../repositories/app_data_store.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_app_bar.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../utils/iterable_lookup.dart';
import '../dialogs/category_dialog.dart';
import 'confirm_delete_dialog.dart';
import '../theme/app_colors.dart';

class CategoryTable extends StatefulWidget {
  const CategoryTable({super.key});

  @override
  State<CategoryTable> createState() => _CategoryTableState();
}

class _CategoryTableState extends State<CategoryTable> {
  late AppDataStore _store;
  List<CategoryEntry> _entries = [];
  int? _selectedId;
  bool _isLoading = true;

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
    setState(() {
      _entries = _store.categories;
      // Выбранная категория могла исчезнуть: удаление из соседнего
      // экрана, restore/import, смена профиля.
      if (_selectedId != null &&
          firstWhereOrNull(_entries, (e) => e.id == _selectedId) == null) {
        _selectedId = null;
      }
    });
  }

  Future<void> _showEntryDialog({CategoryEntry? entry}) async {
    final savedId = await showCategoryDialog(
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
        MessageNotifier.showInfo('Сначала выберите категорию', context);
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
        MessageNotifier.showInfo('Сначала выберите категорию', context);
      }
      return;
    }

    final ok = await showConfirmDeleteDialog(
      context: context,
      title: 'Удалить категорию?',
      content: 'Это действие нельзя отменить.',
    );

    if (ok) {
      // После await диалога виджет мог размонтироваться
      // (`use_build_context_synchronously`).
      if (!mounted) return;
      // Удаление категории обнуляет ссылки у упражнений — ошибка не
      // должна теряться: safeStoreCall покажет SnackBar.
      final result = await safeStoreCall<void>(
        context: context,
        action: 'удалить категорию',
        call: () => _store.deleteCategory(id),
      );
      if (result is! Ok) return;
      _selectedId = null;
      if (mounted) {
        MessageNotifier.showInfo('Категория удалена', context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    return GradientScaffold(
      appBar: GlassAppBar(
        title: 'Категории упражнений',
        baseColor: const Color.fromARGB(255, 74, 66, 180),
        elevation: 0,
      ),
      body: Column(
        children: [
          Expanded(
            child: _entries.isEmpty
                ? const Center(child: Text('Нет категорий'))
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _entries.length,
                    itemBuilder: (context, index) {
                      final entry = _entries[index];
                      final isSelected = _selectedId == entry.id;
                      final isCardio = entry.cardio == 1;

                      final colors = AppColors.of(context);
                      return Card(
                        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        color: isSelected ? colors.selectedBg : null,
                        //margin: const EdgeInsets.only(bottom: 12),
                        //elevation: isSelected ? 4 : 1,
                        //shape: RoundedRectangleBorder(
                          //borderRadius: BorderRadius.circular(16),
                          //side: isSelected
                              //? BorderSide(color: Theme.of(context).primaryColor, width: 2)
                              //: BorderSide.none,
                        //),
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _selectedId = entry.id;
                            });
                          },
                          borderRadius: BorderRadius.circular(16),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                Icon(
                                  isCardio ? Icons.directions_run : Icons.fitness_center,
                                  size: 24,
                                  color: isSelected
                                      ? Theme.of(context).primaryColor
                                      : Theme.of(context).colorScheme.onSurface.withAlpha(140),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    entry.name,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      color: isSelected ? Theme.of(context).primaryColor : null,
                                    ),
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