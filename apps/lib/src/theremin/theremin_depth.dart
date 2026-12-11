import 'dart:typed_data';

class ThereminDepthFrame {
  const ThereminDepthFrame(this.millimeters, {this.rotated = false});

  // The iOS bridge sends the mirrored left half of the sampled 48 × 36 map.
  static const width = 24, height = 36;
  final Uint16List millimeters;
  final bool rotated;
}

class ThereminDepthTracker {
  static const nearMm = 100.0, farMm = 500.0;
  static const _pixelCount =
      ThereminDepthFrame.width * ThereminDepthFrame.height;

  final _visited = Uint8List(_pixelCount);
  final _component = Uint16List(_pixelCount);
  final _depths = Uint16List(_pixelCount);
  final _history = <double>[];
  double? _distance;
  bool? _rotated;
  int _missing = 0;
  double? get distance => _distance;

  void reset() {
    _history.clear();
    _distance = null;
    _missing = 0;
    _rotated = null;
  }

  double? update(ThereminDepthFrame sample, {required double smoothing}) {
    if (sample.rotated != _rotated) {
      reset();
      _rotated = sample.rotated;
    }

    final pixels = sample.millimeters;
    const width = ThereminDepthFrame.width;
    const limit = farMm + 70, tolerance = 55;
    const minArea = 9, maxArea = _pixelCount * 9 ~/ 10;
    _visited.fillRange(0, _pixelCount, 0);
    double? nearest;
    var count = 0;

    bool inRange(int depth) => depth >= nearMm && depth <= limit;
    void enqueue(int index, int from) {
      final depth = pixels[index];
      if (_visited[index] != 0 ||
          !inRange(depth) ||
          (depth - from).abs() > tolerance) {
        return;
      }
      _visited[index] = 1;
      _component[count++] = index;
    }

    // Ignore isolated pixels and nearly solid foreground such as a close wall.
    for (var center = 0; center < _pixelCount; center++) {
      if (_visited[center] != 0 || !inRange(pixels[center])) continue;
      _visited[center] = 1;
      count = 1;
      _component[0] = center;
      for (var i = 0; i < count; i++) {
        final index = _component[i];
        final depth = _depths[i] = pixels[index];
        final column = index % width;
        if (column > 0) enqueue(index - 1, depth);
        if (column + 1 < width) enqueue(index + 1, depth);
        if (index >= width) enqueue(index - width, depth);
        if (index + width < _pixelCount) enqueue(index + width, depth);
      }
      if (count < minArea || count > maxArea) continue;
      final middle = _median(Uint16List.sublistView(_depths, 0, count));
      if (nearest == null || middle < nearest) nearest = middle;
    }

    if (nearest == null) {
      if (++_missing >= 4) {
        _history.clear();
        _distance = null;
      }
    } else {
      _missing = 0;
      _history.add(nearest);
      if (_history.length > 3) _history.removeAt(0);
      final median = _median(_history.toList());
      final previous = _distance ?? median;
      _distance = previous + (median - previous) * (1 - .88 * smoothing);
    }
    return _distance;
  }

  static double _median(List<num> values) {
    values.sort();
    return (values[(values.length - 1) ~/ 2] + values[values.length ~/ 2]) / 2;
  }
}
