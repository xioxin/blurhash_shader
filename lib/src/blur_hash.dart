import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'blur_data.dart';
import 'blur_hash_texture_cache.dart';
import 'common.dart';

export 'blur_data.dart';

/// Selects how a [BlurHash] is turned into pixels.
enum BlurHashRenderMode {
  /// Rasterizes the decoded coefficients into a small texture once and lets the
  /// GPU bilinearly upscale it while painting (default).
  ///
  /// This is the cheapest option: static placeholders cost a single textured
  /// quad per frame, and identical hashes share the same texture.
  texture,

  /// Runs the optimized fragment shader at device resolution for every frame.
  ///
  /// Useful when a caller needs per-frame shader output (for example inside a
  /// shader based transition) or wants to compare against [texture].
  shader,

  /// Runs the reference fragment shader (per-pixel `cos`, division and `floor`)
  /// at device resolution. Kept for benchmarking and fidelity comparisons.
  shaderClassic,
}

class BlurHash extends StatefulWidget {
  final String hash;
  final double punch;
  final Widget? child;
  final BlurHashRenderMode renderMode;

  const BlurHash(
    this.hash, {
    this.punch = 1.0,
    this.child,
    this.renderMode = BlurHashRenderMode.texture,
    super.key,
  });

  static const String _shader64 =
      'packages/blurhash_shader/shaders/blurhash_64.frag';
  static const String _shader64Classic =
      'packages/blurhash_shader/shaders/blurhash_64_naive.frag';
  // When this package is the root package (for example while running its own
  // tests) the shaders are bundled without the `packages/<name>/` prefix.
  static const String _shader64RootPackage = 'shaders/blurhash_64.frag';
  static const String _shader64ClassicRootPackage =
      'shaders/blurhash_64_naive.frag';

  static ui.FragmentProgram? _fragmentProgram;
  static ui.FragmentProgram? _fragmentProgramClassic;
  static ui.FragmentShader? _sharedShader;
  static ui.FragmentShader? _sharedClassicShader;

  static const int _dataCacheCapacity = 256;
  static final LinkedHashMap<String, Map<double, BlurData>> _blurHashDataCache =
      LinkedHashMap<String, Map<double, BlurData>>();

  /// Loads the shader variants used by this package.
  ///
  /// Call this once (and await it) before building any [BlurHash] widget, for
  /// example at the beginning of `main`.
  static Future<void> loadShader() async {
    if (_fragmentProgram != null && _fragmentProgramClassic != null) {
      return;
    }
    _fragmentProgram = _fragmentProgram ??
        await _loadFragmentProgram(_shader64, _shader64RootPackage);
    _fragmentProgramClassic = _fragmentProgramClassic ??
        await _loadFragmentProgram(
            _shader64Classic, _shader64ClassicRootPackage);
    // The programs may have been reloaded (hot reload), so drop every shader
    // instance and rasterized texture derived from the previous programs.
    _sharedShader?.dispose();
    _sharedShader = null;
    _sharedClassicShader?.dispose();
    _sharedClassicShader = null;
    BlurHashTextureCache.clear();
  }

  static Future<ui.FragmentProgram> _loadFragmentProgram(
      String assetKey, String rootPackageAssetKey) async {
    try {
      return await ui.FragmentProgram.fromAsset(assetKey);
    } on Object catch (packageError) {
      try {
        return await ui.FragmentProgram.fromAsset(rootPackageAssetKey);
      } on Object catch (_) {
        throw Exception(
            'Unable to load the BlurHash shader asset "$assetKey": $packageError');
      }
    }
  }

  static ui.FragmentProgram _requireProgram(ui.FragmentProgram? program) {
    if (program == null) {
      throw Exception(
          'BlurHashShader not loaded, please call await BlurHash.loadShader() in the main function');
    }
    return program;
  }

  /// Returns a new shader using the optimized fragment program.
  ///
  /// Most callers should not need this: the package internally shares a single
  /// shader instance because the engine copies the uniforms into the display
  /// list when a draw call is recorded.
  static ui.FragmentShader getShader() {
    return _requireProgram(_fragmentProgram).fragmentShader();
  }

