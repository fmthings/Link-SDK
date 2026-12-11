import '../protocol/control_codec.dart';

enum MidiMonitorFilter {
  all,
  cvLearn,
  bleNotes,
  usbNotes,
  trsNotes;

  static MidiMonitorFilter notesFrom(int source) =>
      values[bleNotes.index + source];
}

class MidiMonitorEvent {
  const MidiMonitorEvent(this.timestampMs, this.packed);
  final int timestampMs, packed;
  int get port => packed & 3;
  bool get output => (packed & 4) != 0;
  int get length => (packed >> 3) & 3;
  int get status => (packed >> 5) & 255;
  int get data1 => (packed >> 13) & 127;
  int get data2 => (packed >> 20) & 127;
  String get source => const ['BLE', 'USB', 'TRS', 'Internal'][port];
  String get direction => output ? 'OUT' : 'IN';
  int? get channel => status < 0xf0 ? (status & 15) + 1 : null;
  String get hex => [
    status,
    if (length > 0) data1,
    if (length > 1) data2,
  ].map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');
  String get description {
    final type = status & 0xf0;
    if (status < 0xf0) {
      final note =
          '${const ['C', 'C♯', 'D', 'D♯', 'E', 'F', 'F♯', 'G', 'G♯', 'A', 'A♯', 'B'][data1 % 12]}${data1 ~/ 12 - 2}';
      return switch (type) {
        0x80 => 'Note Off $note · $data2',
        0x90 => data2 == 0 ? 'Note Off $note · 0' : 'Note On $note · $data2',
        0xa0 => 'Poly Pressure $note · $data2',
        0xb0 => 'CC $data1 · $data2',
        0xc0 => 'Program ${data1 + 1}',
        0xd0 => 'Channel Pressure $data1',
        0xe0 => 'Pitch Bend ${(data1 | (data2 << 7)) - 8192}',
        _ => 'MIDI',
      };
    }
    return switch (status) {
      0xf8 => 'Clock',
      0xfa => 'Start',
      0xfb => 'Continue',
      0xfc => 'Stop',
      0xfe => 'Active Sensing',
      0xff => 'Reset',
      0xf1 => 'Timecode $data1',
      0xf2 => 'Song Position ${data1 | (data2 << 7)}',
      0xf3 => 'Song Select $data1',
      0xf6 => 'Tune Request',
      _ => 'System',
    };
  }
}

class MidiMonitorBatch {
  (int, int)? hid;
  int? hidMate;
  MidiMonitorBatch.fromMap(Map<int, Object> m, {bool allowHid = false}) {
    if (allowHid && (m.length == 2 || (m.length == 3 && m[2] is int)) && m[0] is int && m[1] is int) {
      hid = (m[0] as int, m[1] as int);
      hidMate = m[2] as int?;
      cursor = latest = lost = 0;
      events = const [];
      return;
    }
    final count = m[3];
    if (count is! int || count < 0 || count > 6 || m.length != 4 + count * 2) {
      throw const ProtocolException('monitor_schema');
    }
    for (var i = 0; i < m.length; i++) {
      final value = m[i];
      if (value is! int || value < 0) throw const ProtocolException('monitor_schema');
    }
    cursor = m[0] as int;
    latest = m[1] as int;
    lost = m[2] as int;
    events = List.generate(
      count,
      (i) => MidiMonitorEvent(m[4 + 2 * i] as int, m[5 + 2 * i] as int),
    );
    if (events.any(
      (e) => (e.packed >> 27) != 0 || e.length > 2 || e.status < 0x80,
    )) {
      throw const ProtocolException('monitor_schema');
    }
  }
  late final int cursor, latest, lost;
  late final List<MidiMonitorEvent> events;
}
