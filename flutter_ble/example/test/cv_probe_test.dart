import 'dart:async';
import 'dart:typed_data';

import 'package:link_ble_example/cv_probe.dart';
import 'package:fmlink_sdk/fmlink_protocol.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:flutter_test/flutter_test.dart';

class ProbeTransport implements ControlTransport {
  final events = StreamController<void>.broadcast();
  final commands = <int>[];
  final ids = <int>[];
  final bool loseClaimReply;
  ProbeTransport({this.loseClaimReply = false});
  int lease = 0;
  bool closed = false;
  @override
  Stream<void> get disconnected => events.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<Uint8List> exchange(Uint8List request) async {
    final frame = decodeFrame(request);
    ids.add(frame.requestId);
    final requestBody = decodeCbor(frame.payload);
    final int action = (requestBody[0] as int?) ?? -1;
    commands.add(action);
    const clock = 0xfffffff0;
    Map<int, Object> body = {0: lease, 1: 64, 2: clock};
    if (frame.command == 1) {
      body = {0: 'FM Link', 1: 'test', 2: '1.0.0', 3: 42};
    } else {
      expect(frame.command, 24);
      if (action != 0) expect(requestBody[2], 42);
      switch (action) {
        case 0:
          body.addAll({for (var key = 3; key <= 15; key++) key: 0, 10: false});
        case 1:
          expect(requestBody[1], 1);
          body[0] = lease = 7;
          if (loseClaimReply) throw TimeoutException('claim reply lost');
        case 2:
          expect(lease, 7);
          expect(requestBody[1], lease);
          expect(requestBody[3], 249984);
          expect(requestBody[4], 50000);
          expect(requestBody[5], '03e80000');
        case 3:
          expect(requestBody[1], lease);
          body[0] = lease = 0;
      }
    }
    return encodeFrame(
      ControlFrame(2, frame.command, 0, frame.requestId, encodeCbor(body)),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('public API sends first CV frame and releases its lease', () async {
    final transport = ProbeTransport();
    addTearDown(transport.events.close);
    final session = DeviceSession(transport);
    await session.connectAndIdentify();
    await sendCv1Probe(session);
    await session.close();
    expect(transport.commands, [-1, 0, 1, 2, 3, 0]);
    expect(transport.ids, [1, 2, 3, 4, 5, 6]);
    expect(transport.lease, 0);
    expect(transport.closed, true);
  });

  test('accepted claim with lost reply is released without replay', () async {
    final transport = ProbeTransport(loseClaimReply: true);
    addTearDown(transport.events.close);
    final session = DeviceSession(transport);
    await session.connectAndIdentify();
    await expectLater(sendCv1Probe(session), throwsA(isA<TimeoutException>()));
    await session.close();
    expect(transport.commands, [-1, 0, 1, 0, 3]);
    expect(transport.lease, 0);
    expect(transport.closed, true);
  });
}
