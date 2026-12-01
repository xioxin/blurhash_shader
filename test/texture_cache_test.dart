import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:blurhash_shader/src/blur_hash_texture_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    BlurHash.clearCaches();
    BlurHash.texelsPerCell = 16;
    BlurHash.textureCacheCapacity = 64;
    BlurHashTextureCache.enabled = true;
  });

  tearDown(() {
    BlurHash.texelsPerCell = 16;
    BlurHash.textureCacheCapacity = 64;
    BlurHashTextureCache.enabled = true;
  });

  group('texture sizing', () {
    test('uses texelsPerCell texels per grid cell', () {
      expect(BlurHash.texelsPerCell, 16);
      expect(BlurHashTextureCache.textureSizeFor(4), 64);
      expect(BlurHashTextureCache.textureSizeFor(9), 144);
    });

    test('clamps the texture resolution', () {
      expect(BlurHashTextureCache.textureSizeFor(0), 8);
      expect(BlurHashTextureCache.textureSizeFor(1000), 256);
    });

    test('changing texelsPerCell is clamped and resets the cache', () {
      BlurHash.texelsPerCell = 8;
      expect(BlurHash.texelsPerCell, 8);
      expect(BlurHashTextureCache.textureSizeFor(4), 32);

      BlurHash.texelsPerCell = 1;
      expect(BlurHash.texelsPerCell, 2);

      BlurHash.texelsPerCell = 1000;
      expect(BlurHash.texelsPerCell, 64);
    });
  });

  group('cache bookkeeping', () {
    test('starts empty and available', () {
      expect(BlurHashTextureCache.debugTextureCount, 0);
      expect(BlurHashTextureCache.debugRasterCount, 0);
      expect(BlurHashTextureCache.available, isTrue);
    });

    test('capacity is clamped to at least one entry', () {
      BlurHash.textureCacheCapacity = -1;
      expect(BlurHash.textureCacheCapacity, 1);
      BlurHash.textureCacheCapacity = 32;
      expect(BlurHash.textureCacheCapacity, 32);
    });

    test('a reported failure disables the texture path until cleared', () {
      BlurHashTextureCache.reportFailure('simulated failure');
      expect(BlurHashTextureCache.available, isFalse);
      BlurHashTextureCache.clear();
      expect(BlurHashTextureCache.available, isTrue);
    });

    test('clearCaches keeps the cached data cache usable', () {
      final data = BlurHash.decode(r'LEHLk~WB2yk8pyo0adR*.7kCMdnj');
      expect(data.colors.length, 12);
      BlurHash.clearCaches();
      expect(BlurHashTextureCache.debugTextureCount, 0);
      expect(
          BlurHash.decode(r'LEHLk~WB2yk8pyo0adR*.7kCMdnj').colors.length, 12);
    });
  });
}
