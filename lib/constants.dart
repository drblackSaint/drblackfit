// lib/constants.dart
import 'package:material_ui/material_ui.dart';

/// Имена файлов для хранения данных
const String kWorkoutsFileName = 'workouts.json';
const String kExercisesFileName = 'exercises.json';
const String kCategoriesFileName = 'categories.json';
const String kSettingsFileName = 'settings.json';
const String kTrainingDayFileName = 'trainingday.json';
const String kMeasurementCategoriesFileName = 'measurement_categories.json';
const String kMeasurementsFileName = 'measurements.json';
const String kDayCategoriesFileName = 'day_categories.json';
const String kProfilesFileName = 'profiles.json';
const String kAppStateFileName = 'app_state.json';

/// Версия приложения для «О программе».
///
/// Должна совпадать с `version` в `pubspec.yaml` без суффикса сборки `+N`;
/// синхронность проверяет `test/unit/app_version_test.dart`.
const String kAppVersion = '0.10.0';

/// Имя дефолтного профиля, который создаёт `_populateIfNeeded` на
/// свежей установке. Одна точка правды: используется и при создании
/// профиля, и в `AppDataStore.hasBackupWorthyData` (эвристика
/// «свежая установка»), и в `BackupManager.restore` (`hadData`).
const String kDefaultProfileName = 'Основной';

/// Полный набор JSON-файлов, которые всегда присутствуют в валидном
/// backup DrBlackFit. Используется при восстановлении (`BackupManager.
/// _isDrBlackFitBackup`): ZIP, в котором нет **всех** этих файлов, не
/// является резервной копией приложения — отклоняется до создания
/// auto-backup и до распаковки.
///
/// Почему «все», а не «хотя бы один»: `_populateIfNeeded` при первом
/// запуске создаёт отсутствующие файлы, поэтому любой backup, сделанный
/// этим приложением, содержит все 10. Чужой архив (книга, фото, ZIP
/// другого приложения) не содержит ни одного или содержит частично —
/// отсекается.
const Set<String> kKnownJsonFiles = {
  kWorkoutsFileName,
  kExercisesFileName,
  kCategoriesFileName,
  kSettingsFileName,
  kTrainingDayFileName,
  kMeasurementCategoriesFileName,
  kMeasurementsFileName,
  kDayCategoriesFileName,
  kProfilesFileName,
  kAppStateFileName,
};

/// Верхний лимит размера входного ZIP (backup/restore и data exchange).
///
/// 50 МБ — запас 25× к реальным данным пользователя (единицы МБ при
/// тысячах записей за годы). Защита от zip bomb: и restore, и import
/// проверяют длину файла/байтов до разбора.
///
/// См. `plans/spec/05-features.md` (backup/restore) и
/// `plans/spec/09-known-issues.md` (zip bomb через ratio — Watchlist).
const int kMaxImportFileSizeBytes = 50 * 1024 * 1024;

const Color addButton = Color.fromARGB(115, 76, 175, 79);
const Color editButton = Color.fromARGB(164, 255, 153, 0);
const Color deleteButton = Color.fromARGB(255, 224, 62, 50);

/// Таймер отдыха.
const int kDefaultRestDurationSeconds = 90;
const int kRestDurationMinSeconds = 10;
const int kRestDurationMaxSeconds = 3600;
const List<int> kRestDurationOptions = [60, 90, 120, 180];

/// Задержка между «одиночным» и «двойным» тапом по карточке записи.
///
/// Короткая → выделение быстрее, но двойной тап сложнее попасть.
/// Длинная → комфортнее двойной тап, но выделение «тормозит».
/// Стандартный Flutter kDoubleTapTimeout = 300 мс; здесь таймером
/// управляем сами (см. `_onCardTap`), поэтому значение совпадает со
/// стандартом: на 200 мс двойной тап в зале/в перчатках распознавался
/// как два одиночных.
///
/// Таймер одиночного тапа отменяется обработчиками нижних кнопок
/// журнала (`_cancelPendingCardTap`), чтобы тап по карточке и сразу
/// тап по кнопке не давали «фантомного» выделения через эту задержку.
///
/// Одна точка настройки: меняйте и проверяйте на устройстве.
const int kCardSingleTapDelayMs = 300;

/// Debounce автоприменения текстовых полей `SettingsScreen`.
///
/// Текстовые поля пишут в store не на каждый символ, а после паузы;
/// submit/потеря фокуса/back флашат немедленно. 400 мс — компромисс между
/// «сразу видно» и отсутствием записи файла на каждый keystroke.
const int kSettingsSaveDebounceMs = 400;

/// Единственная локаль приложения (ru-RU).
///
/// Продукт одноязычный (`01-product.md § Scope`), `en-US` fallback не
/// нужен. Одна точка правды: `MaterialApp.locale`/`supportedLocales`,
/// `showDatePicker` и все диалоги с датами.
///
/// `Locale` приходит из `package:flutter/material.dart` (`dart:ui`
/// импортировать не нужно — иначе `unnecessary_import`).
const Locale kAppLocale = Locale('ru', 'RU');

/// Короткие имена base'ов, для которых `AppDataStore.refreshCorruptionInfo`
/// собирает сводку и которые показываются в `showCorruptionDialog`.
///
/// `app_state` **не** включён: у него спец-режим (pending не используется,
/// main перезаписывается напрямую при следующем save), в UI его не
/// показываем.
///
/// Порядок фиксирован — стабильный вывод в UI и тестах. Значения
/// совпадают с ключами `_managerByBase` в `AppDataStore`.
const List<String> kCorruptionBases = [
  'workouts',
  'exercises',
  'categories',
  'trainingday',
  'settings',
  'measurement_categories',
  'measurements',
  'day_categories',
  'profiles',
];
