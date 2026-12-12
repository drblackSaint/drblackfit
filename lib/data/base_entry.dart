abstract class BaseEntry {
  /// Мутабелен **только** для `DataManager.insertAll`/restore (контракт
  /// A–E §5.3: записи с `id == 0` получают новый id на месте).
  /// Остальные поля сущностей — `final`.
  int id;

  BaseEntry({required this.id});

  Map<String, dynamic> toMap();
}