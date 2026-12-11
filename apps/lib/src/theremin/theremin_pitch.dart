import '../pitch.dart';

enum ThereminScale {
  chromatic('Chromatic', chromaticDegrees),
  major('Major', majorDegrees),
  minor('Minor', minorDegrees),
  majorPentatonic('Major Pentatonic', majorPentatonicDegrees),
  minorPentatonic('Minor Pentatonic', [0, 3, 5, 7, 10]),
  dorian('Dorian', dorianDegrees),
  mixolydian('Mixolydian', [0, 2, 4, 5, 7, 9, 10]);

  const ThereminScale(this.label, this._degrees);

  final String label;
  final List<int> _degrees;

  List<int> get degrees => _degrees.toList();
}

class ThereminPitch {
  ThereminPitch({
    this.root = 0,
    this.scale = ThereminScale.major,
    this.octaves = 2,
  }) : assert(root >= 0 && root < 12),
       assert(octaves >= 1 && octaves <= 3),
       _degrees = scale._degrees;

  final int root, octaves;
  final ThereminScale scale;
  final List<int> _degrees;
  int _degree = 0;
  double _progress = 0;

  ({int degree, double progress}) get position =>
      (degree: _degree, progress: _progress);

  int _noteAt(int degree) =>
      root +
      12 * (degree ~/ _degrees.length) +
      _degrees[degree % _degrees.length];

  static String rootName(int semitones) =>
      pitchName(semitones, showOctave: false);

  // FM Link's default reference note is MIDI 60 (C4) at 0 V.
  static String noteName(int semitones) =>
      '${rootName(semitones)}${4 + semitones ~/ 12}';

  int get note => _noteAt(_degree);
  List<int> get millivolts => List.generate(
    4,
    (voice) => semitonesToMillivolts(_noteAt(_degree + voice)),
  );

  void update(double distanceMm, double nearMm, double farMm) {
    final fraction = ((distanceMm - nearMm) / (farMm - nearMm)).clamp(0.0, 1.0);
    final target = root + fraction * octaves * 12;
    final last = octaves * _degrees.length;

    double boundary(int degree) => (_noteAt(degree) + _noteAt(degree + 1)) / 2;

    // Retain the current note until the input crosses the midpoint by 16 cents.
    const hysteresis = .16;
    while (_degree < last && target > boundary(_degree) + hysteresis) {
      _degree++;
    }
    while (_degree > 0 && target < boundary(_degree - 1) - hysteresis) {
      _degree--;
    }
    // Measure between rising thresholds so each new note starts at the bottom.
    final lower = _degree == 0 ? root : boundary(_degree - 1) + hysteresis;
    final upper = _degree == last
        ? _noteAt(last)
        : boundary(_degree) + hysteresis;
    _progress = ((target - lower) / (upper - lower)).clamp(0.0, 1.0);
  }
}
