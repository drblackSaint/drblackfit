import 'package:flutter/foundation.dart';

/// Пользовательские размеры шрифтов деревьев (лог. px).
///
/// Immutable value object, не Entity: нет id, нет profileId. Живёт внутри
/// [SettingsEntry] и сериализуется вложенным объектом `treeFontSizes`.
///
/// Конструктор значения **не клампит** (const): нормализация — на границах
/// входа (`fromMap`, `AppDataStore.treeFontSizes`, `_loadSettings`).
@immutable
class TreeFontSizes {
  static const int minSize = 10;
  static const int maxSize = 32;

  /// Диапазон производных размеров: подписи/акценты могут быть чуть ниже
  /// минимума ползунка и чуть выше максимума.
  static const int _minDerived = 9;
  static const int _maxDerived = 34;

  /// Заголовок группы верхнего уровня: год в журнале/измерениях,
  /// категория в упражнениях/днях.
  final int year;

  /// Второй уровень: месяц в журнале/измерениях, название дня в днях.
  final int month;

  /// Третий уровень: день в журнале/измерениях.
  final int day;

  /// Заголовок листа дерева: упражнение в карточке, категория измерения,
  /// упражнение в справочнике или внутри дня.
  final int entryTitle;

  /// Строка данных листа: подходы/повторы/вес/цель/1ПМ/5ПМ/тоннаж,
  /// комментарий, статус, значение измерения, данные упражнения в дне.
  final int entryDetails;

  /// Размеры по умолчанию — ровно текущие размеры журнала
  /// (`workout_table`): 16 / 14 / 12 / 16 / 14.
  static const TreeFontSizes standard = TreeFontSizes(
    year: 16,
    month: 14,
    day: 12,
    entryTitle: 16,
    entryDetails: 14,
  );

  const TreeFontSizes({
    this.year = 16,
    this.month = 14,
    this.day = 12,
    this.entryTitle = 16,
    this.entryDetails = 14,
  });

  // Производные — единственная точка формул.
  /// Подпись дня «✅ Выполнено · Тоннаж: …»: `day − 1`.
  int get daySubtitle => _clampDerived(day - 1);

  /// Служебная подпись (категория в строке упражнения): `entryDetails − 2`.
  int get entryMeta => _clampDerived(entryDetails - 2);

  /// 🏆 рекорда в карточке: `entryDetails + 2`.
  int get entryEmphasis => _clampDerived(entryDetails + 2);

  /// Название упражнения внутри тренировочного дня: `entryTitle − 2`.
  int get trainingDayExerciseTitle => _clampDerived(entryTitle - 2);

  static int _clampDerived(int v) => v.clamp(_minDerived, _maxDerived);
  static int _clampUser(int v) => v.clamp(minSize, maxSize);

  TreeFontSizes copyWith({
    int? year,
    int? month,
    int? day,
    int? entryTitle,
    int? entryDetails,
  }) {
    return TreeFontSizes(
      year: year ?? this.year,
      month: month ?? this.month,
      day: day ?? this.day,
      entryTitle: entryTitle ?? this.entryTitle,
      entryDetails: entryDetails ?? this.entryDetails,
    );
  }

  Map<String, dynamic> toMap() => {
        'year': year,
        'month': month,
        'day': day,
        'entryTitle': entryTitle,
        'entryDetails': entryDetails,
      };

  /// Терпимое чтение: одно испорченное поле не должно стоить записи
  /// настроек целиком. Не-`Map` → [standard].
  factory TreeFontSizes.fromMap(Object? raw) {
    if (raw is! Map) return standard;
    return TreeFontSizes(
      year: _readSize(raw['year'], standard.year),
      month: _readSize(raw['month'], standard.month),
      day: _readSize(raw['day'], standard.day),
      entryTitle: _readSize(raw['entryTitle'], standard.entryTitle),
      entryDetails: _readSize(raw['entryDetails'], standard.entryDetails),
    );
  }

  /// `int` | конечный `double` с нулевой дробной частью | их строковое
  /// представление (`'20'`, `'20.0'`) → значение с клампом.
  ///
  /// Non-finite (`Infinity`, `NaN`, `1e999`) — **fallback, не исключение**:
  /// `toInt()` на non-finite бросает `UnsupportedError` и уронил бы всю
  /// запись `settings.json`.
  static int _readSize(Object? value, int fallback) {
    num? parsed;
    if (value is num) {
      parsed = value;
    } else if (value is String) {
      final trimmed = value.trim();
      parsed = int.tryParse(trimmed) ?? double.tryParse(trimmed);
    }
    if (parsed == null || !parsed.isFinite) return fallback;
    if (parsed is double && parsed.truncateToDouble() != parsed) return fallback;
    return parsed.toInt().clamp(minSize, maxSize);
  }

  /// Приводит все пользовательские значения к диапазону ползунков.
  TreeFontSizes normalized() => TreeFontSizes(
        year: _clampUser(year),
        month: _clampUser(month),
        day: _clampUser(day),
        entryTitle: _clampUser(entryTitle),
        entryDetails: _clampUser(entryDetails),
      );

  /// Равенство реализовано осознанно: значение попадает в
  /// `ThemeData.extensions` и создаётся из runtime-данных, поэтому без
  /// `==` каждый rebuild делал бы тему неравной и провоцировал лишний
  /// re-layout (см. `03-data-model.md § Неизменяемость и copyWith`).
  @override
  bool operator ==(Object other) =>
      other is TreeFontSizes &&
      other.year == year &&
      other.month == month &&
      other.day == day &&
      other.entryTitle == entryTitle &&
      other.entryDetails == entryDetails;

  @override
  int get hashCode => Object.hash(year, month, day, entryTitle, entryDetails);

  @override
  String toString() => 'TreeFontSizes(year: $year, month: $month, day: $day, '
      'entryTitle: $entryTitle, entryDetails: $entryDetails)';
}
