import 'base_entry.dart';
import 'json_helpers.dart';

class MeasurementCategoryEntry extends BaseEntry {
  String name;
  double targetValue; // целевое значение в см

  MeasurementCategoryEntry({
    required super.id,
    required this.name,
    this.targetValue = 0.0,
  });

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'targetValue': targetValue,
      };

  factory MeasurementCategoryEntry.fromMap(Map<String, dynamic> map) {
    return MeasurementCategoryEntry(
      id: int.tryParse(map['id']?.toString() ?? '') ?? 0,
      name: asStringOr(map['name'], '', field: 'name'),
      targetValue: asDoubleOr(map['targetValue'], 0.0, field: 'targetValue'),
    );
  }
}

const List<String> defaultMeasurementCategoryNames = [
  'Предплечье (левое), объем',
  'Предплечье (правое), объем',
  'Бицепс (левый), объем',
  'Бицепс (правый), объем',
  'Квадрицепс, бедро (левый), объем',
  'Квадрицепс, бедро (правый), объем',
  'Голень (левая), объем',
  'Голень (правая), объем',
  'Грудь, объем',
  'Талия, объем',
  'Шея, объем',
  'Вес, общий',
  'Масса скелетной мускулатуры',
  'Жировая масса',
  '% содержание жира',
];