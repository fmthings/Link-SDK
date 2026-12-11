import '../protocol/control_codec.dart';
import 'device.dart' show clockOutputRatios, validateFields;
import 'midi_monitor.dart';

enum CvEvent {
  unassigned,
  notePitch,
  controlChange,
  velocity,
  pitchBend,
  noteGate,
  channelAftertouch,
  polyAftertouch,
  start,
  stop,
  hidStick,
  hidTrigger,
  hidButton,
  clock;

  bool get isHid => index >= hidStick.index && index <= hidButton.index;

  static const menuOrder = [
    noteGate,
    notePitch,
    velocity,
    pitchBend,
    channelAftertouch,
    polyAftertouch,
    controlChange,
    clock,
    start,
    stop,
  ];

  bool get supportsVoices =>
      this == notePitch || this == noteGate || this == velocity ||
      this == polyAftertouch;
  bool get followsClock => this == start || this == stop || this == clock;
  bool get usesChannel => !followsClock && !isHid;
  bool get hasParameter =>
      this == notePitch || this == controlChange;
  bool get supportsSmooth =>
      this == pitchBend ||
      this == channelAftertouch ||
      this == polyAftertouch ||
      this == controlChange;
  bool get supportsVoltageRange =>
      supportsSmooth || this == notePitch || this == velocity;
  CvVoltageRange get defaultVoltageRange =>
      (min: this == notePitch || this == pitchBend ? -50 : 0, max: 50);
}

// Endpoints are in tenths of a volt.
typedef CvVoltageRange = ({int min, int max});

enum CvSmooth {
  off(0),
  ms5(5),
  ms15(15),
  ms30(30),
  ms60(60),
  ms120(120);

  const CvSmooth(this.milliseconds);
  final int milliseconds;
}

enum CvAllocation {
  standard('Standard'),
  lowest('Lowest First'),
  highest('Highest First');

  const CvAllocation(this.label);
  final String label;
}

class CvAssignment {
  const CvAssignment(
    this.event,
    this.sources,
    this.midiChannel,
    this.parameter, {
    this.smooth = CvSmooth.off,
    this.voltageRange,
    this.hidBinding = 0,
    this.hidDevice = 0,
    this.voice = 0,
    this.allocation = CvAllocation.standard,
  });

  static const outputCount = 8;
  static const voiceCount = 8;
  static const none = CvAssignment(CvEvent.unassigned, 0, 0, 0);
  static const defaultPitch = CvAssignment(CvEvent.notePitch, 7, 0, 60);

  static List<CvAssignment>? learn(
    MidiMonitorEvent event, {
    required int clockSource,
  }) {
    if (event.output) return null;
    if (event.length == 0) {
      // Link transport is recorded as Internal. A physical Clock IN
      // pulse stream has no transport commands to learn.
      final clockPort = switch (clockSource) {
        0 || 1 || 2 => clockSource,
        4 => 3,
        _ => null,
      };
      if (event.port != clockPort) return null;
      return switch (event.status) {
        0xfa => [const CvAssignment(CvEvent.start, 7, 0, 0)],
        0xfc => [const CvAssignment(CvEvent.stop, 7, 0, 0)],
        _ => null,
      };
    }
    if (event.port >= 3) return null;
    final source = 1 << event.port;
    final channel = event.channel;
    if (channel == null) return null;
    if (event.length == 1 && (event.status & 0xf0) == 0xd0) {
      return [CvAssignment(CvEvent.channelAftertouch, source, channel, 0)];
    }
    if (event.length != 2) return null;
    return switch (event.status & 0xf0) {
      0x90 when event.data2 != 0 => learnNotes(
        source,
        channel,
        1,
        withVoices: false,
      ),
      0xb0 when event.data1 < 120 => [
        CvAssignment(CvEvent.controlChange, source, channel, event.data1),
      ],
      0xe0 => [CvAssignment(CvEvent.pitchBend, source, channel, 0)],
      0xa0 => [
        CvAssignment(CvEvent.polyAftertouch, source, channel, 0, voice: 1),
      ],
      _ => null,
    };
  }

  static List<CvAssignment> learnNotes(
    int source,
    int channel,
    int polyphony, {
    required bool withVoices,
  }) => [
    for (var i = 1; i <= polyphony; i++) ...[
      CvAssignment(
        CvEvent.notePitch,
        source,
        channel,
        defaultPitch.parameter,
        voice: withVoices ? i : 0,
      ),
      CvAssignment(
        CvEvent.noteGate,
        source,
        channel,
        0,
        voice: withVoices ? i : 0,
      ),
    ],
  ];

  final CvEvent event;
  final int hidBinding, hidDevice;
  final int sources, midiChannel, parameter;
  int get clockRatio => parameter - 8;
  final CvSmooth smooth;
  final CvVoltageRange? voltageRange;
  final int voice;
  final CvAllocation allocation;

  static int preferredSource(int enabled) => switch (enabled & 7) {
    final mask when mask & 2 != 0 => 2,
    final mask when mask & 4 != 0 => 4,
    final mask => mask & 1,
  };

