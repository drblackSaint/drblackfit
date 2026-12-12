import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/profile_entry.dart';
import '../data/repository_exceptions.dart';
import '../repositories/app_data_store.dart';
import '../utils/icon_picker.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../widgets/dialog_error_banner.dart';

/// Открывает диалог создания (initial == null) или редактирования профиля.
///
/// Валидация имени — inline (`Form` + `validator`), ошибки сохранения —
/// `DialogErrorBanner` в шапке контента (sticky, вне скролла).
///
/// `MessageNotifier` внутри диалога не используется, кроме pending-случая:
/// `PendingWriteExceptionBase` — не ошибка (запись ушла в pending-файл),
/// поэтому диалог закрывается как успех, а warning показывается в момент
/// закрытия, когда оверлея диалога уже нет.
///
/// Возвращает `true`, если профиль сохранён, иначе `false`.
Future<bool> showProfileDialog({
  required BuildContext context,
  required AppDataStore store,
  ProfileEntry? initial,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ProfileDialog(store: store, initial: initial),
  );
  return result ?? false;
}

class _ProfileDialog extends StatefulWidget {
  final AppDataStore store;
  final ProfileEntry? initial;

  const _ProfileDialog({required this.store, this.initial});

  @override
  State<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<_ProfileDialog> {
  late final TextEditingController nameController;
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final Set<String> createdIcons = <String>{};
  String? currentIconPath;
  String? _saveError;

  bool get isEditing => widget.initial != null;
  int? get initialId => widget.initial?.id;
  String? get originalIconPath => widget.initial?.iconPath;

  @override
  void initState() {
    super.initState();
    nameController = TextEditingController(text: widget.initial?.name ?? '');
    currentIconPath = widget.initial?.iconPath;
  }

  @override
  void dispose() {
    nameController.dispose();
    super.dispose();
  }

  Future<void> _pickIcon() async {
    final path = await pickAndSaveIcon();
    if (path == null || !mounted) return;
    createdIcons.add(path);
    setState(() => currentIconPath = path);
  }

  void _removeIcon() {
    setState(() => currentIconPath = null);
  }

  Future<void> _cleanupIcons({required bool saved}) async {
    if (saved) {
      for (final path in createdIcons) {
        if (path != currentIconPath) {
          await deleteIconFile(path);
        }
      }
      if (originalIconPath != null && originalIconPath != currentIconPath) {
        await deleteIconFile(originalIconPath);
      }
    } else {
      for (final path in createdIcons) {
        await deleteIconFile(path);
      }
    }
  }

  Future<void> _cancel() async {
    await _cleanupIcons(saved: false);
    if (mounted) Navigator.pop(context, false);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saveError = null);

    final name = nameController.text.trim();
    try {
      final target = widget.initial;
      if (target != null) {
        // `copyWith(iconPath: null)` стирает иконку (sentinel в
        // `ProfileEntry.copyWith`) — ручная сборка конструктором больше
        // не нужна и не теряет новые поля модели.
        await widget.store.updateProfile(
          target.id,
          target.copyWith(name: name, iconPath: currentIconPath),
        );
      } else {
        await widget.store.addProfile(
          ProfileEntry(id: 0, name: name, iconPath: currentIconPath),
        );
      }
      await _cleanupIcons(saved: true);
      if (mounted) Navigator.pop(context, true);
    } on PendingWriteExceptionBase catch (e) {
      // Pending — не ошибка: профиль сохранён (в pending-файл), поэтому
      // иконки чистим как при обычном успехе и закрываем диалог как успех.
      await _cleanupIcons(saved: true);
      if (mounted) {
        // Warning внутри диалога допустим, т.к. диалог сразу закрывается
        // (`Navigator.pop` ниже): оверлея уже нет, SnackBar виден.
        MessageNotifier.showWarning(
          'Сохранено, но не в основной файл '
          '(обнаружено повреждение: ${e.pendingBases.join(", ")}). '
          'Разрешите карантин в диалоге восстановления.',
          context,
        );
        Navigator.pop(context, true);
      }
    } on RepositoryException catch (e) {
      if (mounted) {
        setState(() => _saveError = describeRepositoryException(e));
      }
    } on StateError catch (e) {
      if (mounted) {
        setState(() => _saveError = describeStateError(e));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saveError = 'Не удалось сохранить: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(isEditing ? 'Редактировать профиль' : 'Новый профиль'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DialogErrorBanner(message: _saveError),
          Flexible(
            child: SingleChildScrollView(
              child: Form(
                key: _formKey,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        _AvatarPreview(iconPath: currentIconPath),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.stretch,
                            children: [
                              ElevatedButton.icon(
                                onPressed: _pickIcon,
                                icon: const Icon(Icons.image),
                                label: const Text('Выбрать иконку'),
                              ),
                              if (currentIconPath != null)
                                TextButton.icon(
                                  onPressed: _removeIcon,
                                  icon: const Icon(Icons.clear),
                                  label: const Text('Убрать'),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: nameController,
                      autofocus: !isEditing,
                      maxLength: 200,
                      decoration: const InputDecoration(
                        labelText: 'Имя профиля',
                        helperText: 'до 200 символов',
                        border: OutlineInputBorder(),
                        errorMaxLines: 3,
                      ),
                      validator: (value) {
                        final name = value?.trim() ?? '';
                        if (name.isEmpty) {
                          return 'Название не может быть пустым';
                        }
                        if (name.length > 200) {
                          return 'Название не может быть длиннее 200 символов';
                        }
                        final exists = widget.store.profiles.any((p) =>
                            p.name.toLowerCase() ==
                                name.toLowerCase() &&
                            p.id != initialId);
                        if (exists) {
                          return 'Профиль с таким названием уже существует';
                        }
                        return null;
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _cancel,
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: _save,
          child: Text(isEditing ? 'Сохранить' : 'Добавить'),
        ),
      ],
    );
  }
}

/// Аватар профиля: файл иконки, если он есть; иначе серая заглушка.
class _AvatarPreview extends StatelessWidget {
  final String? iconPath; // Теперь здесь хранится ИМЯ файла

  const _AvatarPreview({required this.iconPath});

  @override
  Widget build(BuildContext context) {
    // Собираем полный путь
    final fullPath = resolveIconPath(iconPath);
    final hasIcon = fullPath != null && File(fullPath).existsSync();
    
    if (hasIcon) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.file(
          File(fullPath), // Используем полный путь
          width: 72,
          height: 72,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _placeholder(context),
        ),
      );
    }
    return _placeholder(context);
  }

  Widget _placeholder(BuildContext context) {
    // Темизированные цвета вместо фиксированных серых оттенков: в
    // тёмной теме серый фон/иконка «из другой темы» выглядят инородно.
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: 72,
      height: 72,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        Icons.person,
        size: 40,
        color: colorScheme.onSurfaceVariant,
      ),
    );
  }
}