import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

/// Общий провайдер выбора файла — единая DI-точка для тестов.
///
/// Используется в:
///  * `icon_picker.dart` — выбор картинки профиля;
///  * `backup_manager.dart` — выбор ZIP для restore;
///  * `exchange/` (PR5) — выбор файла обмена для импорта.
///
/// В тестах подменяется целиком (`FilePickerProvider.pickFile = ...`),
/// затем восстанавливается через `FilePickerProvider.reset()`.
/// Все три места больше не используют `FilePicker.pickFile` напрямую.
class FilePickerProvider {
  /// Дефолтная реализация — прямой вызов `FilePicker.pickFile`.
  /// `dialogTitle` / `type` / `allowedExtensions` — прокидываются как есть.
  static Future<PlatformFile?> Function({
    String? dialogTitle,
    FileType type,
    List<String>? allowedExtensions,
  }) pickFile = _defaultPickFile;

  static Future<PlatformFile?> _defaultPickFile({
    String? dialogTitle,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
  }) =>
      FilePicker.pickFile(
        dialogTitle: dialogTitle,
        type: type,
        allowedExtensions: allowedExtensions,
      );

  @visibleForTesting
  static void reset() {
    pickFile = _defaultPickFile;
  }
}