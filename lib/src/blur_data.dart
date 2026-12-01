import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'common.dart';

/// Decoded BlurHash data.
///
/// [colors] holds `width * height` decoded coefficients (the DC term first,
/// followed by the AC terms in row-major order), [opacity] is only used by
/// transitions, and [mixed]/[mixedT] describe an optional cross-fade between
/// two grids of different sizes.
class BlurData {
  final int width;
  final int height;
  final double quantised;
  final double punch;
  final double opacity;
  final List<DoubleColor> colors;

  final BlurData? mixed;
  final double? mixedT;

  const BlurData({
    required this.width,
    required this.height,
    required this.quantised,
    required this.punch,
    required this.colors,
    this.opacity = 1.0,
    this.mixed,
    this.mixedT,
  });

  /// Number of coefficient colors in this grid.
  int get colorCount => colors.length;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is BlurData) {
      return width == other.width &&
          height == other.height &&
          quantised == other.quantised &&
          punch == other.punch &&
          opacity == other.opacity &&
          mixedT == other.mixedT &&
          identical(mixed, other.mixed) &&
          listEquals(colors, other.colors);
    }
    return false;
  }

  @override
  int get hashCode => Object.hash(
        width,
        height,
        quantised,
        punch,
        opacity,
        mixedT,
        identityHashCode(mixed),
        Object.hashAll(colors),
      );

  @override
  String toString() {
    return 'BlurData(w: $width, h: $height, quantised: $quantised, punch: $punch, colors: $colors)';
  }

  BlurData copyWith({
    int? width,
    int? height,
    double? quantised,
    double? punch,
    double? opacity,
    List<DoubleColor>? colors,
    BlurData? mixed,
    double? mixedT,
  }) {
    return BlurData(
      width: width ?? this.width,
      height: height ?? this.height,
      quantised: quantised ?? this.quantised,
      punch: punch ?? this.punch,
      opacity: opacity ?? this.opacity,
      colors: colors ?? this.colors,
      mixed: mixed ?? this.mixed,
      mixedT: mixedT ?? this.mixedT,
    );
  }

  BlurData lerp(BlurData end, double t) {
    if (identical(this, end) || this == end) return end;
    if (t == 1) return end;
    if (t == 0) return this;
    if (width != end.width || height != end.height) {
      if (mixed != null && mixed != end) {
        return mixed!.lerp(end, t);
      }
      return copyWith(
        mixed: end,
        mixedT: t,
      );
    }
    return BlurData(
      width: lerpDouble(width, end.width, t)!.toInt(),
      height: lerpDouble(height, end.height, t)!.toInt(),
      quantised: lerpDouble(quantised, end.quantised, t)!,
      punch: lerpDouble(punch, end.punch, t)!,
      opacity: lerpDouble(opacity, end.opacity, t)!,
      colors: List<DoubleColor>.generate(
        colors.length,
        (i) => colors[i].lerp(
          end.colors[i],
          t,
        ),
        growable: false,
      ),
    );
  }

  /// Whether painting [data] draws more than one coefficient grid (cross-fade).
  bool get hasTransition => mixed != null;

  static final Paint _paint = Paint();

  /// Number of [FragmentShader.setFloat] calls performed by [paint].
  ///
  /// Exposed for tests: the optimized implementation only uploads the red,
  /// green and blue components of the coefficients that are actually used.
  @visibleForTesting
  static int debugUniformWriteCount = 0;

  /// Draws the decoded BlurHash with [shader] (the low level, per-pixel path).
  ///
  /// [o] is an extra opacity multiplier used when this instance takes part in a
  /// cross-fade ([mixed]).
  void paint(Canvas canvas, Rect rect, FragmentShader shader,
      {double o = 1.0}) {
    shader.setFloat(0, rect.left);
    shader.setFloat(1, rect.top);
    shader.setFloat(2, rect.width);
    shader.setFloat(3, rect.height);
    shader.setFloat(4, width.toDouble());
    shader.setFloat(5, height.toDouble());

    // Only upload the coefficients the shader can actually read. The alpha
    // component of each vec4 is never sampled, so it is left untouched.
    final int count = colors.length;
    for (int i = 0; i < count; i++) {
      final color = colors[i];
      final int base = 6 + i * 4;
      shader.setFloat(base, color.r);
      shader.setFloat(base + 1, color.g);
      shader.setFloat(base + 2, color.b);
    }
    debugUniformWriteCount += 3 * count;

    final Paint paint = _paint;
    paint.shader = shader;
    paint.isAntiAlias = false;
    paint.color = Color.fromRGBO(0, 0, 0, opacity * o * (1 - (mixedT ?? 0)));

    canvas.drawRect(rect, paint);

    if (mixed != null) {
      mixed!.paint(canvas, rect, shader, o: mixedT ?? 1);
    }
  }

  /// The number of grid cells that have to be evaluated for this data (the
  /// largest of the cross-fade layers).
  math.Point<int> get gridExtent {
    int w = width;
    int h = height;
    BlurData? layer = mixed;
    while (layer != null) {
      if (layer.width > w) w = layer.width;
      if (layer.height > h) h = layer.height;
      layer = layer.mixed;
    }
    return math.Point<int>(w, h);
  }
}
