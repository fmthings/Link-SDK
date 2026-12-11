const patternSpeedLengths = [64, 32, 16, 8, 4, 2, 1];

String patternSpeedValue(int length, int normalLength) {
  final divisor = normalLength.gcd(length);
  final numerator = normalLength ~/ divisor;
  final denominator = length ~/ divisor;
  return denominator == 1 ? '$numerator' : '$numerator/$denominator';
}

int? patternLengthAtSpeed(String input, int normalLength) {
  final parts = input.trim().replaceFirst(RegExp(r'^×\s*'), '').split('/');
  final double? rate;
  if (parts.length == 1) {
    rate = double.tryParse(parts.first);
  } else if (parts.length == 2) {
    final numerator = int.tryParse(parts.first);
    final denominator = int.tryParse(parts.last);
    rate = numerator != null && denominator != null && denominator > 0
        ? numerator / denominator
        : null;
  } else {
    return null;
  }
  if (rate == null || !rate.isFinite || rate <= 0) return null;
  final length = normalLength / rate;
  const tolerance = 1e-8;
  if (length < 1 - tolerance || length > 64 + tolerance) return null;
  final beats = length.round();
  return (length - beats).abs() < tolerance ? beats : null;
}
