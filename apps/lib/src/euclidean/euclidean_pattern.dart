class EuclideanTrack {
  const EuclideanTrack(this.steps, this.pulses, this.rotation);

  static const maxSteps = 32;

  final int steps;
  final int pulses;
  final int rotation;

  bool hits(int step) => ((step - rotation) * pulses) % steps < pulses;

  EuclideanTrack withSteps(int value) =>
      EuclideanTrack(value, pulses.clamp(0, value), rotation % value);

  @override
  bool operator ==(Object other) =>
      other is EuclideanTrack &&
      steps == other.steps &&
      pulses == other.pulses &&
      rotation == other.rotation;

  @override
  int get hashCode => Object.hash(steps, pulses, rotation);
}

class EuclideanPattern {
  final _tracks = [
    const EuclideanTrack(16, 4, 0),
    const EuclideanTrack(16, 2, 4),
    const EuclideanTrack(16, 7, 2),
    const EuclideanTrack(12, 5, 0),
    const EuclideanTrack(8, 3, 1),
    const EuclideanTrack(16, 5, 3),
    const EuclideanTrack(9, 2, 0),
    const EuclideanTrack(16, 3, 5),
  ];

  static const outputCount = 8;
  static const outputMask = (1 << outputCount) - 1;
  static const low = <int>[0, 0, 0, 0, 0, 0, 0, 0];

  EuclideanTrack operator [](int output) => _tracks[output];

  void operator []=(int output, EuclideanTrack track) =>
      _tracks[output] = track;
}
