import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'blur_data.dart';

/// Low resolution texture cache used by [BlurHashRenderMode.texture].
///
/// A BlurHash is a band limited signal: the whole pattern is described by at
/// most 64 cosine terms, so rendering it at `texelsPerCell` pixels per grid cell
/// and letting the GPU bilinearly upscale the result is visually identical to
/// running the fragment shader at device resolution, while costing a single
/// textured quad per frame instead of one shader invocation per pixel.
///
/// The texture is rendered once per (decoded data, shader) pair and reused by
/// every widget showing the same hash.
class BlurHashTextureCache {
  BlurHashTextureCache._();

  /// Whether the texture fast path is used at all.
  static bool enabled = true;

  /// Texture resolution per BlurHash grid cell.
  ///
  /// 16 texels per cell means roughly 32 samples per cosine period, which keeps
  /// the bilinear interpolation error far below one 8-bit step.
  static int texelsPerCell = 16;

  /// Maximum number of cached textures. Each texture is at most 256x256.
  static int capacity = 64;

  static const int _minTextureSize = 8;
  static const int _maxTextureSize = 256;

  static final LinkedHashMap<BlurData, ui.Image> _cache =
      LinkedHashMap<BlurData, ui.Image>();

  /// Set after the first failure of [ui.Picture.toImageSync] (or of drawing the
  /// resulting image). Once set, every painter falls back to the full
  /// resolution shader path.
  static bool _failed = false;

  /// Whether allocating new textures is currently considered safe.
  static bool get available => enabled && !_failed;

  /// Number of textures currently held by the cache. Exposed for tests.
  @visibleForTesting
  static int get debugTextureCount => _cache.length;

  /// Number of textures rasterized so far. Exposed for tests.
  @visibleForTesting
  static int debugRasterCount = 0;

  /// Marks the raster cache as unusable. Called by painters when the engine
  /// reports a [ui.PictureRasterizationException] for one of our textures.
  static void reportFailure(Object error) {
    if (_failed) return;
    _failed = true;
    _cache.clear();
    debugPrint(
      'blurhash_shader: offscreen texture rendering is not available '
      '($error). Falling back to the full resolution fragment shader.',
    );
  }

  /// Returns a cached texture for [data], rasterizing it on first use.
  ///
  /// Returns `null` when the texture path is unavailable, in which case the
  /// caller should draw [data] with the fragment shader directly.
  static ui.Image? acquire(BlurData data, ui.FragmentShader shader) {
    if (!available) return null;
    final cached = _cache.remove(data);
    if (cached != null) {
      // Re-insert to mark it as most recently used.
      _cache[data] = cached;
      return cached;
    }
    final image = rasterize(data, shader);
    if (image == null) return null;
    _cache[data] = image;
    trim();
    return image;
  }

  /// Evicts the least recently used textures until the cache fits [capacity].
  static void trim() {
    // Never evict the entry that was just inserted, even when the cache is
    // configured with a zero capacity.
    final int limit = capacity < 1 ? 1 : capacity;
    while (_cache.length > limit) {
      final oldestKey = _cache.keys.first;
      _cache.remove(oldestKey)!.dispose();
    }
  }

  /// Rasterizes [data] into a new image without caching it.
  ///
  /// The caller owns the returned image and must eventually dispose it.
  static ui.Image? rasterize(
    BlurData data,
    ui.FragmentShader shader, {
    int? width,
    int? height,
  }) {
    if (_failed) return null;
    final int textureWidth;
    final int textureHeight;
    if (width != null && height != null && width > 0 && height > 0) {
      textureWidth = width;
      textureHeight = height;
    } else {
      final extent = data.gridExtent;
      textureWidth = _clampTextureSize(extent.x * texelsPerCell);
      textureHeight = _clampTextureSize(extent.y * texelsPerCell);
    }

    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(recorder);
    data.paint(
      canvas,
      ui.Rect.fromLTWH(0, 0, textureWidth.toDouble(), textureHeight.toDouble()),
      shader,
    );
    final ui.Picture picture = recorder.endRecording();
    try {
      final ui.Image image = picture.toImageSync(textureWidth, textureHeight);
      debugRasterCount++;
      return image;
    } catch (error) {
      reportFailure(error);
      return null;
    } finally {
      picture.dispose();
    }
  }

  static int _clampTextureSize(int value) {
    if (value < _minTextureSize) return _minTextureSize;
    if (value > _maxTextureSize) return _maxTextureSize;
    return value;
  }

  /// Drops every cached texture and allows retrying the texture path.
  static void clear() {
    for (final image in _cache.values) {
      image.dispose();
    }
    _cache.clear();
    _failed = false;
  }

  /// Computes the resolution used for a texture covering [width] x [height]
  /// grid cells. Exposed for tests and for the benchmark page.
  @visibleForTesting
  static int textureSizeFor(int cells) =>
      _clampTextureSize(cells * texelsPerCell);
}
