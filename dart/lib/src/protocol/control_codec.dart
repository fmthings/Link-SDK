import 'dart:convert';
import 'dart:typed_data';

const maxPayload = 256;
const maxFrame = 276;

abstract final class ControlCommand {
  static const getDeviceInfo = 1;
  static const getCapabilities = 2;
  static const getConfig = 3;
  static const setConfig = 4;
  static const saveConfig = 5;
  static const getMidiMonitor = 6;
  static const getUsbStatus = 7;
  static const reboot = 8;
  static const getLinkStatus = 9;
  static const startWifiScan = 10;
  static const getWifiScan = 11;
  static const setWifi = 12;
  static const getMidiActivity = 13;
  static const getCvAssignments = 15;
  static const setCvAssignment = 16;
  static const getOutputActivity = 17;
  static const getCvVoltageAssignments = 18;
  static const setCvVoltageAssignment = 19;
  static const cvCalibration = 20;
  static const getCvVoiceAssignments = 21;
  static const setCvVoiceAssignment = 22;
  static const getBleMidiStatus = 23;
  static const getStatusSnapshot = 28;
  static const usbMidiPort = 29;
  static const padLearn = 30, getCvHidAssignments = 31, setCvHidAssignment = 32, setCvStickPair = 33;
  static const cvStream = 24;
  static const startOta = 25, getOtaStatus = 26, usbFirmware = 27;
}

class ProtocolException implements Exception {
  const ProtocolException(this.code);
  final String code;
  @override
  String toString() => 'ProtocolException: $code';
}

Never _fail(String code) => throw ProtocolException(code);

class ControlFrame {
  const ControlFrame(
    this.kind,
    this.command,
    this.status,
    this.requestId,
    this.payload,
  );
  final int kind, command, status, requestId;
  final Uint8List payload;
}

final _crcTable = Uint32List.fromList(List.generate(256, (value) {
  for (var bit = 0; bit < 8; bit++) {
    value = (value >> 1) ^ (value.isOdd ? 0xedb88320 : 0);
  }
  return value;
}));

int crc32(List<int> bytes) => _crc32(bytes, bytes.length);

