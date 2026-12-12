import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';

import 'csv_helpers.dart';
import 'payload_reader.dart';
import 'sheet_entity.dart';
import 'sheet_payload.dart';
import '../zip_guard.dart';
import '../zip_signature.dart';

/// Читает [SheetPayload] из ZIP-архива, по одному CSV-файлу на секцию.
///
/// Контракт файла — зеркален [ZipCsvWriter] (PR1):
///  * файлы в корне архива с расширением `.csv`, имя = `<sectionName>.csv`;
///  * разделитель `;`, конец строки `\r\n`;
///  * UTF-8 с BOM или без BOM в начале каждого файла;
///  * первая строка — заголовки.
///
/// Терпимость:
///  * BOM снимается, если присутствует;
///  * полностью пустые строки игнорируются (типичный артефакт Excel —
///    trailing `\r\n`);
///  * файл, состоящий только из пустых полей / BOM — валидная пустая секция.
///
/// Строгость:
///  * не-ZIP / битый ZIP → [SheetParseException];
///  * не-UTF-8 (например, CP1251) → [SheetParseException] с понятной
///    инструкцией «Сохранить как CSV UTF-8»;
///  * не-CSV файлы и файлы во вложенных папках игнорируются
///    (пишутся только top-level `.csv`);
///  * расхождение числа колонок в строке с заголовком →
///    [SheetParseException] с `rowNumber`;
///  * дубликат или пустое имя колонки в заголовке →
///    [SheetParseException].
///
/// Reader **не** валидирует бизнес-правила (типы, FK, order) — это
/// `SheetEntity.validateRow` (PR4). Он гарантирует только
/// структурную целостность: секция → строки → колонки (все строки
/// имеют одинаковый набор ключей = набору заголовков).
class ZipCsvReader implements PayloadReader {
  @override
  Future<SheetPayload> read(List<int> bytes) async {
    // Magic-byte валидация ZIP-сигнатуры — по образцу
    // `BackupManager._extractZipToDocs` (см. fix 2026-10-21).
    // `archive 4.x` на мусорных байтах не бросает, а возвращает
    // пустой Archive — без явной проверки «успех» будет ложным.
    //
    // PK\x03\x04 — local file header (непустой ZIP);
    // PK\x05\x06 — end of central directory (пустой ZIP, 22 байта);
    // PK\x07\x08 — spanned archive marker.
    if (!hasValidZipSignature(bytes)) {
      throw SheetParseException(
        'Не удалось открыть ZIP-архив: файл повреждён или имеет '
        'неподдерживаемый формат.',
      );
    }

    final Archive archive;
    try {
      archive = ZipGuard.decode(bytes, limits: ArchiveLimits.exchange);
    } catch (e, st) {
      debugPrint('ZipCsvReader: decodeBytes failed: $e\n$st');
      throw SheetParseException('Не удалось открыть ZIP-архив: $e');
    }

    final sections = <String, List<Map<String, String>>>{};

    try {
      for (final archiveFile in archive) {
        if (!archiveFile.isFile) continue;
        final name = archiveFile.name;
        if (name.contains('/')) continue; // только top-level файлы
        if (!name.endsWith('.csv')) continue; // не-CSV игнорируем
        final sectionName = name.substring(0, name.length - 4);
        if (sectionName.isEmpty) continue;

        final content = archiveFile.content as List<int>;
        sections[sectionName] = _decodeCsv(sectionName, content);
      }
    } on SheetParseException {
      rethrow;
    } catch (e, st) {
      debugPrint('ZipCsvReader: content failed: $e\n$st');
      throw SheetParseException('Не удалось прочитать ZIP-архив: $e');
    }

    return SheetPayload(sections: sections);
  }

  List<Map<String, String>> _decodeCsv(String sectionName, List<int> rawBytes) {
    final bytes = _stripBom(rawBytes);
    final String content;
    try {
      content = utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      throw SheetParseException(
        'Файл "$sectionName.csv" не в кодировке UTF-8. '
        'Пересохраните его в Excel: '
        '«Файл → Сохранить как → CSV UTF-8 '
        '(разделитель — точка с запятой)».',
      );
    }

    final rows = csvParseContent(content);
    if (rows.isEmpty) return const [];

    final headers = rows.first;

    // Файл содержит только пустые поля (или один `\r\n`) —
    // валидная пустая секция. Не ошибка: writer пишет BOM-only
    // для пустой секции, а сторонние инструменты могут писать `\r\n`.
    if (headers.every((h) => h.isEmpty)) return const [];

    // Проверка заголовков: пустые имена и дубликаты.
    final seenHeaders = <String>{};
    for (final header in headers) {
      if (header.isEmpty) {
        throw SheetParseException(
          'Секция "$sectionName": пустое имя колонки в заголовке.',
        );
      }
      if (!seenHeaders.add(header)) {
        throw SheetParseException(
          'Секция "$sectionName": дубликат колонки "$header" в заголовке.',
        );
      }
    }

    final dataRows = <Map<String, String>>[];
    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];

      // Полностью пустая строка (все поля пусты) — пропускаем до
      // проверки длины, чтобы не спотыкаться о trailing `\r\n` от
      // Excel. Реальные данные с «всеми пустыми полями» валидация
      // отбросит на уровне `validateRow` (PR4) как невалидную запись.
      if (row.every((v) => v.isEmpty)) continue;

      if (row.length != headers.length) {
        throw SheetParseException(
          'Секция "$sectionName": строка ${i + 1} содержит '
          '${row.length} колонок, ожидалось ${headers.length}.',
          rowNumber: i + 1,
        );
      }

      final map = <String, String>{};
      for (var j = 0; j < headers.length; j++) {
        map[headers[j]] = row[j];
      }
      dataRows.add(map);
    }

    return dataRows;
  }

  List<int> _stripBom(List<int> bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return bytes.sublist(3);
    }
    return bytes;
  }
}
