// lib/utils/timestamp.dart

/// Форматирует дату/время в `YYYY-MM-DDTHH-MM-SS`.
///
/// Формат выбран так, чтобы лексикографический порядок имён файлов
/// совпадал с хронологическим (`.` < `-` < `_` < цифры). На этом
/// свойстве держатся:
///  * `BackupManager._pruneOldAutoBackups` — сортировка по `path.compareTo`;
///  * `BackupManager._tryRestoreFromAnyBackup` — «свежий первым»;
///  * `DataManager._quarantine` — выбор свободного имени `_1`, `_2`, …
///  * `DataManager.applyRecovery` — `pre-recovery-<ts>[_N].json`.
///
/// Секундная точность. Уникальность при коллизии в одну секунду —
/// суффикс `_1`, `_2`, … на стороне вызывающего (см. `_createAutoBackup`,
/// `_quarantine`, `applyRecovery`). Менять формат только вместе
/// со всеми потребителями — иначе сломается сортировка.
String formatTimestamp(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}T'
      '${two(d.hour)}-${two(d.minute)}-${two(d.second)}';
}