import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:flutter_test/flutter_test.dart';

BlurData _data({
  int width = 4,
  int height = 3,
  double quantised = 0.1,
  double punch = 1.0,
  double opacity = 1.0,
  double colorSeed = 0.0,
  BlurData? mixed,
  double? mixedT,
}) {
  return BlurData(
    width: width,
    height: height,
    quantised: quantised,
    punch: punch,
    opacity: opacity,
    colors: List<DoubleColor>.generate(
      width * height,
      (i) => DoubleColor(colorSeed + i * 0.01, colorSeed - i * 0.01, colorSeed),
      growable: false,
    ),
    mixed: mixed,
    mixedT: mixedT,
  );
}

void main() {
  setUp(BlurHash.clearCaches);

  group('equality', () {
    test('equal values are equal and share a hash code', () {
      final a = _data();
      final b = _data();
      expect(identical(a, b), isFalse);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('opacity takes part in equality', () {
      expect(_data(opacity: 1.0), isNot(_data(opacity: 0.5)));
    });

    test('the cross-fade state takes part in equality', () {
      final target = _data(colorSeed: 0.5);
      expect(_data(mixed: target, mixedT: 0.25),
          isNot(_data(mixed: target, mixedT: 0.75)));
      expect(_data(), isNot(_data(mixed: target, mixedT: 0.25)));
    });
  });

  group('lerp', () {
    test('is a no-op for identical data', () {
      final a = _data();
      expect(a.lerp(a, 0.5), same(a));
      // A different instance with the same values also short circuits.
      expect(a.lerp(_data(), 0.5), _data());
    });

    test('returns the endpoints without allocating', () {
      final a = _data();
      final b = _data(colorSeed: 0.5);
      expect(a.lerp(b, 0.0), same(a));
      expect(a.lerp(b, 1.0), same(b));
    });

    test('interpolates coefficient colors for grids of equal size', () {
      final a = _data();
      final b = _data(colorSeed: 1.0);
      final middle = a.lerp(b, 0.5);
      expect(middle.width, a.width);
      expect(middle.height, a.height);
      expect(middle.mixed, isNull);
      expect(middle.colors.length, a.colors.length);
      expect(middle.colors.first.r, closeTo(0.5, 1e-9));
      expect(middle.opacity, closeTo(1.0, 1e-9));
    });

    test('cross-fades when the grid size changes', () {
      final a = _data();
      final b = _data(width: 9, height: 6, colorSeed: 0.5);
      final middle = a.lerp(b, 0.25);
      expect(middle.width, a.width);
      expect(middle.height, a.height);
      expect(middle.mixed, same(b));
      expect(middle.mixedT, 0.25);
      expect(middle.colors, same(a.colors));
      expect(middle.hasTransition, isTrue);
    });

    test('keeps chaining size-changing frames towards the target', () {
      final from = _data();
      final to = _data(width: 9, height: 6, colorSeed: 0.5);
      final firstFrame = from.lerp(to, 0.2);
      final secondFrame = firstFrame.lerp(to, 0.4);
      expect(secondFrame.mixed, same(to));
      expect(secondFrame.mixedT, 0.4);
    });
  });

  group('gridExtent', () {
    test('reports the largest layer of the cross-fade chain', () {
      final inner = _data(width: 2, height: 2, colorSeed: 2.0);
      final middle =
          _data(width: 9, height: 6, colorSeed: 1.0, mixed: inner, mixedT: 0.5);
      final outer = _data(mixed: middle, mixedT: 0.5);
      expect(outer.gridExtent.x, 9);
      expect(outer.gridExtent.y, 6);
    });
  });
}
