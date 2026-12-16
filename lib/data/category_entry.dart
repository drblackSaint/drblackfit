import 'base_entry.dart';
import 'json_helpers.dart';

class CategoryEntry extends BaseEntry {
  String name;
  int cardio;

  CategoryEntry({
    required super.id,
    required this.name,
    this.cardio = 0,
  });

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'cardio': cardio,
      };

  factory CategoryEntry.fromMap(Map<String, dynamic> map) {
    return CategoryEntry(
      id: int.tryParse(map['id']?.toString() ?? '') ?? 0,
      name: requireString(map['name'], field: 'name'),
      cardio: asIntOr(map['cardio'], 0, field: 'cardio'),
    );
  }
}

const List<String> defaultCategoryNames = [
  'Спина',
  'Грудь',
  'Ноги',
  'Руки',
  'Плечи',
  'Торс',
  'Все тело',
];

/// Дефолтные категории с `cardio = 1`; остальные создаются с `cardio = 0`.
const Set<String> defaultCardioCategoryNames = {'Все тело'};