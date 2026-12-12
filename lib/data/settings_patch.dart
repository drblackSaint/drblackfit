import 'settings_entry.dart';
import 'tree_font_sizes.dart';

/// Частичное изменение настроек активного профиля.
///
/// Отсутствующее поле = «не менять». Nullable-поля очищаются только
/// clear-флагами (как в `SettingsEntry.copyWith`): `clearWeight: true`.
/// Не содержит `id`, `profileId` (нормализует store) и `workoutTips*`
/// (внутренние флаги, пишутся только `mark*`/`dismissWorkoutTips`).
///
/// Не сериализуется: это runtime-объект для `AppDataStore.patchSettings`.
/// См. `03-data-model.md § SettingsPatch`.
class SettingsPatch {
  final String? gender;
  final int? age;
  final double? weight;
  final double? height;

  final bool? showWeight;
  final bool? showSets;
  final bool? showReps;
  final bool? showTonnage;
  final bool? showOneRM;
  final bool? showFiveRM;

  final int? defaultSets;
  final int? defaultReps;
  final String? themeMode;
  final int? restDurationSeconds;
  final bool? trackSetsProgress;
  final bool? autoStartRestTimer;
  final TreeFontSizes? treeFontSizes;

  final bool clearGender;
  final bool clearAge;
  final bool clearWeight;
  final bool clearHeight;

  const SettingsPatch({
    this.gender,
    this.age,
    this.weight,
    this.height,
    this.showWeight,
    this.showSets,
    this.showReps,
    this.showTonnage,
    this.showOneRM,
    this.showFiveRM,
    this.defaultSets,
    this.defaultReps,
    this.themeMode,
    this.restDurationSeconds,
    this.trackSetsProgress,
    this.autoStartRestTimer,
    this.treeFontSizes,
    this.clearGender = false,
    this.clearAge = false,
    this.clearWeight = false,
    this.clearHeight = false,
  });

  /// Полный патч из готовой записи: все редактируемые поля «как есть»,
  /// nullable-поля — с clear-флагом, если они `null`.
  ///
  /// Используется тестами для полного seed (замена полного сохранения
  /// записи) и guard-тестом «новое поле не забыто». Экран настроек
  /// его **не** использует: он патчит только свои 9 групп полей.
  ///
  /// **Важно:** это **полная замена** редактируемых полей — частичная
  /// запись сбросит всё, чего в ней нет. Так и задумано для seed'ов,
  /// но для точечных правок нужен обычный `SettingsPatch`.
  ///
  /// `themeMode` копируется как есть. Если запись создана без явной
  /// темы, это `'system'` — то есть полная замена выставит `system`,
  /// а не сохранит прежнюю тему (отдельной preserve-эвристики больше нет).
  factory SettingsPatch.fromEntry(SettingsEntry entry) => SettingsPatch(
    gender: entry.gender,
    clearGender: entry.gender == null,
    age: entry.age,
    clearAge: entry.age == null,
    weight: entry.weight,
    clearWeight: entry.weight == null,
    height: entry.height,
    clearHeight: entry.height == null,
    showWeight: entry.showWeight,
    showSets: entry.showSets,
    showReps: entry.showReps,
    showTonnage: entry.showTonnage,
    showOneRM: entry.showOneRM,
    showFiveRM: entry.showFiveRM,
    defaultSets: entry.defaultSets,
    defaultReps: entry.defaultReps,
    themeMode: entry.themeMode,
    restDurationSeconds: entry.restDurationSeconds,
    trackSetsProgress: entry.trackSetsProgress,
    autoStartRestTimer: entry.autoStartRestTimer,
    treeFontSizes: entry.treeFontSizes,
  );

