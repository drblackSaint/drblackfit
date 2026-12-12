import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/zip_signature.dart';

void main() {
  group('hasValidZipSignature', () {
    test('пустой список → false', () {
      expect(hasValidZipSignature([]), isFalse);
    });

    test('1 байт → false', () {
      expect(hasValidZipSignature([0x50]), isFalse);
    });

    test('2 байта PK → false', () {
      expect(hasValidZipSignature([0x50, 0x4B]), isFalse);
    });

    test('3 байта PK\\x03 → false', () {
      expect(hasValidZipSignature([0x50, 0x4B, 0x03]), isFalse);
    });

    test('PK\\x03\\x04 → true', () {
      expect(hasValidZipSignature([0x50, 0x4B, 0x03, 0x04]), isTrue);
    });

    test('PK\\x05\\x06 → true', () {
      expect(hasValidZipSignature([0x50, 0x4B, 0x05, 0x06]), isTrue);
    });

    test('PK\\x07\\x08 → true', () {
      expect(hasValidZipSignature([0x50, 0x4B, 0x07, 0x08]), isTrue);
    });

    test('PK\\xFF\\xFF → false (регресс на 2-байтовую магию)',
        () {
      expect(hasValidZipSignature([0x50, 0x4B, 0xFF, 0xFF]), isFalse);
    });

    test('PK\\x03\\x04 с хвостом → true', () {
      expect(
        hasValidZipSignature([0x50, 0x4B, 0x03, 0x04, 0xDE, 0xAD]),
        isTrue,
      );
    });

    test('PK\\x05\\x06 с хвостом → true', () {
      expect(
        hasValidZipSignature([0x50, 0x4B, 0x05, 0x06, 0x00, 0x00]),
        isTrue,
      );
    });

    test('не PK в начале → false', () {
      expect(hasValidZipSignature([0x00, 0x4B, 0x03, 0x04]), isFalse);
    });

    test('второй байт не K → false', () {
      expect(hasValidZipSignature([0x50, 0x00, 0x03, 0x04]), isFalse);
    });
  });
}