  /// The shared shader instance used for [mode].
  static ui.FragmentShader sharedShaderFor(BlurHashRenderMode mode) {
    if (mode == BlurHashRenderMode.shaderClassic) {
      return _sharedClassicShader ??=
          _requireProgram(_fragmentProgramClassic).fragmentShader();
    }
    return _sharedShader ??= _requireProgram(_fragmentProgram).fragmentShader();
  }

  /// Texture resolution (in texels) per BlurHash grid cell.
  ///
  /// 16 keeps the bilinear upscale error far below one 8-bit step. Changing this
  /// value drops previously rasterized textures.
  static int get texelsPerCell => BlurHashTextureCache.texelsPerCell;

  static set texelsPerCell(int value) {
    final int clamped = value < 2 ? 2 : (value > 64 ? 64 : value);
    if (clamped == BlurHashTextureCache.texelsPerCell) return;
    BlurHashTextureCache.texelsPerCell = clamped;
    BlurHashTextureCache.clear();
  }

  /// Maximum number of cached offscreen textures.
  static int get textureCacheCapacity => BlurHashTextureCache.capacity;

  static set textureCacheCapacity(int value) {
    BlurHashTextureCache.capacity = value < 1 ? 1 : value;
    BlurHashTextureCache.trim();
  }

  /// Drops the decoded data cache and every rasterized texture.
  static void clearCaches() {
    _blurHashDataCache.clear();
    BlurHashTextureCache.clear();
  }

  static BlurData decode(String blurHash, {double punch = 1.0}) {
    final Map<double, BlurData>? cachedByPunch =
        _blurHashDataCache.remove(blurHash);
    if (cachedByPunch != null) {
      final BlurData? cached = cachedByPunch[punch];
      if (cached != null) {
        // Re-insert to mark it as the most recently used hash.
        _blurHashDataCache[blurHash] = cachedByPunch;
        return cached;
      }
    }
    final sizeFlag = decode83(blurHash[0]);
    final numY = (sizeFlag ~/ 9) + 1;
    final numX = (sizeFlag % 9) + 1;
    if (blurHash.length != 4 + 2 * numX * numY) {
      throw Exception(
          'blurhash length mismatch: length is ${blurHash.length} but '
          'it should be ${4 + 2 * numX * numY}');
    }
    if (numX * numY > 64) {
      throw Exception(
          'blurhash size is too large, width * height must be <= 64');
    }
    final quantisedMaximumValue = decode83(blurHash[1]);
    final maximumValue = (quantisedMaximumValue + 1) / 166;
    final colors = List<DoubleColor>.generate(numX * numY, (i) {
      late final DoubleColor color;
      if (i == 0) {
        final value = decode83(blurHash.substring(2, 6));
        color = decodeDC(value);
      } else {
        final value = decode83(blurHash.substring(4 + i * 2, 6 + i * 2));
        color = decodeAC(value, maximumValue * punch);
      }
      return color;
    }, growable: false);
    final data = BlurData(
      width: numX,
      height: numY,
      quantised: maximumValue,
      punch: punch,
      colors: colors,
    );
    final Map<double, BlurData> byPunch = cachedByPunch ?? <double, BlurData>{};
    byPunch[punch] = data;
    _blurHashDataCache[blurHash] = byPunch;
    while (_blurHashDataCache.length > _dataCacheCapacity) {
      _blurHashDataCache.remove(_blurHashDataCache.keys.first);
    }
    return data;
  }

  @override
  State<BlurHash> createState() => _BlurHashState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<String>('hash', hash));
    properties.add(DiagnosticsProperty<double>('punch', punch));
    properties.add(EnumProperty<BlurHashRenderMode>('renderMode', renderMode));
  }
}

class _BlurHashState extends State<BlurHash> {
  @override
  Widget build(BuildContext context) {
    final data = BlurHash.decode(widget.hash, punch: widget.punch);
    return CustomPaint(
      isComplex: true,
      willChange: false,
      painter: BlurHashPainter(data, null, widget.renderMode),
      child: widget.child,
    );
  }
}

/// A paint configuration reused for the texture based path.
///
/// Textures are generated at sRGB values, so a plain bilinear sample is enough:
/// every texel is already within one 8-bit step of the exact shader output.
final Paint _texturePaint = Paint()
  ..isAntiAlias = false
  ..filterQuality = FilterQuality.low;

