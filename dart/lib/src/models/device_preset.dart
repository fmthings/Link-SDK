import 'cv_assignment.dart';
import 'device.dart';

class DevicePreset {
  DevicePreset(this.name, this.config, this.assignments);

  DevicePreset.fromSettings(
    this.name,
    this.assignments, {
    required int midiInputs,
    required int bleBufferMs,
    required int clockSource,
    required int outputs,
    required bool midiClockOut,
    required int clockRatio,
    int internalBpm = 120,
    bool linkSnap = true,
  }) : config = ConfigSnapshot.fromMap({
         0: 10,
         1: 0,
         2: false,
         3: false,
         4: false,
         5: 0,
         6: false,
         7: midiInputs,
         8: bleBufferMs,
         9: clockSource,
         10: outputs,
         11: midiClockOut,
         12: 1,
         13: clockRatio,
         14: linkSnap,
         15: internalBpm,
       });

  factory DevicePreset.fromJson(Map<String, dynamic> json) {
    final cv = json['cvAssignments'] as List<dynamic>?;
    if (cv != null && cv.length != CvAssignment.outputCount) {
      throw const FormatException('Invalid CV output count');
    }
    return DevicePreset.fromSettings(
      json['name'] as String,
      cv?.map((entry) {
        if (entry case [int word, int range]) {
          return CvAssignment.fromWord(word, voltageRangeWord: range);
        }
        throw const FormatException('Invalid CV assignment');
      }).toList(),
      midiInputs: json['midiInputs'] as int,
      bleBufferMs: json['bleBufferMs'] as int,
      clockSource: json['clockSource'] as int,
      outputs: json['outputs'] as int,
      midiClockOut: json['midiClockOut'] as bool,
      clockRatio: json['clockRatio'] as int,
      internalBpm: json['internalBpm'] as int? ?? 120,
      linkSnap: json['linkSnap'] as bool? ?? true,
    );
  }

  final String name;
  final ConfigSnapshot config;
  final List<CvAssignment>? assignments;

  Map<String, Object?> toJson() => {
    'name': name,
    'midiInputs': config.midiInputs,
    'bleBufferMs': config.bleBufferMs,
    'outputs': config.outputs,
    'clockSource': config.clockSource,
    'clockRatio': config.clockRatio,
    'internalBpm': config.internalBpm,
    'linkSnap': config.linkSnap,
    'midiClockOut': config.midiClockOut,
    'cvAssignments': assignments
        ?.map((a) => [a.word, a.detailWord])
        .toList(),
  };
}
