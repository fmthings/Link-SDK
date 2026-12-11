import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:fmlink_sdk/fmlink_protocol.dart';

Uint8List unhex(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
]);
Matcher errorCode(String code) =>
    isA<ProtocolException>().having((e) => e.code, 'code', code);
void main() {
  final vectors = jsonDecode(
    File('../protocol/test_vectors/control_v1.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  test('CRC check value', () {
    expect(crc32(utf8.encode('123456789')), 0xcbf43926);
  });
  for (final row in vectors['requests'] as List) {
    test('shared frame ${row['name']}', () {
      for (final key in ['request_hex', 'response_hex']) {
        final bytes = unhex(row[key] as String);
        final f = decodeFrame(bytes);
        expect(encodeFrame(f), bytes);
        if (key == 'response_hex') {
          expect(encodeCbor(decodeCbor(f.payload)), f.payload);
        }
      }
    });
  }
  for (final row in vectors['invalid_frames'] as List) {
    test('shared invalid frame ${row['name']}', () {
      expect(
        () => decodeFrame(unhex(row['frame_hex'] as String)),
        throwsA(errorCode(row['error'] as String)),
      );
    });
  }
  for (final row in vectors['cbor_valid'] as List) {
    test('shared valid CBOR ${row['name']}', () {
      final bytes = unhex(row['hex'] as String);
      expect(encodeCbor(decodeCbor(bytes)), bytes);
    });
  }
  for (final row in vectors['cbor_invalid'] as List) {
    test('shared invalid CBOR ${row['name']}', () {
      expect(
        () => decodeCbor(unhex(row['hex'] as String)),
        throwsA(errorCode('cbor')),
      );
    });
  }
  test('unpaired surrogate encoding rejected', () {
    expect(
      () => encodeCbor({0: String.fromCharCode(0xd800)}),
      throwsA(errorCode('cbor')),
    );
  });
  final ble = jsonDecode(
    File('../protocol/test_vectors/ble_control_v1.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  for (final row in ble['cases'] as List) {
    test('shared BLE ${row['name']}', () {
      final assembler = FragmentAssembler();
      final steps = row['steps'] as List;
      if (row.containsKey('pdu')) {
        expect(
          fragmentFrame(
            unhex(row['frame_hex'] as String),
            ble['message_id'] as int,
            row['pdu'] as int,
          ).toList(),
          steps.map((s) => unhex(s['fragment_hex'] as String)).toList(),
        );
      }
      var clockUs = 0;
      for (final step in steps) {
        if (step['wait'] == true) {
          clockUs += 2300000;
          continue;
        }
        final expected = step['result'] as String,
            bytes = unhex(step['fragment_hex'] as String);
        final now = (step['now_us'] as int?) ?? clockUs;
        if (expected == 'more') {
          expect(assembler.push(bytes, now), isNull);
        } else if (expected == 'complete') {
          expect(assembler.push(bytes, now), unhex(row['frame_hex'] as String));
        } else {
          expect(
            () => assembler.push(bytes, now),
            throwsA(errorCode(expected)),
          );
        }
      }
    });
  }
  test('BLE tiny PDU and final offsets', () {
    final bytes = encodeFrame(ControlFrame(1, 3, 0, 1, encodeCbor({})));
    for (final pdu in [7, 20, 282, 517]) {
      final assembler = FragmentAssembler();
      Uint8List? result;
      for (final part in fragmentFrame(bytes, 1, pdu)) {
        result = assembler.push(part, 0);
      }
      expect(result, bytes);
    }
  });

  test('a completed BLE frame remains independent of the next message', () {
    final first = encodeFrame(
      ControlFrame(1, 3, 0, 1, encodeCbor({0: 'first'})),
    );
    final second = encodeFrame(
      ControlFrame(1, 3, 0, 2, encodeCbor({0: 'second'})),
    );
    final assembler = FragmentAssembler();
    final saved = assembler.push(fragmentFrame(first, 1, maxFrame + 6).single);
    expect(
      assembler.push(fragmentFrame(second, 2, maxFrame + 6).single),
      second,
    );
    expect(saved, first);
  });
}
