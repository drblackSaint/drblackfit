import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Лимиты ZIP: проверяются до распаковки содержимого.
class ArchiveLimits {
  final int maxEntries;
  final int maxEntryBytes;
  final int maxTotalBytes;
  final int maxRatio;

  const ArchiveLimits({
    this.maxEntries = 512,
    this.maxEntryBytes = 64 * 1024 * 1024,
    this.maxTotalBytes = 256 * 1024 * 1024,
    this.maxRatio = 100,
  });

  static const restore = ArchiveLimits();
  static const exchange = ArchiveLimits(
    maxEntries: 512,
    maxEntryBytes: 16 * 1024 * 1024,
    maxTotalBytes: 64 * 1024 * 1024,
    maxRatio: 100,
  );
}

class ZipGuardException implements Exception {
  final String message;
  const ZipGuardException(this.message);

  @override
  String toString() => message;
}

/// Защита от ZIP-бомб: сначала по central directory (до [ZipDecoder]),
/// затем по заявленным размерам (до `ArchiveFile.content`).
class ZipGuard {
  static Archive decode(
    List<int> bytes, {
    ArchiveLimits limits = ArchiveLimits.restore,
  }) {
    precheck(bytes, limits: limits);
    final archive = ZipDecoder().decodeBytes(bytes);
    validate(archive, compressedBytes: bytes.length, limits: limits);
    return archive;
  }

  /// Проверяет EOCD/ZIP64 и количество central headers до decode.
  static void precheck(
    List<int> bytes, {
    ArchiveLimits limits = ArchiveLimits.restore,
  }) {
    final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final eocd = _findEocd(data);
    if (eocd == null) {
      throw const ZipGuardException('Повреждённый ZIP: не найден EOCD.');
    }

    var total = _u16(data, eocd + 10);
    var cdSize = _u32(data, eocd + 12);
    var cdOffset = _u32(data, eocd + 16);

    if (total == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF) {
      final z = _zip64(data, eocd);
      if (z != null) {
        total = z.total;
        cdSize = z.size;
        cdOffset = z.offset;
      }
    }

    if (cdSize > limits.maxEntries * 1024) {
      throw ZipGuardException(
        'Слишком большой central directory: $cdSize байт.',
      );
    }
    if (cdOffset + cdSize > data.length) {
      throw const ZipGuardException('Повреждённый ZIP: CD выходит за файл.');
    }
    if (total > limits.maxEntries) {
      throw ZipGuardException(
        'Слишком много файлов в архиве: $total, лимит ${limits.maxEntries}.',
      );
    }

    // Decoder итерирует central directory по cdSize, а не по total.
    var headers = 0;
    var i = cdOffset;
    final end = cdOffset + cdSize;
    while (i + 4 <= end) {
      if (_u32(data, i) == 0x02014b50) {
        headers++;
        if (headers > limits.maxEntries) {
          throw ZipGuardException(
            'Слишком много файлов в архиве (central directory), '
            'лимит ${limits.maxEntries}.',
          );
        }
      }
      i++;
    }
  }

  /// Проверяет заявленные размеры и ratio после decode, до content.
  static void validate(
    Archive archive, {
    required int compressedBytes,
    ArchiveLimits limits = ArchiveLimits.restore,
  }) {
    if (archive.files.length > limits.maxEntries) {
      throw ZipGuardException(
        'Слишком много файлов в архиве: ${archive.files.length}, '
        'лимит ${limits.maxEntries}.',
      );
    }

    var total = 0;
    for (final f in archive.files) {
      if (!f.isFile) continue;
      final size = f.size;
      if (size < 0) {
        throw ZipGuardException('Некорректный размер записи «${f.name}».');
      }
      if (size > limits.maxEntryBytes) {
        throw ZipGuardException(
          'Файл «${f.name}» слишком большой после распаковки: '
          '$size байт, лимит ${limits.maxEntryBytes}.',
        );
      }
      total += size;
      if (total > limits.maxTotalBytes) {
        throw ZipGuardException(
          'Архив слишком большой после распаковки: '
          '$total байт, лимит ${limits.maxTotalBytes}.',
        );
      }
    }

    if (compressedBytes > 0 && total > compressedBytes * limits.maxRatio) {
      throw const ZipGuardException(
        'Подозрительная степень сжатия архива — импорт отменён.',
      );
    }
  }

  static int? _findEocd(Uint8List data) {
    if (data.length < 22) return null;
    final min = data.length - 65557 < 0 ? 0 : data.length - 65557;
    for (var i = data.length - 22; i >= min; i--) {
      if (_u32(data, i) != 0x06054b50) continue;
      final comment = _u16(data, i + 20);
      if (i + 22 + comment > data.length) continue;
      return i;
    }
    return null;
  }

  static ({int total, int size, int offset})? _zip64(Uint8List data, int eocd) {
    final min = eocd - 20 < 0 ? 0 : eocd - 20;
    for (var i = eocd - 4; i >= min; i--) {
      if (_u32(data, i) != 0x07064b50) continue;
      final off = _u64(data, i + 8);
      if (off + 56 > data.length) return null;
      if (_u32(data, off) != 0x06064b50) return null;
      return (
        total: _u64(data, off + 32),
        size: _u64(data, off + 40),
        offset: _u64(data, off + 48),
      );
    }
    return null;
  }

  static int _u16(Uint8List d, int o) => d[o] | (d[o + 1] << 8);

  static int _u32(Uint8List d, int o) =>
      d[o] | (d[o + 1] << 8) | (d[o + 2] << 16) | (d[o + 3] << 24);

  static int _u64(Uint8List d, int o) {
    final lo = _u32(d, o);
    final hi = _u32(d, o + 4);
    return (hi << 32) | lo;
  }
}
