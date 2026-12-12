import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/utils/zip_guard.dart';

void main() {
  group('ZipGuard.validate', () {
    test('valid archive passes', () {
      final archive = Archive()
        ..addFile(ArchiveFile('a.json', 5, [1, 2, 3, 4, 5]))
        ..addFile(ArchiveFile('b.json', 3, [1, 2, 3]));

      expect(
        () => ZipGuard.validate(
          archive,
          compressedBytes: 100,
          limits: const ArchiveLimits(maxEntries: 10),
        ),
        returnsNormally,
      );
    });

    test('too many entries', () {
      final archive = Archive();
      for (var i = 0; i < 3; i++) {
        archive.addFile(ArchiveFile('$i.json', 1, [1]));
      }

      expect(
        () => ZipGuard.validate(
          archive,
          compressedBytes: 100,
          limits: const ArchiveLimits(maxEntries: 2),
        ),
        throwsA(isA<ZipGuardException>()),
      );
    });

    test('entry too large', () {
      final archive = Archive()
        ..addFile(ArchiveFile('big.json', 65 * 1024 * 1024, const []));

      expect(
        () => ZipGuard.validate(
          archive,
          compressedBytes: 100,
          limits: const ArchiveLimits(maxEntryBytes: 64 * 1024 * 1024),
        ),
        throwsA(isA<ZipGuardException>()),
      );
    });

    test('total too large', () {
      final archive = Archive()
        ..addFile(ArchiveFile('a', 6, const []))
        ..addFile(ArchiveFile('b', 6, const []));

      expect(
        () => ZipGuard.validate(
          archive,
          compressedBytes: 100,
          limits: const ArchiveLimits(maxTotalBytes: 10),
        ),
        throwsA(isA<ZipGuardException>()),
      );
    });

    test('ratio too high', () {
      final archive = Archive()..addFile(ArchiveFile('a', 1000, const []));

      expect(
        () => ZipGuard.validate(
          archive,
          compressedBytes: 10,
          limits: const ArchiveLimits(maxRatio: 50),
        ),
        throwsA(isA<ZipGuardException>()),
      );
    });

    test('negative size', () {
      final archive = Archive()..addFile(ArchiveFile('a', -1, const []));

      expect(
        () => ZipGuard.validate(archive, compressedBytes: 100),
        throwsA(isA<ZipGuardException>()),
      );
    });
  });

  group('ZipGuard.precheck', () {
    /// Минимальный ZIP-хвост: EOCD + N central headers.
    Uint8List fakeZip({required int entries, required int cdSize}) {
      const cdOffset = 0;
      final length = 22 + cdSize;
      final data = Uint8List(length);
      // Central headers (ровно entries штук) в начале.
      for (var i = 0; i < entries; i++) {
        final o = cdOffset + i * 4;
        data[o] = 0x50;
        data[o + 1] = 0x4b;
        data[o + 2] = 0x01;
        data[o + 3] = 0x02;
      }
      // EOCD после central directory.
      final e = cdSize;
      data[e] = 0x50;
      data[e + 1] = 0x4b;
      data[e + 2] = 0x05;
      data[e + 3] = 0x06;
      data[e + 10] = entries & 0xff;
      data[e + 11] = (entries >> 8) & 0xff;
      data[e + 12] = cdSize & 0xff;
      data[e + 13] = (cdSize >> 8) & 0xff;
      data[e + 14] = (cdSize >> 16) & 0xff;
      data[e + 15] = (cdSize >> 24) & 0xff;
      data[e + 16] = cdOffset & 0xff;
      data[e + 17] = (cdOffset >> 8) & 0xff;
      data[e + 18] = (cdOffset >> 16) & 0xff;
      data[e + 19] = (cdOffset >> 24) & 0xff;
      return data;
    }

    test('rejects entry count above limit before decode', () {
      expect(
        () => ZipGuard.precheck(
          fakeZip(entries: 2, cdSize: 8),
          limits: const ArchiveLimits(maxEntries: 1),
        ),
        throwsA(isA<ZipGuardException>()),
      );
    });

    test('rejects huge central directory', () {
      expect(
        () => ZipGuard.precheck(
          fakeZip(entries: 1, cdSize: 600 * 1024),
          limits: const ArchiveLimits(maxEntries: 512),
        ),
        throwsA(isA<ZipGuardException>()),
      );
    });

    test('accepts small archive', () {
      expect(
        () => ZipGuard.precheck(fakeZip(entries: 1, cdSize: 4)),
        returnsNormally,
      );
    });
  });

  test('decode round-trip with real ZIP', () {
    final archive = Archive()..addFile(ArchiveFile('a.json', 2, [1, 2]));
    final bytes = ZipEncoder().encode(archive);

    final decoded = ZipGuard.decode(bytes);
    expect(decoded.files, hasLength(1));
    expect(decoded.files.single.name, 'a.json');
  });
}
