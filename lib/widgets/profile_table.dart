import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/profile_entry.dart';
import '../dialogs/profile_dialog.dart';
import '../repositories/app_data_store.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../utils/iterable_lookup.dart';
import 'gradient_scaffold.dart';
import '../widgets/glass_app_bar.dart';
import '../widgets/glass_button.dart';
import 'empty_state.dart';
import 'confirm_delete_dialog.dart';
import '../theme/app_colors.dart';
import '../utils/icon_picker.dart';

class ProfileTable extends StatefulWidget {
  const ProfileTable({super.key});

  @override
  State<ProfileTable> createState() => _ProfileTableState();
}

class _ProfileTableState extends State<ProfileTable> {
  late AppDataStore _store;
  List<ProfileEntry> _entries = [];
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
    if (!mounted) return;
    setState(() {
      _entries = _store.profiles;
      // Если выбранный профиль исчез (например, его удалили) — сбросить выбор.
      if (_selectedId != null &&
          !_entries.any((p) => p.id == _selectedId)) {
        _selectedId = null;
      }
    });
  }

  Future<void> _switchTo(ProfileEntry profile) async {
    if (profile.id == _store.currentProfileId) return;
    final result = await safeStoreCall<void>(
      context: context,
      action: 'переключить профиль',
      call: () => _store.switchProfile(profile.id),
    );
    if (result is! Ok || !mounted) return;
    MessageNotifier.showInfo('Профиль: ${profile.name}', context);
  }

  Future<void> _addProfile() async {
    final saved = await showProfileDialog(
      context: context,
      store: _store,
    );
    if (saved) await _refreshData();
  }

  Future<void> _editProfile() async {
    final id = _selectedId;
    if (id == null) {
      MessageNotifier.showInfo('Выберите профиль', context);
      return;
    }
    final entry = firstWhereOrNull(_entries, (p) => p.id == id);
    if (entry == null) return;
    final saved = await showProfileDialog(
      context: context,
      store: _store,
      initial: entry,
    );
    if (saved) await _refreshData();
  }

  Future<void> _deleteProfile() async {
    final id = _selectedId;
    if (id == null) {
      MessageNotifier.showInfo('Выберите профиль', context);
      return;
    }
    if (_entries.length <= 1) {
      MessageNotifier.showError(
          'Нельзя удалить единственный профиль', context);
      return;
    }

    final profile = firstWhereOrNull(_entries, (p) => p.id == id);
    if (profile == null) return;
    
    final ok = await showConfirmDeleteDialog(
      context: context,
      title: 'Удалить профиль?',
      content: 'Будут удалены все тренировочные дни, записи журнала, '
          'измерения и настройки профиля «${profile.name}».\n\n'
          'Действие необратимо.',
    );

    if (ok) {
      // После await диалога виджет мог размонтироваться
      // (`use_build_context_synchronously`).
      if (!mounted) return;
      final result = await safeStoreCall<void>(
        context: context,
        action: 'удалить профиль',
        call: () => _store.deleteProfile(id),
      );
      if (result is Ok && mounted) {
        _selectedId = null;
        await _refreshData();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final currentId = _store.currentProfileId;
    final canDelete = _entries.length > 1;

    return GradientScaffold(
      appBar: GlassAppBar(
        title: 'Профили',
        baseColor: Colors.teal,
        elevation: 0,
        enableProfileNavigation: false, 
      ),
      body: Column(
        children: [
          Expanded(
            child: _entries.isEmpty
              ? EmptyState(
                  icon: Icons.people,
                  title: 'Нет профилей',
                  message:
                      'Добавьте первый профиль, чтобы вести свой журнал '
                      'тренировок и измерений.',
                  action: ElevatedButton.icon(
                    onPressed:
                        _store.canMutateReference ? _addProfile : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Добавить профиль'),
                  ),
                )
              : ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: _entries.length,
                    itemBuilder: (context, index) {
                      final entry = _entries[index];
                      final isSelected = _selectedId == entry.id;
                      final isActive = currentId == entry.id;
                      final colors = AppColors.of(context);
                      final colorScheme = Theme.of(context).colorScheme;

                      return Card(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 4),
                        color: isActive
                            ? colors.selectedBg
                            : (isSelected
                                ? colorScheme.surfaceContainerHighest
                                : null),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            if (isActive) {
                              // Активный профиль — выделяем для действий.
                              setState(() {
                                _selectedId =
                                    isSelected ? null : entry.id;
                              });
                            } else {
                              // Неактивный — переключаемся на него.
                              _switchTo(entry);
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                _AvatarPreview(
                                  iconPath: entry.iconPath,
                                  size: 48,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        entry.name,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w500,
                                          color: isSelected
                                              ? colors.successText
                                              : null,
                                        ),
                                      ),
                                      if (isActive)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 2),
                                          child: Text(
                                            'Активный',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: colors.successText,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                if (isActive)
                                  Icon(Icons.check_circle,
                                      color: colors.successBorder),
                                if (isSelected && !isActive)
                                  Icon(Icons.check_circle,
                                      color: Theme.of(context).primaryColor),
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
                    onPressed:
                        _store.canMutateReference ? _addProfile : null,
                    icon: Icons.add,
                    label: 'Добавить',
                    color: Colors.green,
                  ),
                  if (_selectedId != null) ...[
                    GlassButton(
                      onPressed: _store.canMutate ? _editProfile : null,
                      icon: Icons.edit,
                      label: 'Изменить',
                      color: Colors.orange,
                    ),
                    if (canDelete)
                      GlassButton(
                        onPressed: _store.canMutate ? _deleteProfile : null,
                        icon: Icons.delete,
                        label: 'Удалить',
                        color: Colors.red,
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

/// Аватар профиля: файл иконки, если он есть; иначе серая заглушка.
class _AvatarPreview extends StatelessWidget {
  final String? iconPath;
  final double size;

  const _AvatarPreview({required this.iconPath, this.size = 48});

    @override
  Widget build(BuildContext context) {
    final fullPath = resolveIconPath(iconPath);
    // Проверяем именно полный путь, а не голое имя файла.
    final hasIcon = fullPath != null && File(fullPath).existsSync();
    if (hasIcon) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.file(
          File(fullPath), // уже non-null после hasIcon
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
        ),
      );
    }
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        Icons.person,
        size: size * 0.6,
        color: colorScheme.onSurface.withAlpha(140),
      ),
    );
  }
}