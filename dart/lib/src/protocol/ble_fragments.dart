import 'dart:typed_data';

import 'control_codec.dart';

const controlServiceUuid = 'a5e2a226-fe1a-4b03-aaec-2b6ce886e2f5';
const wifiSecurityUuid = 'a5e2a226-fe1a-4b03-aaec-2b6c00000004';
const controlRxUuid = 'a5e2a226-fe1a-4b03-aaec-2b6c00000002';
const controlTxUuid = 'a5e2a226-fe1a-4b03-aaec-2b6c00000003';
Iterable<Uint8List> fragmentFrame(
  Uint8List frame,
  int id, [
  int pdu = 20,
]) sync* {
  if (frame.isEmpty ||
      frame.length > maxFrame ||
      id < 1 ||
      id > 65535 ||
      pdu <= 6) {
    throw const ProtocolException('fragment');
  }
  if (pdu > 282) pdu = 282;
  for (var offset = 0; offset < frame.length; offset += pdu - 6) {
    final end = (offset + pdu - 6).clamp(0, frame.length);
    final bytes = Uint8List(6 + end - offset);
    bytes[0] = 1;
    bytes[1] = (offset == 0 ? 1 : 0) | (end == frame.length ? 2 : 0);
    final d = ByteData.sublistView(bytes);
    d.setUint16(2, id, Endian.little);
    d.setUint16(4, offset, Endian.little);
    bytes.setRange(6, bytes.length, frame, offset);
    yield bytes;
  }
}

class FragmentAssembler {
  final _clock = Stopwatch()..start();
  final _data = Uint8List(maxFrame);
  int _length = 0;
  int? messageId;
  int _lastUs = 0;
  bool _active = false;
  void reset() {
    _length = 0;
    messageId = null;
    _lastUs = 0;
    _active = false;
  }

  bool expire(int nowUs) {
    if (_active && nowUs - _lastUs >= 2000000) {
      reset();
      return true;
    }
    return false;
  }

  Uint8List? push(Uint8List bytes, [int? nowUs]) {
    final now = nowUs ?? _clock.elapsedMicroseconds;
    final expired = expire(now);
    Never fail() =>
        throw ProtocolException(expired ? 'fragment_timeout' : 'fragment');
    try {
      if (bytes.length <= 6 ||
          bytes.length > 282 ||
          bytes[0] != 1 ||
          (bytes[1] & ~3) != 0) {
        fail();
      }
      final d = ByteData.sublistView(bytes), flags = bytes[1];
      final id = d.getUint16(2, Endian.little),
          offset = d.getUint16(4, Endian.little);
      if (id == 0) fail();
      if ((flags & 1) != 0) {
        reset();
        if (offset != 0) fail();
        _active = true;
        messageId = id;
      } else if (!_active) {
        fail();
      }
      final end = _length + bytes.length - 6;
      if (id != messageId || offset != _length || end > maxFrame) {
        fail();
      }
      _data.setRange(_length, end, bytes, 6);
      _length = end;
      _lastUs = now;
      int? expected;
      if (_length >= 16) {
        final length = _data[12] | (_data[13] << 8);
        if (_data[0] != 0x46 ||
            _data[1] != 0x4c ||
            _data[14] != 16 ||
            length > maxPayload) {
          fail();
        }
        expected = 20 + length;
        if (_length > expected) fail();
      }
      if ((flags & 2) != 0) {
        if (_length != expected) fail();
        _active = false;
        return _data.sublist(0, _length);
      }
      if (_length == expected) fail();
      return null;
    } on ProtocolException {
      reset();
      rethrow;
    }
  }
}
