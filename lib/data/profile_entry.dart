import 'base_entry.dart';
import 'json_helpers.dart';

class ProfileEntry extends BaseEntry {
  final String name;
  final String? iconPath;

  ProfileEntry({required super.id, required this.name, this.iconPath});

  /// Sentinel для [copyWith]: отличает «аргумент не передан» от
  /// «передан `null`» (стереть иконку).
  static const Object _unset = Object();

  static String? _normalizeIconPath(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    // Извлекаем последний сегмент пути. Обрабатываем и /, и \ (Windows).
    final name = raw.split(RegExp(r'[/\\]')).last;
    return name.isEmpty ? null : name;
  }

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'iconPath': iconPath,
      };

  factory ProfileEntry.fromMap(Map<String, dynamic> map) => ProfileEntry(
        id: int.tryParse(map['id']?.toString() ?? '') ?? 0,
        name: requireString(map['name'], field: 'name'),
        iconPath: _normalizeIconPath(asStringOrNull(map['iconPath'])),
      );

  /// Копия с изменёнными полями.
  ///
  /// `iconPath: null` **стирает** иконку (sentinel, как
  /// `MeasurementEntry.comment`); отсутствие аргумента — сохраняет
  /// текущую. `copyWith()` без аргументов эквивалентен исходному
  /// (`toMap` совпадает).
  ProfileEntry copyWith({
    int? id,
    String? name,
    Object? iconPath = _unset,
  }) =>
      ProfileEntry(
        id: id ?? this.id,
        name: name ?? this.name,
        iconPath: identical(iconPath, _unset)
            ? this.iconPath
            : iconPath as String?,
      );
}