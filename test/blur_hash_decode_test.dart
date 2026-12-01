import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:flutter_test/flutter_test.dart';

const _digits =
    r'0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#$%*+,-.:;=?@[]^_{|}~';

const _hash4x3 = r'LEHLk~WB2yk8pyo0adR*.7kCMdnj';
const _hashLarge =
    r'rLLXc8J7.Ao~9FIAkXITR,_3=|soM_M{bca#kCRj.9adD%IUs,%gi^R*n%-;RjMxtRbwRPkXofkCR3bbnO%Mx]MxRjazWXO@jFtSRjjYbbR5ozs:';

void main() {
  setUp(BlurHash.clearCaches);

  group('decode', () {
    test('reads grid size and coefficient count', () {
      final data = BlurHash.decode(_hash4x3);
      expect(data.width, 4);
      expect(data.height, 3);
      expect(data.colors.length, 12);
      // (quantisedMaximumValue + 1) / 166 of the second character.
      expect(data.quantised, closeTo((decode83('E') + 1) / 166, 1e-12));
      expect(data.punch, 1.0);
      expect(data.opacity, 1.0);
      expect(data.mixed, isNull);
      expect(data.mixedT, isNull);
    });

    test('decodes a large grid', () {
      final data = BlurHash.decode(_hashLarge);
      expect(data.width, 9);
      expect(data.height, 6);
      expect(data.colors.length, 54);
    });

    test('returns the identical instance for repeated hashes', () {
      final first = BlurHash.decode(_hash4x3);
      expect(BlurHash.decode(_hash4x3), same(first));
    });

    test('caches separately per punch value', () {
      final plain = BlurHash.decode(_hash4x3);
      final punched = BlurHash.decode(_hash4x3, punch: 2.0);
      expect(identical(plain, punched), isFalse);
      expect(punched.punch, 2.0);
      // The DC term does not depend on punch, the AC terms do.
      expect(punched.colors.first, plain.colors.first);
      expect(punched.colors[1] == plain.colors[1], isFalse);
      expect(BlurHash.decode(_hash4x3, punch: 2.0), same(punched));
    });

    test('rejects invalid base83 characters', () {
      final bad = '!${_hash4x3.substring(1)}';
      expect(() => BlurHash.decode(bad), throwsArgumentError);
    });

    test('rejects hashes whose length does not match the size flag', () {
      expect(() => BlurHash.decode('LEHL'), throwsA(isA<Exception>()));
    });

    test('evicts the least recently used hash once the cache is full', () {
      final first = BlurHash.decode(_hash4x3);

      // 300 distinct but structurally valid hashes: only the last two
      // characters are changed, so the declared grid size stays 4x3.
      for (int i = 0; i < 300; i++) {
        final tail = _digits[i % _digits.length] +
            _digits[(i ~/ _digits.length) % _digits.length];
        final hash = _hash4x3.substring(0, _hash4x3.length - 2) + tail;
        BlurHash.decode(hash);
      }

      expect(BlurHash.decode(_hash4x3), isNot(same(first)));
    });
  });

  group('decode83', () {
    test('maps digits to their base83 values', () {
      expect(decode83('0'), 0);
      expect(decode83('A'), 10);
      expect(decode83('E'), 14);
      expect(decode83('~'), 82);
      expect(decode83(r'$%'), 63 * 83 + 64);
    });

    test('throws for characters outside the alphabet', () {
      expect(() => decode83('ab '), throwsArgumentError);
    });
  });
}
