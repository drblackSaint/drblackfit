import 'package:material_ui/material_ui.dart';

import 'dialog_status_banner.dart';

/// Sticky-баннер для ошибок сохранения внутри диалога.
///
/// Живёт в шапке `content`, вне `SingleChildScrollView`, чтобы не уезжать
/// при скролле и не теряться за нижними полями. Занимает высоту только
/// когда [message] не null и не пустой — `SizedBox.shrink()` в норме,
/// layout не дёргается.
///
/// Назначение — только непредсказуемые ошибки сохранения (диск упал,
/// store бросил StateError и т.п.). Для валидации отдельных полей
/// используйте `errorText` у `TextFormField` / `NumberFieldWithButtons` /
/// `DropdownWithActions`.
///
/// Запрет: внутри диалогов не вызывать `MessageNotifier.showError/showInfo` —
/// `SnackBar` рисуется под `Navigator`-оверлеем и не виден поверх диалога.
/// Для save-ошибок — этот баннер, для валидации — inline.
///
/// Реализация — [DialogStatusBanner] с `isError: true`; это же семейство
/// используется для информационных сообщений внутри диалогов
/// (например, результата восстановления из карантина).
class DialogErrorBanner extends StatelessWidget {
  final String? message;

  const DialogErrorBanner({super.key, required this.message});

  @override
  Widget build(BuildContext context) => DialogStatusBanner(message: message);
}
