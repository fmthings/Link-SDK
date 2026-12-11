import 'package:flutter/foundation.dart';

import '../pitch.dart';

enum FluteScale {
  chromatic('Chromatic', chromaticDegrees),
  major('Major', majorDegrees),
  minor('Minor', minorDegrees),
  pentatonic('Pentatonic', majorPentatonicDegrees),
  dorian('Dorian', dorianDegrees),
  phrygian('Phrygian', [0, 1, 3, 5, 7, 8, 10]);

  const FluteScale(this.label, this.intervals);
  final String label;
  final List<int> intervals;

  int semitones(int degree) =>
      12 * (degree ~/ intervals.length) + intervals[degree % intervals.length];
}

const fluteNoteNames = [
  'C',
  'C♯',
  'D',
  'D♯',
  'E',
  'F',
  'F♯',
  'G',
  'G♯',
  'A',
  'A♯',
  'B',
];

// Low to high. The common opening sequence (1111, 1110, 1100,
// 1000, 0000) spans the range, with cross-fingerings in between.
// Bits 0–3 represent holes 1–4 from left to right.
const fluteFingering = [
  0xf,
  0xe,
  0xd,
  0xb,
  0x7,
  0xc,
  0xa,
  0x9,
  0x6,
  0x5,
  0x3,
  0x8,
  0x4,
  0x2,
  0x1,
  0x0,
];

String fluteNoteName(int midi) =>
    '${fluteNoteNames[midi % 12]}${midi ~/ 12 - 1}';

typedef FluteBreath = ({double level, String state});

class FluteVoice {
  int mask = 0, root = 0, octave = 3;
  FluteScale scale = FluteScale.major;
  final _level = ValueNotifier(0.0);

  ValueListenable<double> get level => _level;

  int noteFor(int closed) =>
      (octave + 1) * 12 +
      root +
      scale.semitones(fluteFingering.indexOf(closed));

  void updateBreath(double level) {
    _level.value = level.isFinite ? level.clamp(0, 1) : 0;
  }

  List<int> frame({bool silence = false}) {
    final pitch = semitonesToMillivolts(noteFor(mask) - 60).clamp(-5000, 5000);
    final air = silence ? 0 : (_level.value * 5000).round();
    return [
      pitch,
      pitch,
      air,
      air,
      for (var hole = 0; hole < 4; hole++)
        if (!silence && mask & (1 << hole) != 0) 5000 else 0,
    ];
  }

  void dispose() => _level.dispose();
}
