import '../protocol/control_codec.dart';

void validateFields(Map<int, Object> map, List<Type> types) {
  if (map.length != types.length) throw const ProtocolException('schema');
  for (var k = 0; k < types.length; k++) {
    final v = map[k];
    if ((types[k] == int && v is! int) ||
        (types[k] == bool && v is! bool) ||
        (types[k] == String && v is! String)) {
      throw const ProtocolException('schema');
    }
  }
}

class DeviceInfo {
  DeviceInfo.fromMap(Map<int, Object> m) {
    validateFields(m, [String, String, String, int]);
    model = m[0] as String;
    hardwareRevision = m[1] as String;
    firmwareVersion = m[2] as String;
    sessionId = m[3] as int;
    if (sessionId <= 0) throw const ProtocolException('schema');
  }
  late final String model, hardwareRevision, firmwareVersion;
  late final int sessionId;

  late final bool supportsPolyAftertouchVoices = _supportsFirmwarePatch(46);
  late final bool supportsCvClock = _supportsFirmwarePatch(48);

  bool _supportsFirmwarePatch(int minimum) =>
      switch (firmwareVersion.split('.').map(int.tryParse).toList()) {
        [final int major, final int minor, final int patch] =>
          major > 0 || minor > 2 || (minor == 2 && patch >= minimum),
        _ => false,
      };
}

class DeviceCapabilities {
  DeviceCapabilities.fromMap(Map<int, Object> m) {
    validateFields(m, [bool, bool, bool, bool, int, int, int, int, int, int]);
    bleMidi = m[0] as bool;
    usbMidi = m[1] as bool;
    cvOutput = m[2] as bool;
    moduleAutoDetect = m[3] as bool;
    configuredModules = m[4] as int;
    outputChannels = m[5] as int;
    channelsPerDac = m[6] as int;
    minCvMv = m[7] as int;
    maxCvMv = m[8] as int;
    maxPayloadBytes = m[9] as int;
    if ([
          configuredModules,
          outputChannels,
          channelsPerDac,
          maxCvMv,
        ].any((v) => v < 0) ||
        minCvMv > maxCvMv ||
        maxPayloadBytes < 1 ||
        maxPayloadBytes > maxPayload) {
      throw const ProtocolException('schema');
    }
  }
  late final bool bleMidi, usbMidi, cvOutput, moduleAutoDetect;
  late final int configuredModules,
      outputChannels,
      channelsPerDac,
      minCvMv,
      maxCvMv,
      maxPayloadBytes;
}

const clockOutputRatios = [-8, -7, -6, -5, -4, -3, -2, 1, 2, 3, 4, 5, 6, 7, 8];

class ConfigSnapshot {
  ConfigSnapshot.fromMap(Map<int, Object> m) {
    validateFields(m, [
      int,
      int,
      bool,
      bool,
      bool,
      int,
      bool,
      if (m[0] case int version when version >= 2) int,
      if (m[0] case int version when version >= 3) int,
      if (m[0] case int version when version >= 4) ...[int, int, bool],
      if (m[0] case int version when version >= 5) int,
      if (m[0] case int version when version >= 8) int,
      if (m[0] case int version when version >= 9) bool,
      if (m[0] case int version when version >= 10) int,
    ]);
    schemaVersion = m[0] as int;
    revision = m[1] as int;
    storageReady = m[3] as bool;
    savedValid = m[4] as bool;
    savedRevision = m[5] as int;
    dirty = m[6] as bool;
    midiInput = schemaVersion >= 4
        ? ((m[9] as int) < 3 ? m[9] as int : 2)
        : schemaVersion >= 2
        ? m[7] as int
        : 2;
    midiInputs = schemaVersion >= 4 ? m[7] as int : 1 << midiInput;
    clockSource = schemaVersion >= 4 ? m[9] as int : midiInput;
    outputs = schemaVersion >= 4 ? m[10] as int : 12;
    midiClockOut = schemaVersion >= 4 ? m[11] as bool : true;
    usbRole = schemaVersion >= 5 ? m[12] as int : 1;
    bleBufferMs = schemaVersion >= 3 ? m[8] as int : 0;
    linkSnap = schemaVersion < 9 || m[14] as bool;
    clockRatio = schemaVersion >= 8 ? m[13] as int : 1;
    internalBpm = schemaVersion >= 10 ? m[15] as int : 120;
    if (internalBpm < 20 || internalBpm > 300 || (schemaVersion < 1 || schemaVersion > 10) ||
        !clockOutputRatios.contains(clockRatio) ||
        usbRole < 1 ||
        usbRole > (schemaVersion >= 6 ? 3 : 2) ||
        midiInputs < 0 ||
        midiInputs > 7 ||
        clockSource < 0 ||
        clockSource > (schemaVersion >= 10 ? 5 : schemaVersion >= 7 ? 4 : 3) ||
        outputs < 0 ||
        (outputs & ~14) != 0 ||
        bleBufferMs < 0 ||
        bleBufferMs > 250 ||
        midiInput < 0 ||
        midiInput > 2 ||
        revision < 0 ||
        savedRevision < 0) {
      throw const ProtocolException('schema');
    }
  }
  late final int schemaVersion, revision, savedRevision, midiInput, bleBufferMs;
  late final int midiInputs, clockSource, outputs, usbRole, clockRatio, internalBpm;
  late final bool midiClockOut, linkSnap;
  late final bool storageReady, savedValid, dirty;
}

enum BleMidiStatus {
  idle,
  discoverable,
  connected;

  static BleMidiStatus fromMap(Map<int, Object> map) {
    validateFields(map, [int]);
    final state = map[0] as int;
    if (state < 0 || state >= values.length) {
      throw const ProtocolException('BLE MIDI status');
    }
    return values[state];
  }
}

class UsbStatus {
  int portCount = 0;
  UsbStatus.fromMap(Map<int, Object> m) {
    validateFields(m, [
      int,
      bool,
      bool,
      bool,
      int,
      int,
      int,
      int,
      int,
      int,
      int,
      String,
      if (m.containsKey(12)) int,
    ]);
    role = m[0] as int;
    policy = m[12] as int? ?? role;
    if (role < 0 || role > 2 || policy < 1 || policy > 3) {
      throw const ProtocolException('schema');
    }
    host = role == 2;
    enabled = m[1] as bool;
    mounted = m[2] as bool;
    vbus = m[3] as bool;
    vid = m[4] as int;
    pid = m[5] as int;
    port = m[6] as int;
    cable = m[7] as int;
    received = m[8] as int;
    dropped = m[9] as int;
    errors = m[10] as int;
    product = m[11] as String;
  }
  late final bool host, enabled, mounted, vbus;
  late final int role, policy, vid, pid, port, cable, received, dropped, errors;
  String get roleLabel => role == 2
      ? 'Host'
      : role == 1
      ? 'Device'
      : 'Waiting for role negotiation';
  late final String product;
}

class LinkStatus {
  LinkStatus.fromMap(Map<int, Object> map) {
    validateFields(map, [bool, bool, int, int]);
    wifiOnline = map[0] as bool;
    enabled = map[1] as bool;
    peers = map[2] as int;
    tempoMillibpm = map[3] as int;
  }

  late final bool wifiOnline, enabled;
  late final int peers, tempoMillibpm;
}

class WifiNetwork {
  const WifiNetwork(this.ssid, this.rssi, this.secured);
  final String ssid;
  final int rssi;
  final bool secured;
}
