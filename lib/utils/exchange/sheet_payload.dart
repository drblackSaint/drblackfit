/// Нормализованное представление содержимого файла обмена:
/// секция → список строк → колонка → значение (всё строками).
///
/// «Секция» соответствует логической сущности (`workouts`,
/// `exercises`, …) и, для ZIP-CSV, — одному CSV-файлу внутри архива;
/// для XLSX — одному листу.
///
/// Типы приводятся к `String` на уровне [PayloadReader] / [PayloadWriter],
/// а к доменным типам — на уровне `SheetEntity<T>` (PR3/PR4).
/// Это разделение позволяет тестировать оба слоя независимо.
class SheetPayload {
  /// `sectionName → строки`. Каждая строка — `columnName → значение`.
  /// Порядок колонок в мапе не гарантируется; при записи в CSV порядок
  /// задаёт `SheetEntity<T>.headers`, а не сам payload.
  final Map<String, List<Map<String, String>>> sections;

  SheetPayload({Map<String, List<Map<String, String>>>? sections})
      : sections = sections ?? <String, List<Map<String, String>>>{};

  /// Имена секций в порядке добавления (не отсортированы).
  List<String> get sectionNames => sections.keys.toList(growable: false);

  bool hasSection(String name) => sections.containsKey(name);

  List<Map<String, String>>? operator [](String sectionName) =>
      sections[sectionName];

  void putSection(String sectionName, List<Map<String, String>> rows) {
    sections[sectionName] = rows;
  }

  int get totalRowCount =>
      sections.values.fold(0, (sum, rows) => sum + rows.length);

  @override
  String toString() => 'SheetPayload(sections: ${sections.keys.toList()}, '
      'rows: $totalRowCount)';
}