import 'package:material_ui/material_ui.dart';

/// Sticky-баннер статуса внутри диалога: ошибка или информация.
///
/// Живёт в шапке `content`, вне `SingleChildScrollView`, чтобы не уезжать
/// при скролле и не теряться за нижними полями. Занимает высоту только
/// когда [message] не null и не пустой — `SizedBox.shrink()` в норме,
/// layout не дёргается.
///
/// Почему не `MessageNotifier`: `SnackBar` рисуется `Scaffold`-ом **под**
/// маршрутом диалога и не виден, пока диалог открыт. Поэтому результат
/// операции внутри диалога показывается этим баннером, а `MessageNotifier`
/// — только после `pop` (см. `[06-ui.md § Общие виджеты]`).
///
/// [isError] == true — семантика ошибки (`errorContainer`), `false` —
/// нейтральное информационное сообщение (`secondaryContainer`).
class DialogStatusBanner extends StatelessWidget {
  final String? message;
  final bool isError;

  const DialogStatusBanner({
    super.key,
    required this.message,
    this.isError = true,
  });

  @override
  Widget build(BuildContext context) {
    final text = message?.trim() ?? '';
    if (text.isEmpty) return const SizedBox.shrink();

    final colorScheme = Theme.of(context).colorScheme;
    final background =
        isError ? colorScheme.errorContainer : colorScheme.secondaryContainer;
    final foreground = isError
        ? colorScheme.onErrorContainer
        : colorScheme.onSecondaryContainer;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.info_outline,
            size: 20,
            color: foreground,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 13, color: foreground),
            ),
          ),
        ],
      ),
    );
  }
}
