import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';

import 'file_picker_provider.dart';

String? _iconsDirPath;

@visibleForTesting
void resetIconPickerForTesting() {
  _iconsDirPath = null;
}

/// Инициализирует кэш пути к иконкам. Вызывать в main().
Future<void> initIconPicker() async {
  final appDir = await getApplicationDocumentsDirectory();
  _iconsDirPath = '${appDir.path}/icons';
}

/// Собирает полный путь из имени файла (например, 'icon_123.png').
/// Возвращает null, если имя пустое или [initIconPicker] не вызывался.
String? resolveIconPath(String? fileName) {
  if (fileName == null || fileName.isEmpty || _iconsDirPath == null) {
    return null;
  }
  return '$_iconsDirPath/$fileName';
}
// -------------

/// Расширения, которые сохраняются «как есть».
///
/// Остальные (`gif`, `bmp`, `heic` и неизвестные) по-прежнему
/// сохраняются как `.png` (fallback): расширять whitelist без проверки,
/// что `Image.file` читает формат на всех целевых платформах, — отдельная
/// задача. См. `09-known-issues.md § Watchlist`.
const Set<String> _allowedIconExtensions = {'png', 'jpg', 'jpeg', 'webp'};

/// Имя файла иконки для исходного пути: `icon_<timestamp>.<ext>`.
///
/// Расширение берётся из исходника (в нижнем регистре, без точки) и
/// только из [_allowedIconExtensions]; иначе — `png`. Вынесено из
/// [pickAndSaveIcon] отдельной функцией, чтобы покрывать правило
/// тестом без конструирования `PlatformFile` (`base`-класс снаружи не
/// реализуется, см. `07-utilities.md § FilePickerProvider`).
@visibleForTesting
String buildIconFileName(String sourcePath, int timestamp) {
  var ext = p.extension(sourcePath).toLowerCase().replaceFirst('.', '');
  if (!_allowedIconExtensions.contains(ext)) ext = 'png';
  return 'icon_$timestamp.$ext';
}

/// Открывает системный диалог выбора изображения и копирует выбранный файл
/// в подпапку `icons/` внутри каталога документов приложения.
///
/// Имя файла сохраняет реальное расширение исходника (из
/// [_allowedIconExtensions]) — JPEG не превращается в `.png` с
/// JPEG-содержимым при шаринге наружу.
///
/// Возвращает абсолютный путь к сохранённой иконке или `null`, если
/// пользователь отменил выбор.
Future<String?> pickAndSaveIcon() async {
  final result = await FilePickerProvider.pickFile(type: FileType.image);
  if (result == null || result.path == null) return null;

  final source = File(result.path!);
  if (!await source.exists()) return null;

  final appDir = await getApplicationDocumentsDirectory();
  final iconsDir = Directory('${appDir.path}/icons');
  if (!await iconsDir.exists()) {
    await iconsDir.create(recursive: true);
  }

  final timestamp = DateTime.now().millisecondsSinceEpoch;
  final fileName = buildIconFileName(result.path!, timestamp);
  final saved = File('${iconsDir.path}/$fileName');
  await source.copy(saved.path);

  return fileName;
}

/// Удаляет файл иконки с диска.
///
/// Принимает как имя файла (`icon_123.png`), так и полный путь
/// (для обратной совместимости со старыми записями).
/// Молча ничего не делает, если файл уже отсутствует, имя `null` или
/// [initIconPicker] ещё не вызывался (каталог иконок неизвестен —
/// путь не собираем, как и в [resolveIconPath]).
Future<void> deleteIconFile(String? fileName) async {
  if (fileName == null || fileName.isEmpty) return;
  try {
    // Если передан путь с разделителями (старый формат), удаляем напрямую.
    // Иначе собираем путь внутри папки icons/.
    final hasSeparator = fileName.contains('/') || fileName.contains('\\');

    final path = hasSeparator ? fileName : resolveIconPath(fileName);
    if (path == null) {
      // `initIconPicker` не вызывался: каталог иконок неизвестен,
      // удалять нечего. Без этого пришлось бы дёргать
      // `getApplicationDocumentsDirectory()` (в тестах — platform
      // channel, в fake-async `testWidgets` await зависает).
      return;
    }
    final file = File(path);

    if (await file.exists()) {
      await file.delete();
    }
  } catch (e) {
    // Best-effort: ошибка удаления не должна ронять удаление профиля
    debugPrint('deleteIconFile: $e');
  }
}

Future<void> deleteAllIcons() async {
  try {
    final appDir = await getApplicationDocumentsDirectory();
    final iconsDir = Directory('${appDir.path}/icons');
    if (!await iconsDir.exists()) return;
    await for (final entity in iconsDir.list()) {
      if (entity is File) {
        final name = entity.path.split(Platform.pathSeparator).last;
        if (name.startsWith('icon_')) await entity.delete();
      }
    }
  } catch (e) {
    debugPrint('deleteAllIcons: $e');
  }
}