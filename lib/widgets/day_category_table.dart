import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import '../repositories/app_data_store.dart';
import '../data/day_category_entry.dart';
import 'gradient_scaffold.dart';
import '../widgets/glass_app_bar.dart';
import '../widgets/glass_button.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../utils/iterable_lookup.dart';
import 'empty_state.dart';
import '../dialogs/day_category_dialog.dart';
import 'confirm_delete_dialog.dart';
import '../theme/app_colors.dart';

class DayCategoryTable extends StatefulWidget {
  const DayCategoryTable({super.key});

  @override
  State<DayCategoryTable> createState() => _DayCategoryTableState();
}

class _DayCategoryTableState extends State<DayCategoryTable> {
  late AppDataStore _store;
  List<DayCategoryEntry> _entries = [];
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
      _entries = _store.dayCategories;
      // Выбранная категория могла исчезнуть: удаление из соседнего
      // экрана, restore/import, смена профиля.
      if (_selectedId != null &&
          firstWhereOrNull(_entries, (e) => e.id == _selectedId) == null) {
        _selectedId = null;
      }
    });
  }

  Future<void> _showEntryDialog({DayCategoryEntry? entry}) async {
    final savedId = await showDayCategoryDialog(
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
      MessageNotifier.showInfo('Выберите категорию', context);
      return;
    }
    final entry = firstWhereOrNull(_entries, (e) => e.id == id);
    if (entry == null) return;
    _showEntryDialog(entry: entry);
  }

  Future<void> _deleteEntry() async {
    final id = _selectedId;
    if (id == null) return;

    final ok = await showConfirmDeleteDialog(
      context: context,
      title: 'Удалить категорию?',
      content:
          'Тренировочные дни с этой категорией останутся, но ссылка '
          'на категорию будет обнулена.',
    );

    if (ok) {
      // После await диалога виджет мог размонтироваться
      // (`use_build_context_synchronously`).
      if (!mounted) return;
      // Удаление обнуляет ссылку у тренировочных дней — ошибка не должна
      // теряться: safeStoreCall покажет SnackBar.
      final result = await safeStoreCall<void>(
        context: context,
        action: 'удалить категорию дня',
        call: () => _store.deleteDayCategory(id),
      );
      if (result is! Ok) return;
      _selectedId = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    return GradientScaffold(
      appBar: GlassAppBar(title: 'Категории дней', baseColor: Colors.deepPurple, elevation: 0),
      body: Column(
        children: [
          Expanded(
            child: _entries.isEmpty
              ? EmptyState(
                  icon: Icons.category,
                  title: 'Нет категорий дней',
                  message:
                      'Категории помогают группировать тренировочные дни — '
                      'например, «Силовые», «Кардио», «Сплит».',
                  action: ElevatedButton.icon(
                    onPressed: _store.canMutateReference ? _addEntry : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Добавить категорию'),
                  ),
                )
            : ListView.builder(
              itemCount: _entries.length,
              itemBuilder: (context, index) {
                final entry = _entries[index];
                final isSelected = _selectedId == entry.id;
                return Card(
                  margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: ListTile(
                    title: Text(entry.name),
                    selected: isSelected,
                    onTap: () => setState(() => _selectedId = entry.id),
                    trailing: isSelected
                        ? Icon(Icons.check_circle,
                            color: AppColors.of(context).successBorder)
                        : null,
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
                  onPressed: _store.canMutateReference ? _addEntry : null,
                  icon: Icons.add,
                  label: 'Добавить',
                  color: Colors.green,
                ),
                if (_selectedId != null) ...[
                  GlassButton(
                    onPressed: _store.canMutateReference ? _editEntry : null,
                    icon: Icons.edit,
                    label: 'Изменить',
                    color: Colors.orange,
                  ),
                  GlassButton(
                    onPressed: _store.canMutateReference ? _deleteEntry : null,
                    icon: Icons.delete,
                    label: 'Удалить',
                    color: Colors.red,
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