/// Paints [data] into [rect] using [mode].
void _paintBlurData(
  Canvas canvas,
  Rect rect,
  BlurData data,
  BlurHashRenderMode mode, {
  ui.FragmentShader? shader,
  _TransientTexture? transient,
}) {
  if (rect.isEmpty) return;
  if (mode == BlurHashRenderMode.texture) {
    final ui.FragmentShader textureShader =
        BlurHash.sharedShaderFor(BlurHashRenderMode.texture);
    final ui.Image? image = transient != null
        ? transient.resolve(data, textureShader)
        : BlurHashTextureCache.acquire(data, textureShader);
    if (image != null) {
      try {
        canvas.drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          rect,
          _texturePaint,
        );
        return;
      } on ui.PictureRasterizationException catch (error) {
        // The offscreen snapshot failed (no GPU context, texture too large, ...).
        // Degrade to the full resolution shader for the rest of the session.
        transient?.discard();
        BlurHashTextureCache.reportFailure(error);
      }
    }
  }
  data.paint(canvas, rect, shader ?? BlurHash.sharedShaderFor(mode));
}

/// Holds the (uncached) texture of a cross-fade frame.
///
/// Animated decorations produce a new [BlurData] every frame, so caching those
/// textures in the shared cache would evict the useful static entries. Instead
/// the owning painter keeps exactly one texture and replaces it each frame.
class _TransientTexture {
  ui.Image? _image;
  BlurData? _data;

  ui.Image? resolve(BlurData data, ui.FragmentShader shader) {
    final ui.Image? current = _image;
    if (current != null && _data != null && _data == data) {
      return current;
    }
    _image = null;
    _data = null;
    // Safe even if a display list still references the image: display lists
    // hold their own handle on the underlying image.
    current?.dispose();
    final ui.Image? image = BlurHashTextureCache.rasterize(data, shader);
    _image = image;
    _data = image == null ? null : data;
    return image;
  }

  void discard() {
    _image?.dispose();
    _image = null;
    _data = null;
  }
}

class BlurHashPainter extends CustomPainter {
  final BlurData data;

  /// Optional shader override. When `null`, the shared shader matching
  /// [renderMode] is used.
  final ui.FragmentShader? shader;

  final BlurHashRenderMode renderMode;

  /// When a [shader] is supplied the painter keeps the previous behavior of
  /// drawing with that shader at full resolution, unless [renderMode] is given
  /// explicitly.
  BlurHashPainter(this.data, [this.shader, BlurHashRenderMode? renderMode])
      : renderMode = renderMode ??
            (shader == null
                ? BlurHashRenderMode.texture
                : BlurHashRenderMode.shader);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    _paintBlurData(canvas, Offset.zero & size, data, renderMode,
        shader: shader);
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) {
    if (oldDelegate is BlurHashPainter) {
      return oldDelegate.data != data || oldDelegate.renderMode != renderMode;
    }
    return true;
  }

  @override
  bool hitTest(Offset position) {
    return false;
  }
}

class BlurHashImageProvider extends ImageProvider<BlurHashImageProvider> {
  final String hash;
  final double punch;
  final int size;
  final double scale;

  BlurHashImageProvider(
    this.hash, {
    this.punch = 1.0,
    this.size = 64,
    this.scale = 1.0,
  });

  @override
  ImageStreamCompleter loadImage(
      BlurHashImageProvider key, ImageDecoderCallback decode) {
    return OneFrameImageStreamCompleter(_loadAsync(key));
  }

  Future<ImageInfo> _loadAsync(BlurHashImageProvider key) async {
    assert(key == this);
    final data = BlurHash.decode(hash, punch: punch);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final shader = BlurHash.sharedShaderFor(BlurHashRenderMode.texture);
    data.paint(
        canvas, Offset.zero & Size(size.toDouble(), size.toDouble()), shader);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(size, size);
      return ImageInfo(image: image, scale: key.scale);
    } finally {
      picture.dispose();
    }
  }

  @override
  Future<BlurHashImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<BlurHashImageProvider>(this);
  }

  @override
  bool operator ==(Object other) => other.runtimeType != runtimeType
      ? false
      : other is BlurHashImageProvider &&
          other.hash == hash &&
          other.punch == punch &&
          other.size == size &&
          other.scale == scale;

  @override
  int get hashCode => Object.hash(hash, punch, size, scale);

  @override
  String toString() =>
      '$runtimeType($hash, punch: $punch, size: $size, scale: $scale)';
}

