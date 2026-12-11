const chromaticDegrees = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
const majorDegrees = [0, 2, 4, 5, 7, 9, 11];
const minorDegrees = [0, 2, 3, 5, 7, 8, 10];
const dorianDegrees = [0, 2, 3, 5, 7, 9, 10];
const majorPentatonicDegrees = [0, 2, 4, 7, 9];

const _pitchNames = [
  'C',
  'C#',
  'D',
  'D#',
  'E',
  'F',
  'F#',
  'G',
  'G#',
  'A',
  'A#',
  'B',
];

String pitchName(int note, {bool showOctave = true}) {
  final pitchClass = note % 12;
  final octave = (note - pitchClass) ~/ 12;
  final name = _pitchNames[pitchClass];
  if (!showOctave || octave == 0) return name;
  return '$name${octave > 0 ? '+' : ''}$octave';
}

int semitonesToMillivolts(num semitones) => (semitones * 1000 / 12).round();
