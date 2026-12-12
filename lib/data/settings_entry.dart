import 'profile_owned_entry.dart';
import 'json_helpers.dart';
import 'tree_font_sizes.dart';

class SettingsEntry extends ProfileOwnedEntry {
  final String? gender;
  final int? age;
  final double? weight;
  final double? height;

  final bool showWeight;
  final bool showSets;
  final bool showReps;
  final bool showTonnage;
  final bool showOneRM;
  final bool showFiveRM;

  final int defaultSets;
  final int defaultReps;

  /// Обучающие подсказки в журнале тренировок: пользователь хоть раз
  /// сделал двойной тап (отметить выполнение).
  final bool workoutTipsDoubleTapSeen;

  /// Пользователь хоть раз открыл длинное нажатие (меню действий).
  final bool workoutTipsLongPressSeen;  

  /// Тема оформления: 'system' / 'light' / 'dark'.
  /// Дефолт — 'system' (следует за ОС).
  final String themeMode;

  /// Длительность отдыха по умолчанию, сек.
  /// Используется диалогом таймера как стартовое значение.
  final int restDurationSeconds;

  /// «Выполнять упражнение по подходам»: двойной тап по карточке ведёт
  /// счётчик `WorkoutEntry.completedSets` (0 → 1 → … → sets), а не просто
  /// переключает `isExec`. Per-profile, как тема.
  final bool trackSetsProgress;

  /// «Запускать таймер между подходами»: после промежуточного подхода
  /// автоматически стартует таймер отдыха на [restDurationSeconds].
  /// Действует только при включённом [trackSetsProgress] — в UI вторая
  /// настройка недоступна без первой.
  final bool autoStartRestTimer;

  /// Пользовательские размеры шрифтов деревьев (журнал, измерения,
  /// упражнения, тренировочные дни). Per-profile, как тема.
  ///
  /// Non-nullable: «сброс» — это [TreeFontSizes.standard], отдельного
  /// clear-флага не нужно.
  final TreeFontSizes treeFontSizes;

  // Конструктор не `const`: `BaseEntry.id` мутабелен (осознанное исключение).
  SettingsEntry({
    required super.id,
    super.profileId = -1,
    this.gender,
    this.age,
    this.weight,
    this.height,
    this.showWeight = true,
    this.showSets = false,
    this.showReps = false,
    this.showTonnage = false,
    this.showOneRM = false,
    this.showFiveRM = false,
    this.defaultSets = 3,
    this.defaultReps = 12,
    this.workoutTipsDoubleTapSeen = false,
    this.workoutTipsLongPressSeen = false,
    this.themeMode = 'system',
    this.restDurationSeconds = 90,
    this.trackSetsProgress = false,
    this.autoStartRestTimer = false,
    this.treeFontSizes = TreeFontSizes.standard,
  });

  @override
  Map<String, dynamic> toMap() => {
        ...super.toMap(), // id + profileId
        'gender': gender,
        'age': age,
        'weightKg': weight,
        'height': height,
        // iconPath намеренно не пишем — поле deprecated
        'showWeight': showWeight,
        'showSets': showSets,
        'showReps': showReps,
        'showTonnage': showTonnage,
        'showOneRM': showOneRM,
        'showFiveRM': showFiveRM,
        'defaultSets': defaultSets,
        'defaultReps': defaultReps,
        'workoutTipsDoubleTapSeen': workoutTipsDoubleTapSeen,
        'workoutTipsLongPressSeen': workoutTipsLongPressSeen,
        'themeMode': themeMode,
        'restDurationSeconds': restDurationSeconds,
        'trackSetsProgress': trackSetsProgress,
        'autoStartRestTimer': autoStartRestTimer,
        // Терпимое чтение вложенного объекта — см. `03-data-model.md
        // § Контракт fromMap/toMap` (осознанное исключение).
        'treeFontSizes': treeFontSizes.toMap(),
      };