  bool canUseSource(int enabled) =>
      event == CvEvent.unassigned ||
      event.isHid ||
      event.followsClock ||
      (sources & enabled != 0 && sources & (sources - 1) == 0);

  int get voltageRangeWord {
    final range = voltageRange;
    if (range == null) return 0;
    if (!event.supportsVoltageRange ||
        range.min < -50 ||
        range.max > 50 ||
        range.min > range.max) {
      throw const ProtocolException('cv voltage range');
    }
    return 1 + ((range.min + 50) << 7) + range.max + 50;
  }

  int get detailWord => event.isHid ? hidDevice : voltageRangeWord;

  int get word {
    if (event.isHid) {
      if (hidBinding < 0 || hidBinding > 0xffffffff ||
          hidBinding >> 28 != 8 + event.index - CvEvent.hidStick.index ||
          hidBinding & 255 == 0 || hidDevice <= 0 || hidDevice > 0xffffffff ||
          sources != 0 || midiChannel != 0 || parameter != 0 || voice != 0 ||
          allocation != CvAllocation.standard || smooth != CvSmooth.off || voltageRange != null) {
        throw const ProtocolException('HID binding');
      }
      return hidBinding;
    }
    if (sources < 0 ||
        sources > 7 ||
        midiChannel < 0 ||
        midiChannel > 16 ||
        parameter < 0 ||
        parameter > 127 ||
        voice < 0 ||
        voice > voiceCount ||
        (event == CvEvent.polyAftertouch && voice == 0)) {
      throw const ProtocolException('cv assignment');
    }
    final packed =
        (event.index & 7) |
        (sources << 3) |
        (midiChannel << 6) |
        (parameter << 11) |
        ((event.index & 8) << 15) |
        (smooth.index << 19) |
        (voice << 22) |
        (allocation.index << 26);
    CvAssignment.fromWord(packed);
    return packed;
  }

  factory CvAssignment.fromWord(int word, {int voltageRangeWord = 0}) {
    if (word >> 31 == 1) {
      final kind = (word >> 28) - 8;
      if (kind > 2) throw const ProtocolException('HID kind');
      final assignment = CvAssignment(CvEvent.values[CvEvent.hidStick.index + kind],
          0, 0, 0, hidBinding: word, hidDevice: voltageRangeWord);
      assignment.word;
      return assignment;
    }
    final mode = (word & 7) | ((word >> 15) & 8);
    final sources = (word >> 3) & 7;
    final channel = (word >> 6) & 31;
    final parameter = (word >> 11) & 127;
    final smooth = (word >> 19) & 7;
    final voice = (word >> 22) & 15;
    final allocation = (word >> 26) & 3;
    if (word < 0 ||
        word >> 28 != 0 ||
        voice > voiceCount ||
        allocation >= CvAllocation.values.length ||
        (voice == 0 && allocation != 0) ||
        mode >= CvEvent.values.length ||
        CvEvent.values[mode].isHid ||
        smooth >= CvSmooth.values.length) {
      throw const ProtocolException('cv assignment');
    }
    final event = CvEvent.values[mode];
    // Import older presets and snapshots without retaining the fixed-note map.
    final legacyPressure = event == CvEvent.polyAftertouch && voice == 0;
    if ((event == CvEvent.unassigned
            ? word != 0
            : sources == 0 || channel > 16) ||
        (!event.usesChannel && channel != 0) ||
        (!event.hasParameter && event != CvEvent.clock && parameter != 0 && !legacyPressure) ||
        (event == CvEvent.clock &&
            (sources != 7 || !clockOutputRatios.contains(parameter - 8))) ||
        (!event.supportsSmooth && smooth != 0) ||
        (voice != 0 &&
            (!event.supportsVoices || sources & (sources - 1) != 0))) {
      throw const ProtocolException('cv assignment');
    }
    final encoded = voltageRangeWord - 1;
    final assignment = CvAssignment(
      event,
      legacyPressure ? preferredSource(sources) : sources,
      channel,
      legacyPressure ? 0 : parameter,
      smooth: CvSmooth.values[smooth],
      voice: legacyPressure ? 1 : voice,
      allocation: CvAllocation.values[allocation],
      voltageRange: voltageRangeWord == 0
          ? null
          : (min: (encoded >> 7) - 50, max: (encoded & 127) - 50),
    );
    if (assignment.voltageRangeWord != voltageRangeWord) {
      throw const ProtocolException('cv voltage range');
    }
    return assignment;
  }

  static List<CvAssignment> decode(
    Map<int, Object> body, {
    bool withVoltage = false,
  }) {
    validateFields(
      body,
      List.filled(withVoltage ? 2 * outputCount : outputCount, int),
    );
    return List.generate(
      outputCount,
      (index) => CvAssignment.fromWord(
        body[index] as int,
        voltageRangeWord: withVoltage ? body[index + outputCount] as int : 0,
      ),
      growable: false,
    );
  }
}
