import 'base_entry.dart';
import 'json_helpers.dart';

class DayCategoryEntry extends BaseEntry {
  String name;

  DayCategoryEntry({
    required super.id,
    required this.name,
  });

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
      };

  factory DayCategoryEntry.fromMap(Map<String, dynamic> map) {
    return DayCategoryEntry(
      id: int.tryParse(map['id']?.toString() ?? '') ?? 0,
      name: asStringOr(map['name'], '', field: 'name'),
    );
  }
}