import 'dart:math' as math;

/// The seven splits of a full binary partition with eight CV leaves.
class ShakerWeights {
  static const count = 8;
  static const minArea = 0.01, maxArea = 0.90;
  final _splits = List.filled(count - 1, 0.5);
  final _areas = List.filled(count, 1 / count);

  double split(int branch) => _splits[branch - 1];

  ({double min, double max}) splitLimits(int branch) {
    final ratio = split(branch);
    final leavesPerSide = count >> branch.bitLength;
    final first = branch * 2 * leavesPerSide - count;
    var min = 0.0, max = 1.0;
    // Moving a divider scales all its descendants on each side uniformly.
    for (var i = first; i < first + 2 * leavesPerSide; i++) {
      final area = _areas[i];
      if (i < first + leavesPerSide) {
        min = math.max(min, minArea * ratio / area);
        max = math.min(max, maxArea * ratio / area);
      } else {
        min = math.max(min, 1 - maxArea * (1 - ratio) / area);
        max = math.min(max, 1 - minArea * (1 - ratio) / area);
      }
    }
    // An already saturated leaf can introduce a rounding error at the limit.
    return (min: math.min(min, ratio), max: math.max(max, ratio));
  }

  bool resize(int branch, double fraction) {
    final limits = splitLimits(branch);
    final ratio = fraction.clamp(limits.min, limits.max);
    if (ratio == split(branch)) return false;
    _splits[branch - 1] = ratio;
    final leaves = count >> (branch.bitLength - 1);
    final first = branch * leaves - count;
    for (var output = first; output < first + leaves; output++) {
      var area = 1.0;
      for (var leaf = count + output; leaf > 1; leaf ~/= 2) {
        final ratio = split(leaf ~/ 2);
        area *= leaf.isEven ? ratio : 1 - ratio;
      }
      _areas[output] = area;
    }
    return true;
  }

  double probability(int output) => _areas[output];

  int draw(math.Random random) {
    // Keep the original random number of simultaneous hits. Draw distinct CV
    // outputs by area, so an equal partition also preserves the old odds.
    const all = (1 << count) - 1;
    var remaining = 1 + random.nextInt(all);
    var selected = 0;
    var total = 1.0;
    while (remaining != 0) {
      remaining &= remaining - 1;
      var roll = random.nextDouble() * total;
      for (var available = all ^ selected; available != 0;) {
        final bit = available & -available;
        final weight = _areas[bit.bitLength - 1];
        available ^= bit;
        if (roll < weight || available == 0) {
          selected |= bit;
          total -= weight;
          break;
        }
        roll -= weight;
      }
    }
    return selected;
  }
}
