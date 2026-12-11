import 'dart:async';
import 'dart:typed_data';

import 'package:fmlink_sdk/fmlink_protocol.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:test/test.dart';

class TestTransport implements ControlTransport {
  final events = StreamController<void>.broadcast(sync: true);
  final opened = Completer<void>();
  int exchanges = 0;
  int closes = 0;
  Map<int, Object>? cvRequest;
  bool mismatchedReply = false;
  bool silent = false;

  @override
  Stream<void> get disconnected => events.stream;

  @override
  Future<void> connect() => opened.future;

  @override
  Future<Uint8List> exchange(Uint8List request) async {
    exchanges++;
    if (silent) throw TimeoutException('reply lost');
    final frame = decodeFrame(request);
    final isCvStream = frame.command == ControlCommand.cvStream;
    if (isCvStream) cvRequest = decodeCbor(frame.payload);
    return encodeFrame(
      ControlFrame(
        2,
        frame.command,
        0,
        frame.requestId + (mismatchedReply ? 1 : 0),
        encodeCbor(
          isCvStream
              ? {0: 7, 1: 62, 2: 10}
              : {0: 'FM Link', 1: 'test', 2: '1.0.0', 3: 42},
        ),
      ),
    );
  }

  @override
  Future<void> close() async {
    closes++;
    events.add(null);
  }
}

void main() {
  test('CV write preserves signed millivolts and frame order', () async {
    final transport = TestTransport()..opened.complete();
    final session = DeviceSession(transport);
    addTearDown(transport.events.close);
    addTearDown(session.close);
    await session.connectAndIdentify();
    await session.writeCvStream(
      7,
      [
        [-5000, 0, 5000],
        [-1, 1, 256],
      ],
      startUs: 50,
      intervalUs: 1000,
    );
    expect(transport.cvRequest, {
      0: 2,
      1: 7,
      2: 42,
      3: 50,
      4: 1000,
      5: 'ec7800001388ffff00010100',
    });
    for (final frames in <List<List<int>>>[
      [],
      [[]],
      [
        [1],
        [1, 2],
      ],
      [
        [-5001],
      ],
      [
        [5001],
      ],
    ]) {
      await expectLater(
        session.writeCvStream(7, frames),
        throwsA(
          isA<ProtocolException>().having(
            (error) => error.code,
            'code',
            'cv_stream_samples',
          ),
        ),
      );
    }
    expect(transport.exchanges, 2);
  });

  test('commands wait for the host to finish opening the transport', () async {
    final transport = TestTransport();
    final session = DeviceSession(transport);
    addTearDown(transport.events.close);
    final identified = session.connectAndIdentify();
    await expectLater(session.getDeviceInfo(), throwsStateError);
    await expectLater(session.connect(), throwsStateError);
    expect(transport.exchanges, 0);

    transport.opened.complete();
    expect((await identified).sessionId, 42);
    transport.events.add(null);
    await expectLater(session.getDeviceInfo(), throwsStateError);
    expect(transport.exchanges, 1);
    await session.close();
  });

  test(
    'a completed old open cannot close a newer session generation',
    () async {
      final transport = TestTransport();
      final session = DeviceSession(transport);
      addTearDown(transport.events.close);
      final oldOpen = expectLater(session.connect(), throwsStateError);
      await Future.wait([session.close(), session.close()]);
      final identified = session.connectAndIdentify();
      transport.opened.complete();
      await oldOpen;
      expect((await identified).sessionId, 42);
      expect(transport.closes, 1);
      await session.close();
    },
  );

  for (final silent in [false, true]) {
    test('handshake failure closes without replay (timeout=$silent)', () async {
      final transport = TestTransport()
        ..mismatchedReply = !silent
        ..silent = silent;
      addTearDown(transport.events.close);
      transport.opened.complete();
      final session = DeviceSession(transport);
      await expectLater(
        session.connectAndIdentify(),
        throwsA(silent ? isA<TimeoutException>() : isA<ProtocolException>()),
      );
      expect(transport.exchanges, 1);
      expect(transport.closes, 1);
    });
  }
}
