import 'profile_owned_entry.dart';
import 'json_helpers.dart';

/// Запись измерения (вес, обхват и т.п.).
///
/// Все данные-поля — `final`: изменение только через [copyWith].
/// Единственное исключение — `BaseEntry.id` (мутабелен для
/// `DataManager.insertAll`/restore).
class MeasurementEntry extends ProfileOwnedEntry {
  /// Sentinel для [copyWith]: отличает «аргумент не передан»
  /// от «передан `null`» (стереть комментарий).
  static const Object _unset = Object();

  final int categoryId;
  final double value;
  final String date;
  final String? comment;

  MeasurementEntry({
    required super.id,
    super.profileId = -1,
    required this.categoryId,
    required this.value,
    required this.date,
    this.comment,
  });

  /// Копия с изменёнными полями. Без аргументов — полная копия
  /// (включая `id` и `profileId`).
  ///
  /// **Внимание:** `comment` объявлен как `Object?` с sentinel'ом:
  /// `copyWith(comment: null)` — **стереть** комментарий,
  /// отсутствие аргумента — сохранить текущий.
  /// Не заменяйте его на `String? comment = _unset`-подобный
  /// «обычный» nullable-параметр: тогда стереть комментарий будет
  /// невозможно.
  MeasurementEntry copyWith({
    int? id,
    int? profileId,
    int? categoryId,
    double? value,
    String? date,
    Object? comment = _unset,
  }) =>
      MeasurementEntry(
        id: id ?? this.id,
        profileId: profileId ?? this.profileId,
        categoryId: categoryId ?? this.categoryId,
        value: value ?? this.value,
        date: date ?? this.date,
        comment: identical(comment, _unset) ? this.comment : comment as String?,
      );

  @override
  Map<String, dynamic> toMap() => {
        ...super.toMap(), // id + profileId
        'categoryId': categoryId,
        'value': value,
        'date': date,
        'comment': comment,
      };

  factory MeasurementEntry.fromMap(Map<String, dynamic> map) {
    return MeasurementEntry(
      id: int.tryParse(map['id']?.toString() ?? '') ?? 0,
      profileId: asIntOr(map['profileId'], -1, field: 'profileId'),
      categoryId: requireInt(map['categoryId'], field: 'categoryId'),
      value: asDoubleOr(map['value'], 0.0, field: 'value'),
      date: requireDateString(map['date'], field: 'date'),
      comment: asStringOrNull(map['comment'], field: 'comment'),
    );
  }
}