  factory SettingsEntry.fromMap(Map<String, dynamic> map) {
    return SettingsEntry(
      id: int.tryParse(map['id']?.toString() ?? '') ?? 0,
      profileId: asIntOr(map['profileId'], -1, field: 'profileId'),
      gender: asStringOrNull(map['gender'], field: 'gender'),
      age: asIntOrNull(map['age'], field: 'age'),
      weight: asDoubleOrNull(map['weightKg'], field: 'weightKg'),
      height: asDoubleOrNull(map['height'], field: 'height'),
      showWeight: asBoolOr(map['showWeight'], true, field: 'showWeight'),
      showSets: asBoolOr(map['showSets'], false, field: 'showSets'),
      showReps: asBoolOr(map['showReps'], false, field: 'showReps'),
      showTonnage: asBoolOr(map['showTonnage'], false, field: 'showTonnage'),
      showOneRM: asBoolOr(map['showOneRM'], false, field: 'showOneRM'),
      showFiveRM: asBoolOr(map['showFiveRM'], false, field: 'showFiveRM'),
      defaultSets: asIntOr(map['defaultSets'], 3, field: 'defaultSets'),
      defaultReps: asIntOr(map['defaultReps'], 12, field: 'defaultReps'),
      workoutTipsDoubleTapSeen: asBoolOr(
        map['workoutTipsDoubleTapSeen'], false,
        field: 'workoutTipsDoubleTapSeen',
      ),
      workoutTipsLongPressSeen: asBoolOr(
        map['workoutTipsLongPressSeen'], false,
        field: 'workoutTipsLongPressSeen',
      ),
      themeMode: asStringOr(map['themeMode'], 'system', field: 'themeMode'),
      restDurationSeconds: asIntOr(map['restDurationSeconds'], 90, field: 'restDurationSeconds'),
      trackSetsProgress:
          asBoolOr(map['trackSetsProgress'], false, field: 'trackSetsProgress'),
      autoStartRestTimer:
          asBoolOr(map['autoStartRestTimer'], false, field: 'autoStartRestTimer'),
      treeFontSizes: TreeFontSizes.fromMap(map['treeFontSizes']),
    );
  }

  /// Возвращает копию с заменой указанных полей.
  ///
  /// Nullable-поля (`gender`, `age`, `weight`, `height`) сбрасываются
  /// в `null` **только** через clear-флаги: `copyWith(clearWeight: true)`.
  /// Без них null-значение аргумента означает «не менять поле».
  /// `defaultSets` / `defaultReps` / `treeFontSizes` — non-nullable,
  /// clear-флагов нет (сброс размеров — через `TreeFontSizes.standard`).
  SettingsEntry copyWith({
    int? id,
    int? profileId,
    String? gender,
    int? age,
    double? weight,
    double? height,
    bool? showWeight,
    bool? showSets,
    bool? showReps,
    bool? showTonnage,
    bool? showOneRM,
    bool? showFiveRM,
    int? defaultSets,
    int? defaultReps,
    bool? workoutTipsDoubleTapSeen,
    bool? workoutTipsLongPressSeen,
    String? themeMode,
    int? restDurationSeconds,
    bool? trackSetsProgress,
    bool? autoStartRestTimer,
    TreeFontSizes? treeFontSizes,
    bool clearGender = false,
    bool clearAge = false,
    bool clearWeight = false,
    bool clearHeight = false,
  }) {
    return SettingsEntry(
      id: id ?? this.id,
      profileId: profileId ?? this.profileId,
      gender: clearGender ? null : (gender ?? this.gender),
      age: clearAge ? null : (age ?? this.age),
      weight: clearWeight ? null : (weight ?? this.weight),
      height: clearHeight ? null : (height ?? this.height),
      showWeight: showWeight ?? this.showWeight,
      showSets: showSets ?? this.showSets,
      showReps: showReps ?? this.showReps,
      showTonnage: showTonnage ?? this.showTonnage,
      showOneRM: showOneRM ?? this.showOneRM,
      showFiveRM: showFiveRM ?? this.showFiveRM,
      defaultSets: defaultSets ?? this.defaultSets,
      defaultReps: defaultReps ?? this.defaultReps,
      workoutTipsDoubleTapSeen: workoutTipsDoubleTapSeen ?? this.workoutTipsDoubleTapSeen,
      workoutTipsLongPressSeen: workoutTipsLongPressSeen ?? this.workoutTipsLongPressSeen,
      themeMode: themeMode ?? this.themeMode,
      restDurationSeconds: restDurationSeconds ?? this.restDurationSeconds,
      trackSetsProgress: trackSetsProgress ?? this.trackSetsProgress,
      autoStartRestTimer: autoStartRestTimer ?? this.autoStartRestTimer,
      treeFontSizes: treeFontSizes ?? this.treeFontSizes,
    );
  }
}
