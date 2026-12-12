import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

/// Итог `ExchangeSharing.shareBytes`.
///
/// **Это данные, а не UI-сообщение.** UI (диалог экспорта) интерпретирует
/// outcome в `MessageNotifier.showInfo/Error` или `DialogErrorBanner`.
enum ShareOutcome {
  /// Файл передан через системный share — `ShareResultStatus.success`
  /// **или** `ShareResultStatus.unavailable` (Windows ≥ 10 1809:
  /// результат недоступен, но share-UI уже показан — это не отмена).
  shared,

  /// `SharePlus` вернул `ShareResultStatus.dismissed` — пользователь
  /// закрыл share-диалог. Не ошибка. Раньше сюда попадал любой
  /// не-`success`, включая `unavailable` (на Windows это давало
  /// ложное «Экспорт отменён»).
  dismissed,

  /// Исключение при вызове `share` — message в `error`.
  failed,
}

String _mimeTypeFor(String fileName) {
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.xlsx')) {
    return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  }
  if (lower.endsWith('.zip')) return 'application/zip';
  return 'application/octet-stream';
}

/// Провайдер и хелпер для шаринга файлов экспорта/импорта.
///
/// Bytes передаются через `XFile.fromData` — **без создания temp-файла**
/// на диске. Это устраняет:
///  * `PathAccessException` на Windows (файл оставался занятым после
///    `XFile(path)` и блокировал `Directory.delete` в `tearDown` тестов);
///  * риск зависания в fake-async `testWidgets` на `await writeAsBytes`.
///
/// `shareProvider` — единственная DI-точка; подменяется в тестах.
class ExchangeSharing {
  @visibleForTesting
  static Future<ShareResult> Function(ShareParams) shareProvider =
      (params) => SharePlus.instance.share(params);

  @visibleForTesting
  static void reset() {
    shareProvider = (params) => SharePlus.instance.share(params);
  }

  /// Отдаёт [bytes] через системный Share под именем [fileName].
  ///
  /// Возвращает [ShareOutcomeResult] (не бросает — caller-UI
  /// интерпретирует outcome).
  static Future<ShareOutcomeResult> shareBytes({
    required List<int> bytes,
    required String fileName,
    required String text,
  }) async {
    try {
      final result = await shareProvider(
        ShareParams(
          files: [
            XFile.fromData(
              Uint8List.fromList(bytes),
              name: fileName,
              mimeType: _mimeTypeFor(fileName),
            ),
          ],
          fileNameOverrides: [fileName],
          text: text,
        ),
      );
      final ShareOutcome outcome;
      switch (result.status) {
        case ShareResultStatus.success:
        case ShareResultStatus.unavailable:
          // `unavailable` (Windows >= 10 1809) — «результат недоступен»,
          // а не «share недоступен»: файл уже отдан системе.
          outcome = ShareOutcome.shared;
        case ShareResultStatus.dismissed:
          outcome = ShareOutcome.dismissed;
      }
      return ShareOutcomeResult(
        outcome: outcome,
        shareResult: result,
      );
    } catch (e) {
      debugPrint('ExchangeSharing.shareBytes failed: $e');
      return ShareOutcomeResult(
        outcome: ShareOutcome.failed,
        error: 'Не удалось поделиться файлом: $e',
      );
    }
  }
}

class ShareOutcomeResult {
  final ShareOutcome outcome;
  final ShareResult? shareResult;
  final String? error;

  const ShareOutcomeResult({
    required this.outcome,
    this.shareResult,
    this.error,
  });
}