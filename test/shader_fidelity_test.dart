import 'dart:typed_data';
import 'dart:ui';
import 'dart:ui' as ui;

import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:blurhash_shader/src/blur_hash_texture_cache.dart';
import 'package:flutter_test/flutter_test.dart';

const _hash4x3 = r'LEHLk~WB2yk8pyo0adR*.7kCMdnj';
const _hashLarge =
    r'rLLXc8J7.Ao~9FIAkXITR,_3=|soM_M{bca#kCRj.9adD%IUs,%gi^R*n%-;RjMxtRbwRPkXofkCR3bbnO%Mx]MxRjazWXO@jFtSRjjYbbR5ozs:';

bool _shaderReady = false;
String? _shaderLoadError;

class _Diff {
  const _Diff({
    required this.mean,
    required this.p99,
    required this.max,
    required this.above2,
  });

  final double mean;
  final int p99;
  final int max;
  final double above2;

  @override
  String toString() => 'mean: ${mean.toStringAsFixed(3)}, p99: $p99, '
      'max: $max, >2: ${(above2 * 100).toStringAsFixed(2)}%';
}

Future<ui.Image> _render(
  BlurData data,
  BlurHashRenderMode mode,
  int pixels, {
  ui.FragmentShader? shader,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  BlurHashPainter(data, shader, mode).paint(
    canvas,
    Size(pixels.toDouble(), pixels.toDouble()),
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(pixels, pixels);
  } finally {
    picture.dispose();
  }
}

Future<Uint8List> _bytes(ui.Image image) async {
  final ByteData? data =
      await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

_Diff _compare(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  int sum = 0;
  int max = 0;
  int above = 0;
  final List<int> values = List<int>.filled(a.length, 0);
  for (int i = 0; i < a.length; i++) {
    final int d = (a[i] - b[i]).abs();
    values[i] = d;
    sum += d;
    if (d > max) max = d;
    if (d > 2) above++;
  }
  values.sort();
  final int p99 =
      values[(values.length * 0.99).floor().clamp(0, values.length - 1)];
  return _Diff(
    mean: sum / a.length,
    p99: p99,
    max: max,
    above2: above / a.length,
  );
}

bool _requireShaders() {
  if (_shaderReady) return true;
  markTestSkipped(
      'fragment shader assets are not available: $_shaderLoadError');
  return false;
}

void main() {
  setUpAll(() async {
    try {
      await BlurHash.loadShader();
      _shaderReady = true;
    } catch (error) {
      _shaderReady = false;
      _shaderLoadError = '$error';
    }
  });

  test('Chebyshev shader matches the reference implementation', () async {
    if (!_requireShaders()) return;
    for (final hash in <String>[_hash4x3, _hashLarge]) {
      final data = BlurHash.decode(hash);
      final optimized = await _render(data, BlurHashRenderMode.shader, 256);
      final reference =
          await _render(data, BlurHashRenderMode.shaderClassic, 256);
      final diff = _compare(await _bytes(optimized), await _bytes(reference));
      optimized.dispose();
      reference.dispose();
      // ignore: avoid_print
      print('shader fidelity ${data.width}x${data.height}: $diff');
      expect(diff.mean, lessThanOrEqualTo(1.0), reason: '$diff');
      expect(diff.p99, lessThanOrEqualTo(2), reason: '$diff');
      expect(diff.max, lessThanOrEqualTo(4), reason: '$diff');
    }
  });

  test('texture upscaling stays close to the full resolution shader', () async {
    if (!_requireShaders()) return;
    final data = BlurHash.decode(_hashLarge);
    final shader = BlurHash.sharedShaderFor(BlurHashRenderMode.texture);

    final ui.Image? texture = BlurHashTextureCache.rasterize(data, shader);
    if (texture == null) {
      markTestSkipped('offscreen textures are not supported here');
      return;
    }

    ui.Image? upscaled;
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        texture,
        Rect.fromLTWH(
            0, 0, texture.width.toDouble(), texture.height.toDouble()),
        const Rect.fromLTWH(0, 0, 256, 256),
        Paint()..filterQuality = FilterQuality.low,
      );
      final picture = recorder.endRecording();
      try {
        upscaled = await picture.toImage(256, 256);
      } finally {
        picture.dispose();
      }
    } catch (error) {
      texture.dispose();
      markTestSkipped('deferred texture cannot be rasterized here: $error');
      return;
    }

    final reference = await _render(data, BlurHashRenderMode.shader, 256);
    final diff = _compare(await _bytes(upscaled), await _bytes(reference));
    // ignore: avoid_print
    print('texture fidelity ${data.width}x${data.height} '
        '(${texture.width}x${texture.height}): $diff');
    expect(diff.mean, lessThanOrEqualTo(2.5), reason: '$diff');
    expect(diff.p99, lessThanOrEqualTo(5), reason: '$diff');
    expect(diff.max, lessThanOrEqualTo(12), reason: '$diff');

    texture.dispose();
    upscaled.dispose();
    reference.dispose();
  });

  test('shader uniforms are snapshotted for every recorded draw', () async {
    if (!_requireShaders()) return;
    final dataA = BlurHash.decode(_hash4x3);
    final dataB = BlurHash.decode(_hashLarge);

    final referenceA = await _render(dataA, BlurHashRenderMode.shader, 128,
        shader: BlurHash.getShader());
    final referenceB = await _render(dataB, BlurHashRenderMode.shader, 128,
        shader: BlurHash.getShader());

    // Both pictures use the same shared shader instance and are rasterized only
    // after the second draw has already overwritten the uniforms.
    ui.Picture record(BlurData data) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      BlurHashPainter(data, null, BlurHashRenderMode.shader)
          .paint(canvas, const Size(128, 128));
      return recorder.endRecording();
    }

    final pictureA = record(dataA);
    final pictureB = record(dataB);
    final sharedA = await pictureA.toImage(128, 128);
    final sharedB = await pictureB.toImage(128, 128);

    final diffA = _compare(await _bytes(sharedA), await _bytes(referenceA));
    final diffB = _compare(await _bytes(sharedB), await _bytes(referenceB));
    expect(diffA.max, lessThanOrEqualTo(1), reason: '$diffA');
    expect(diffB.max, lessThanOrEqualTo(1), reason: '$diffB');

    sharedA.dispose();
    sharedB.dispose();
    pictureA.dispose();
    pictureB.dispose();
    referenceA.dispose();
    referenceB.dispose();
  });

  test('textures are shared between painters and evicted by the LRU', () async {
    if (!_requireShaders()) return;
    BlurHash.textureCacheCapacity = 2;
    final shader = BlurHash.sharedShaderFor(BlurHashRenderMode.texture);
    final data = BlurHash.decode(_hash4x3);

    final first = BlurHashTextureCache.acquire(data, shader);
    expect(first, isNotNull);
    // 4x3 grid at the default 16 texels per cell.
    expect(first!.width, 64);
    expect(first.height, 48);
    expect(BlurHashTextureCache.acquire(data, shader), same(first));
    expect(BlurHashTextureCache.debugTextureCount, 1);

    // Two more distinct hashes push the first texture out of the 2 entry cache.
    BlurHashTextureCache.acquire(BlurHash.decode(_hashLarge), shader);
    BlurHashTextureCache.acquire(BlurHash.decode(_hash4x3, punch: 1.5), shader);
    expect(BlurHashTextureCache.debugTextureCount, 2);
    expect(first.debugDisposed, isTrue);

    BlurHash.textureCacheCapacity = 64;
    BlurHash.clearCaches();
  });

  test('only the coefficients that are sampled are uploaded', () async {
    if (!_requireShaders()) return;
    final data = BlurHash.decode(_hash4x3);
    BlurData.debugUniformWriteCount = 0;
    final recorder = ui.PictureRecorder();
    BlurHashPainter(data, null, BlurHashRenderMode.shader)
        .paint(Canvas(recorder), const Size(16, 16));
    recorder.endRecording().dispose();
    expect(BlurData.debugUniformWriteCount, 3 * data.colors.length);
  });
}