class BlurHashDecoration extends Decoration {
  final BlurData data;
  final ShapeBorder? shape;
  final BlurHashRenderMode renderMode;

  /// Whether this instance was produced by [Decoration.lerp] and therefore
  /// represents a single frame of a transition.
  final bool _isTransitioning;

  BlurHashDecoration(
    String hash, {
    this.shape,
    this.renderMode = BlurHashRenderMode.texture,
  })  : data = BlurHash.decode(hash),
        _isTransitioning = false;

  const BlurHashDecoration.data(
    this.data, {
    this.shape,
    this.renderMode = BlurHashRenderMode.texture,
  }) : _isTransitioning = false;

  const BlurHashDecoration._transitioning(
    this.data, {
    this.shape,
    this.renderMode = BlurHashRenderMode.texture,
  }) : _isTransitioning = true;

  @override
  bool get isComplex => true;

  @override
  BlurHashDecoration? lerpFrom(Decoration? a, double t) {
    assert(debugAssertIsValid());
    if (a is BlurHashDecoration) {
      if (a.renderMode == renderMode && a.shape == shape && a.data == data) {
        return this;
      }
      return BlurHashDecoration._transitioning(
        a.data.lerp(data, t),
        shape: ShapeBorder.lerp(a.shape, shape, t),
        renderMode: renderMode,
      );
    }
    return this;
  }

  @override
  BlurHashDecoration? lerpTo(Decoration? b, double t) {
    assert(debugAssertIsValid());
    if (b is BlurHashDecoration) {
      if (b.renderMode == renderMode && b.shape == shape && b.data == data) {
        return this;
      }
      return BlurHashDecoration._transitioning(
        data.lerp(b.data, t),
        shape: ShapeBorder.lerp(shape, b.shape, t),
        renderMode: renderMode,
      );
    }
    return this;
  }

  @override
  BoxPainter createBoxPainter([void Function()? onChanged]) {
    return _BlurHashDecorationPainter(
      data,
      shape,
      renderMode,
      _isTransitioning,
      onChanged,
    );
  }

  @override
  bool hitTest(Size size, Offset position, {TextDirection? textDirection}) {
    if (shape == null) return true;
    return shape!
        .getOuterPath(Offset.zero & size, textDirection: textDirection)
        .contains(position);
  }

  @override
  Path getClipPath(Rect rect, TextDirection textDirection) {
    if (shape == null) return Path()..addRect(rect);
    return shape!.getInnerPath(rect, textDirection: textDirection);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is BlurHashDecoration &&
        other.data == data &&
        other.shape == shape &&
        other.renderMode == renderMode &&
        other._isTransitioning == _isTransitioning;
  }

  @override
  int get hashCode => Object.hash(data, shape, renderMode, _isTransitioning);
}

class _BlurHashDecorationPainter extends BoxPainter {
  BlurData data;
  final ShapeBorder? shape;
  final BlurHashRenderMode renderMode;
  final bool isTransitioning;
  final _TransientTexture _transient = _TransientTexture();

  _BlurHashDecorationPainter(
    this.data,
    this.shape,
    this.renderMode,
    this.isTransitioning, [
    super.onChanged,
  ]);

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null || size.isEmpty) return;
    final rect = offset & size;
    canvas.save();
    if (shape != null) {
      shape!.paint(canvas, rect);
      canvas.clipPath(
        shape!.getInnerPath(
          rect,
          textDirection: TextDirection.ltr,
        ),
      );
    }
    _paintBlurData(
      canvas,
      rect,
      data,
      renderMode,
      transient: isTransitioning ? _transient : null,
    );
    canvas.restore();
  }

  @override
  void dispose() {
    _transient.discard();
    super.dispose();
  }
}
