import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';

class LifeSession implements CvStreamSession {
  LifeSession({this.loseClaim = false});
  final bool loseClaim;
  final events = StreamController<void>.broadcast();
  final firstWrite = Completer<List<List<int>>>();
  final released = Completer<int?>();
  final clock = Stopwatch()..start();
  int lease = 0;
  CvStreamReceipt get receipt =>
      (lease: lease, freeFrames: 64, deviceUs: clock.elapsedMicroseconds);

  @override
  Stream<void> get disconnected => events.stream;

  @override
  Future<CvStreamStatus?> getCvStreamStatus() async => (
    stream: receipt,
    outputMask: lease == 0 ? 0 : 0xff,
    source: 4,
    ratio: 1,
    syncEpoch: 1,
    tickUs: 0,
    periodUs: 250000,
    tick: 1,
    pulses: 0,
    playing: true,
    transport: 0,
    transportRevision: 0,
    transportUs: 0,
    songPosition: 0,
  );

  @override
  Future<CvStreamReceipt> claimCvStream(int outputMask) async {
    expect(outputMask, 0xff);
    lease = 1;
    if (loseClaim) throw TimeoutException('claim reply lost');
    return receipt;
  }

  @override
  Future<CvStreamReceipt> writeCvStream(
    int lease,
    List<List<int>> frames, {
    int startUs = 0,
    int intervalUs = 0,
  }) async {
    expect(lease, this.lease);
    expect(startUs, greaterThan(clock.elapsedMicroseconds));
    expect(intervalUs, greaterThanOrEqualTo(1000));
    if (!firstWrite.isCompleted) firstWrite.complete(frames);
    return receipt;
  }

  @override
  Future<void> releaseCvStream(int lease) => releaseCvStreamOrDisconnect(lease);

  @override
  Future<void> releaseCvStreamOrDisconnect(int? lease) async {
    expect(lease ?? this.lease, 1);
    this.lease = 0;
    released.complete(lease);
  }
}

void main() {
  test(
    'Life schedules every rising Gate with a falling Gate and releases',
    () async {
      final session = LifeSession();
      final player = LifePlayer(session)
        ..setSeed(List.generate(lifeSize, (row) => row == 20 ? -1 : 0))
        ..evolutionRate = 0;
      addTearDown(session.events.close);
      addTearDown(player.dispose);
      player.play();
      final frames = await session.firstWrite.future.timeout(
        const Duration(seconds: 2),
      );
      await player.stop();
      const gates = [1, 3, 5, 7];
      for (var index = 0; index < frames.length; index += 2) {
        expect(gates.map((gate) => frames[index][gate]), contains(5000));
        expect(gates.map((gate) => frames[index + 1][gate]), everyElement(0));
      }
      expect(await session.released.future, 1);
      expect(session.lease, 0);
    },
  );

  test('Life cleans up an accepted claim whose reply is lost', () async {
    final session = LifeSession(loseClaim: true);
    final player = LifePlayer(session);
    addTearDown(session.events.close);
    addTearDown(player.dispose);
    player.play();
    expect(
      await session.released.future.timeout(const Duration(seconds: 2)),
      isNull,
    );
    await player.stop();
    expect(session.lease, 0);
    expect(session.firstWrite.isCompleted, isFalse);
  });

  test('Life and Theremin preserve scale and millivolt mappings', () {
    expect(LifeTuning.scaleDegrees(LifeScale.major), [0, 2, 4, 5, 7, 9, 11]);
    expect(LifeTuning.nameOf(-1), 'B-1');
    expect(LifeTuning.pitchMillivolts(-12), -1000);
    expect(ThereminScale.dorian.degrees, [0, 2, 3, 5, 7, 9, 10]);
    expect(ThereminScale.majorPentatonic.degrees, [0, 2, 4, 7, 9]);
    expect(ThereminPitch().millivolts, [0, 167, 333, 417]);
  });
}
