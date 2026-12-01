import 'dart:math';
import 'dart:ui';

class DoubleColor {
  final double r;
  final double g;
  final double b;

  const DoubleColor(this.r, this.g, this.b);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is DoubleColor) {
      return r == other.r && g == other.g && b == other.b;
    }
    return false;
  }

  @override
  int get hashCode => Object.hash(r, g, b);

  @override
  String toString() {
    return 'DoubleColor(r: $r, g: $g, b: $b)';
  }

  DoubleColor copyWith({
    double? r,
    double? g,
    double? b,
  }) {
    return DoubleColor(
      r ?? this.r,
      g ?? this.g,
      b ?? this.b,
    );
  }

  DoubleColor lerp(DoubleColor end, double t) {
    if (identical(this, end)) return end;
    return DoubleColor(
      lerpDouble(r, end.r, t)!,
      lerpDouble(g, end.g, t)!,
      lerpDouble(b, end.b, t)!,
    );
  }
}

int _sign(double n) => (n < 0 ? -1 : 1);

num _signPow(double val, double exp) => _sign(val) * pow(val.abs(), exp);

/// Decodes a base83 string.
///
/// Uses a fixed size lookup table instead of scanning [_digitCharacters] for
/// every character, which matters when a long list of placeholders is decoded.
int decode83(String str) {
  int value = 0;
  for (int i = 0; i < str.length; i++) {
    final int code = str.codeUnitAt(i);
    final int digit = code < 128 ? _digitLookup[code] : -1;
    if (digit == -1) {
      throw ArgumentError.value(str, 'str');
    }
    value = value * 83 + digit;
  }
  return value;
}

DoubleColor decodeDC(int value) {
  final intR = value >> 16;
  final intG = (value >> 8) & 255;
  final intB = value & 255;
  return DoubleColor(
      sRGBToLinear(intR), sRGBToLinear(intG), sRGBToLinear(intB));
}

DoubleColor decodeAC(int value, double maximumValue) {
  final quantR = (value / (19 * 19)).floor();
  final quantG = (value / 19).floor() % 19;
  final quantB = value % 19;
  final rgb = DoubleColor(
      _signPow((quantR - 9) / 9, 2.0) * maximumValue,
      _signPow((quantG - 9) / 9, 2.0) * maximumValue,
      _signPow((quantB - 9) / 9, 2.0) * maximumValue);
  return rgb;
}

double sRGBToLinear(int value) {
  final v = value / 255;
  if (v <= 0.04045) {
    return v / 12.92;
  } else {
    return pow((v + 0.055) / 1.055, 2.4) as double;
  }
}

int linearTosRGB(double value) {
  final v = max(0, min(1, value));
  if (v <= 0.0031308) {
    return (v * 12.92 * 255 + 0.5).round();
  } else {
    return ((1.055 * pow(v, 1 / 2.4) - 0.055) * 255 + 0.5).round();
  }
}

const _digitCharacters =
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#\$%*+,-.:;=?@[]^_{|}~";

/// `_digitLookup[codeUnit]` is the base83 digit for that ASCII character, or -1
/// when the character is not part of the alphabet.
final List<int> _digitLookup = _buildDigitLookup();

List<int> _buildDigitLookup() {
  final table = List<int>.filled(128, -1, growable: false);
  final units = _digitCharacters.codeUnits;
  for (int i = 0; i < units.length; i++) {
    table[units[i]] = i;
  }
  return table;
}
