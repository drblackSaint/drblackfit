/// Проверка 4-байтовой ZIP-сигнатуры.
///
/// `PK\x03\x04` — local file header (непустой ZIP);
/// `PK\x05\x06` — end of central directory (пустой ZIP, 22 байта);
/// `PK\x07\x08` — spanned archive marker.
///
/// Зачем 4 байта, а не 2:
///   `archive 4.x` на мусоре после `PK` не бросает исключение, а
///   возвращает пустой `Archive`. Без проверки 3-го и 4-го байта
///   распаковка «успешно» завершается, не тронув данные — это ломает
///   авто-откат и даёт ложный «Восстановлено».
///
/// Закрывает HIGH-SEVERITY: 2-байтовая магия в `_extractZipToDocs`.
bool hasValidZipSignature(List<int> bytes) {
  if (bytes.length < 4) return false;
  if (bytes[0] != 0x50 || bytes[1] != 0x4B) return false;
  final b2 = bytes[2];
  final b3 = bytes[3];
  return (b2 == 0x03 && b3 == 0x04) ||
         (b2 == 0x05 && b3 == 0x06) ||
         (b2 == 0x07 && b3 == 0x08);
}