int _crc32(List<int> bytes, int end) {
  var crc = 0xffffffff;
  for (var i = 0; i < end; i++) {
    crc ^= bytes[i];
    crc = (crc >> 8) ^ _crcTable[crc & 0xff];
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

void _validateHeader(int kind, int command, int status, int requestId) {
  if (kind != 1 && kind != 2) _fail('kind');
  if (command < 0 ||
      command > 255 ||
      requestId < 1 ||
      requestId > 0xffffffff ||
      status < 0 ||
      status > 8 ||
      (kind == 1 && status != 0)) {
    _fail('header');
  }
}

int _frameCrc(Uint8List bytes) => _crc32(bytes, bytes.length - 4);

Uint8List encodeFrame(ControlFrame f) {
  _validateHeader(f.kind, f.command, f.status, f.requestId);
  if (f.payload.length > maxPayload) _fail('length');
  final result = Uint8List(20 + f.payload.length);
  result.setAll(0, [0x46, 0x4c, 1, 0, f.kind, f.command, f.status, 0]);
  final data = ByteData.sublistView(result);
  data.setUint32(8, f.requestId, Endian.little);
  data.setUint16(12, f.payload.length, Endian.little);
  result[14] = 16;
  result.setAll(16, f.payload);
  data.setUint32(result.length - 4, _frameCrc(result), Endian.little);
  return result;
}

ControlFrame decodeFrame(Uint8List bytes) {
  if (bytes.length < 20) _fail('truncated');
  if (bytes.length > maxFrame) _fail('length');
  final d = ByteData.sublistView(bytes);
  if (bytes[0] != 0x46 ||
      bytes[1] != 0x4c ||
      bytes[7] != 0 ||
      bytes[14] != 16 ||
      bytes[15] != 0) {
    _fail('header');
  }
  if (bytes[2] != 1 || bytes[3] != 0) _fail('version');
  final length = d.getUint16(12, Endian.little);
  final kind = bytes[4], command = bytes[5], status = bytes[6];
  final requestId = d.getUint32(8, Endian.little);
  _validateHeader(kind, command, status, requestId);
  if (length > maxPayload) _fail('length');
  if (bytes.length < length + 20) _fail('truncated');
  if (bytes.length != length + 20) _fail('length');
  if (_frameCrc(bytes) != d.getUint32(bytes.length - 4, Endian.little)) {
    _fail('crc');
  }
  return ControlFrame(
    kind,
    command,
    status,
    requestId,
    bytes.sublist(16, bytes.length - 4),
  );
}

Uint8List encodeCbor(Map<int, Object> values) {
  if (values.length > 16) _fail('cbor');
  final bytes = <int>[];
  void arg(int major, int value) {
    if (value < 0 || value > 0xffffffff) _fail('cbor');
    if (value < 24) {
      bytes.add((major << 5) | value);
      return;
    }
    final size = value <= 255
        ? 1
        : value <= 65535
        ? 2
        : 4;
    bytes.add(
      (major << 5) |
          (size == 1
              ? 24
              : size == 2
              ? 25
              : 26),
    );
    for (var i = size - 1; i >= 0; i--) {
      bytes.add((value >> (8 * i)) & 255);
    }
  }

  arg(5, values.length);
  for (final key in values.keys.toList()..sort()) {
    arg(0, key);
    final value = values[key];
    if (value is bool) {
      bytes.add(value ? 0xf5 : 0xf4);
    } else if (value is int) {
      if (value < -0x80000000) _fail('cbor');
      arg(value >= 0 ? 0 : 1, value >= 0 ? value : -1 - value);
    } else if (value is String) {
      // Reject unpaired UTF-16 surrogates instead of silently encoding U+FFFD.
      for (var i = 0; i < value.length; i++) {
        final unit = value.codeUnitAt(i);
        if (unit >= 0xd800 && unit <= 0xdbff) {
          if (++i >= value.length ||
              value.codeUnitAt(i) < 0xdc00 ||
              value.codeUnitAt(i) > 0xdfff) {
            _fail('cbor');
          }
        } else if (unit >= 0xdc00 && unit <= 0xdfff) {
          _fail('cbor');
        }
      }
      final text = utf8.encode(value);
      arg(3, text.length);
      bytes.addAll(text);
    } else {
      _fail('cbor');
    }
  }
  if (bytes.length > maxPayload) _fail('cbor');
  return Uint8List.fromList(bytes);
}

Map<int, Object> decodeCbor(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length > maxPayload) _fail('cbor');
  var offset = 0;
  (int, int) read() {
    if (offset >= bytes.length) _fail('cbor');
    final initial = bytes[offset++], extra = initial & 31;
    if (extra < 24) return (initial >> 5, extra);
    final size = switch (extra) {
      24 => 1,
      25 => 2,
      26 => 4,
      _ => 0,
    };
    if (size == 0 || offset + size > bytes.length) _fail('cbor');
    var value = 0;
    for (var i = 0; i < size; i++) {
      value = (value << 8) | bytes[offset++];
    }
    if (value <
        (size == 1
            ? 24
            : size == 2
            ? 256
            : 65536)) {
      _fail('cbor');
    }
    return (initial >> 5, value);
  }

  final (major, count) = read();
  if (major != 5 || count > 16) _fail('cbor');
  final result = <int, Object>{};
  var previous = -1;
  for (var i = 0; i < count; i++) {
    final (keyMajor, key) = read();
    if (keyMajor != 0 || key <= previous) _fail('cbor');
    previous = key;
    final (type, arg) = read();
    Object value;
    if (type == 0) {
      value = arg;
    } else if (type == 1 && arg <= 0x7fffffff) {
      value = -1 - arg;
    } else if (type == 7 && (arg == 20 || arg == 21)) {
      value = arg == 21;
    } else if (type == 3 && offset + arg <= bytes.length) {
      try {
        value = utf8.decoder.convert(bytes, offset, offset + arg);
      } on FormatException {
        _fail('cbor');
      }
      offset += arg;
    } else {
      _fail('cbor');
    }
    result[key] = value;
  }
  if (offset != bytes.length) _fail('cbor');
  return result;
}