  /// Применяет патч к [base]: поля, которых нет в патче, сохраняются.
  ///
  /// `clearX: true` побеждает значение в том же патче (контракт
  /// `SettingsEntry.copyWith`).
  SettingsEntry applyTo(SettingsEntry base) => base.copyWith(
    gender: gender,
    age: age,
    weight: weight,
    height: height,
    showWeight: showWeight,
    showSets: showSets,
    showReps: showReps,
    showTonnage: showTonnage,
    showOneRM: showOneRM,
    showFiveRM: showFiveRM,
    defaultSets: defaultSets,
    defaultReps: defaultReps,
    themeMode: themeMode,
    restDurationSeconds: restDurationSeconds,
    trackSetsProgress: trackSetsProgress,
    autoStartRestTimer: autoStartRestTimer,
    treeFontSizes: treeFontSizes,
    clearGender: clearGender,
    clearAge: clearAge,
    clearWeight: clearWeight,
    clearHeight: clearHeight,
  );

  /// Накладывает [other] поверх этого патча.
  ///
  /// Для каждого поля, если [other] его задаёт (значение или clear-флаг),
  /// берётся [other]; иначе — текущее. «Последнее» побеждает. Значение из
  /// [other] снимает прежний clear-флаг, а clear-флаг обнуляет значение.
  SettingsPatch merge(SettingsPatch other) {
    final hasGender = other.gender != null || other.clearGender;
    final hasAge = other.age != null || other.clearAge;
    final hasWeight = other.weight != null || other.clearWeight;
    final hasHeight = other.height != null || other.clearHeight;
    return SettingsPatch(
      gender: hasGender ? other.gender : gender,
      clearGender: hasGender ? other.clearGender : clearGender,
      age: hasAge ? other.age : age,
      clearAge: hasAge ? other.clearAge : clearAge,
      weight: hasWeight ? other.weight : weight,
      clearWeight: hasWeight ? other.clearWeight : clearWeight,
      height: hasHeight ? other.height : height,
      clearHeight: hasHeight ? other.clearHeight : clearHeight,
      showWeight: other.showWeight ?? showWeight,
      showSets: other.showSets ?? showSets,
      showReps: other.showReps ?? showReps,
      showTonnage: other.showTonnage ?? showTonnage,
      showOneRM: other.showOneRM ?? showOneRM,
      showFiveRM: other.showFiveRM ?? showFiveRM,
      defaultSets: other.defaultSets ?? defaultSets,
      defaultReps: other.defaultReps ?? defaultReps,
      themeMode: other.themeMode ?? themeMode,
      restDurationSeconds: other.restDurationSeconds ?? restDurationSeconds,
      trackSetsProgress: other.trackSetsProgress ?? trackSetsProgress,
      autoStartRestTimer: other.autoStartRestTimer ?? autoStartRestTimer,
      treeFontSizes: other.treeFontSizes ?? treeFontSizes,
    );
  }

  /// Копия без `themeMode` — чтобы неудачная запись темы не применилась
  /// позже и не воскресла из pending.
  SettingsPatch withoutThemeMode() => SettingsPatch(
    gender: gender,
    age: age,
    weight: weight,
    height: height,
    showWeight: showWeight,
    showSets: showSets,
    showReps: showReps,
    showTonnage: showTonnage,
    showOneRM: showOneRM,
    showFiveRM: showFiveRM,
    defaultSets: defaultSets,
    defaultReps: defaultReps,
    restDurationSeconds: restDurationSeconds,
    trackSetsProgress: trackSetsProgress,
    autoStartRestTimer: autoStartRestTimer,
    treeFontSizes: treeFontSizes,
    clearGender: clearGender,
    clearAge: clearAge,
    clearWeight: clearWeight,
    clearHeight: clearHeight,
  );

  /// Ни одного поля/clear-флага.
  bool get isEmpty =>
      gender == null &&
      age == null &&
      weight == null &&
      height == null &&
      showWeight == null &&
      showSets == null &&
      showReps == null &&
      showTonnage == null &&
      showOneRM == null &&
      showFiveRM == null &&
      defaultSets == null &&
      defaultReps == null &&
      themeMode == null &&
      restDurationSeconds == null &&
      trackSetsProgress == null &&
      autoStartRestTimer == null &&
      treeFontSizes == null &&
      !clearGender &&
      !clearAge &&
      !clearWeight &&
      !clearHeight;
}
