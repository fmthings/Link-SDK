import 'dart:typed_data';

import 'package:flutter/foundation.dart';

class SketchPattern extends ChangeNotifier {
  static const trackCount = 8;
  static const sampleCount = 257;
  static const normalLength = 4;
  static const maxLength = 64;

  final _tracks = List<Int16List?>.filled(trackCount, null);
  int _length = normalLength * 2;
  int _clearRevision = 0;
  int get length => _length;
  int get clearRevision => _clearRevision;
  bool get hasCurves => _tracks.any((curve) => curve != null);
  Int16List? curve(int track) => _tracks[track];

  void setLength(int length) {
    if (length < 1 || length > maxLength || _length == length) return;
    _length = length;
    notifyListeners();
  }

  void clear() {
    if (!hasCurves) return;
    _tracks.fillRange(0, trackCount, null);
    _clearRevision++;
    notifyListeners();
  }

  void clearTrack(int track) {
    if (_tracks[track] == null) return;
    _tracks[track] = null;
    notifyListeners();
  }

  void draw(int track, int from, int fromMv, int to, int toMv) {
    final curve = _tracks[track] ??= Int16List(sampleCount);
    if (from == to) {
      curve[to] = toMv;
    } else {
      final start = from < to ? from : to, end = from < to ? to : from;
      for (var i = start; i <= end; i++) {
        curve[i] = (fromMv + (toMv - fromMv) * (i - from) / (to - from))
            .round();
      }
    }
    notifyListeners();
  }

  List<int> frame(double phase) {
    final position = (phase % 1) * (sampleCount - 1);
    final a = position.floor(), b = (a + 1).clamp(0, sampleCount - 1);
    return [
      for (final curve in _tracks)
        if (curve == null)
          0
        else
          (curve[a] + (curve[b] - curve[a]) * (position - a)).round(),
    ];
  }
}
