import 'package:excel_plus/excel_plus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/exchange/detect_format.dart';
import 'package:drblackfit/utils/exchange/export_format.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/xlsx_writer.dart';
import 'package:drblackfit/utils/exchange/zip_csv_writer.dart';

void main() {
  /// Готовит валидные XLSX-байты через `Excel.createExcel()`.
  /// Использую не `XlsxWriter`, чтобы не зависеть от его поведения
  /// (нам нужен именно «сырой» XLSX с `[Content_Types].xml`).
  List<int> buildXlsxBytes() {
    final excel = Excel.createExcel();
    final sheet = excel['Sheet1'];
    sheet.appendRow([TextCellValue('id'), TextCellValue('name')]);
    sheet.appendRow([IntCellValue(1), TextCellValue('A')]);
    return excel.save()!;
  }

  /// Готовит валидные ZIP-CSV байты через `ZipCsvWriter`.
  Future<List<int>> buildZipCsvBytes() async {
    return ZipCsvWriter().write(SheetPayload(sections: {
      'categories': [
        {'id': '1', 'name': 'A'},
      ],
    }));
  }

  group('расширение имеет приоритет', () {
    test('.xlsx → xlsx (даже если байты — мусор)', () {
      expect(
        detectFormat('backup.xlsx', [1, 2, 3, 4]),
        ExportFormat.xlsx,
      );
    });

    test('.zip → zipCsv (даже если байты — мусор)', () {
      expect(
        detectFormat('backup.zip', [1, 2, 3, 4]),
        ExportFormat.zipCsv,
      );
    });

    test('.XLSX (uppercase) → xlsx', () {
      expect(
        detectFormat('BACKUP.XLSX', [1, 2, 3, 4]),
        ExportFormat.xlsx,
      );
    });

    test('.ZIP (uppercase) → zipCsv', () {
      expect(
        detectFormat('BACKUP.ZIP', [1, 2, 3, 4]),
        ExportFormat.zipCsv,
      );
    });

    test('.xlsx + ZIP-CSV байты → xlsx (расширение приоритетнее)', () async {
      final zipCsvBytes = await buildZipCsvBytes();
      expect(
        detectFormat('data.xlsx', zipCsvBytes),
        ExportFormat.xlsx,
      );
    });

    test('.zip + XLSX байты → zipCsv (расширение приоритетнее)', () {
      final xlsxBytes = buildXlsxBytes();
      expect(
        detectFormat('data.zip', xlsxBytes),
        ExportFormat.zipCsv,
      );
    });

    test('путь с папками: .xlsx в имени', () {
      expect(
        detectFormat('/home/user/backup.xlsx', [1, 2, 3, 4]),
        ExportFormat.xlsx,
      );
    });
  });

  group('magic bytes (нет известного расширения)', () {
    test('XLSX без расширения → xlsx', () {
      final xlsxBytes = buildXlsxBytes();
      expect(
        detectFormat('download', xlsxBytes),
        ExportFormat.xlsx,
      );
    });

    test('ZIP-CSV без расширения → zipCsv', () async {
      final zipCsvBytes = await buildZipCsvBytes();
      expect(
        detectFormat('download', zipCsvBytes),
        ExportFormat.zipCsv,
      );
    });

    test('.txt + XLSX байты → xlsx (по magic bytes)', () {
      final xlsxBytes = buildXlsxBytes();
      expect(
        detectFormat('download.txt', xlsxBytes),
        ExportFormat.xlsx,
      );
    });

    test('.txt + ZIP-CSV байты → zipCsv (по magic bytes)', () async {
      final zipCsvBytes = await buildZipCsvBytes();
      expect(
        detectFormat('download.txt', zipCsvBytes),
        ExportFormat.zipCsv,
      );
    });

    test('пустой путь + XLSX байты → xlsx', () {
      final xlsxBytes = buildXlsxBytes();
      expect(
        detectFormat('', xlsxBytes),
        ExportFormat.xlsx,
      );
    });
  });

  group('неизвестный формат → SheetParseException', () {
    test('пустой список байтов, нет расширения', () {
      expect(
        () => detectFormat('download', []),
        throwsA(isA<SheetParseException>()),
      );
    });

    test('мусор без расширения', () {
      expect(
        () => detectFormat('download', [1, 2, 3, 4]),
        throwsA(isA<SheetParseException>()),
      );
    });

    test('PK-сигнатура, но дальше мусор', () {
      expect(
        () => detectFormat('download', [0x50, 0x4B, 0xFF, 0xFF]),
        throwsA(isA<SheetParseException>()),
      );
    });

    test('реальный CSV (не ZIP) без расширения', () {
      final csvBytes = 'id;name\r\n1;A\r\n'.codeUnits;
      expect(
        () => detectFormat('data', csvBytes),
        throwsA(isA<SheetParseException>()),
      );
    });

    test('.csv с реальным CSV-содержимым → SheetParseException', () {
      final csvBytes = 'id;name\r\n1;A\r\n'.codeUnits;
      expect(
        () => detectFormat('data.csv', csvBytes),
        throwsA(isA<SheetParseException>()),
      );
    });

    test('2 байта PK без продолжения → SheetParseException', () {
      expect(
        () => detectFormat('download', [0x50, 0x4B]),
        throwsA(isA<SheetParseException>()),
      );
    });
  });

  group('XlsxWriter / ZipCsvWriter → detectFormat (интеграция)', () {
    test('XlsxWriter output распознаётся как xlsx', () async {
      final bytes = await XlsxWriter().write(SheetPayload(sections: {
        'categories': [
          {'id': '1', 'name': 'A'},
        ],
      }));
      expect(detectFormat('exchange.xlsx', bytes), ExportFormat.xlsx);
      expect(detectFormat('exchange', bytes), ExportFormat.xlsx);
    });

    test('ZipCsvWriter output распознаётся как zipCsv', () async {
      final bytes = await buildZipCsvBytes();
      expect(detectFormat('exchange.zip', bytes), ExportFormat.zipCsv);
      expect(detectFormat('exchange', bytes), ExportFormat.zipCsv);
    });
  });
}