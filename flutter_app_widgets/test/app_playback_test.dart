import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmlink_app_widgets/fmlink_app_widgets.dart';
import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class TestCvSession implements CvStreamSession {
  int lease = 0;
  int claims = 0;
  Completer<void>? release;
  final events = StreamController<void>.broadcast();
  final frames = <List<int>>[];
  CvStreamReceipt get receipt =>
      (lease: lease, freeFrames: 64, deviceUs: 1000000);

  @override
  Stream<void> get disconnected => events.stream;

  @override
  Future<CvStreamStatus?> getCvStreamStatus() async => (
    stream: receipt,
    outputMask: lease == 0 ? 0 : 0xff,
    source: 4,
    ratio: 1,
    syncEpoch: 1,
    tickUs: 1000000,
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
    expect(lease, 0);
    lease = ++claims;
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
    this.frames.addAll(frames);
    return receipt;
  }

  @override
  Future<void> releaseCvStream(int lease) async {
    expect(lease, this.lease);
    await release?.future;
    this.lease = 0;
  }

  @override
  Future<void> releaseCvStreamOrDisconnect(int? lease) =>
      releaseCvStream(lease ?? this.lease);
}

void main() {
  setUp(() {
    final oldStore = SharedPreferencesAsyncPlatform.instance;
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = oldStore);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({
          'life_tutorial_seen': true,
          'theremin_tutorial_seen': true,
        });
  });

  testWidgets(
    'Life waits for the prior lease on session changes and stops on revocation',
    (tester) async {
      final first = TestCvSession();
      final second = TestCvSession();
      addTearDown(first.events.close);
      addTearDown(second.events.close);
      Future<void> show(TestCvSession session, {bool canWrite = true}) =>
          tester.pumpWidget(
            MaterialApp(
              home: LifePage(session: session, canWrite: canWrite),
            ),
          );

      await show(first);
      await tester.tap(find.text('Play'));
      await tester.pump();
      expect(first.lease, 1);
      first.release = Completer<void>();

      await show(second);
      final stop = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Stop'),
      );
      expect(stop.onPressed, isNull);
      expect(second.claims, 0);

      first.release!.complete();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tap(find.text('Play'));
      await tester.pump();
      expect(first.lease, 0);
      expect(second.lease, 1);

      await show(second, canWrite: false);
      await tester.pump(const Duration(milliseconds: 20));
      expect(second.lease, 0);
      final writes = second.frames.length;
      await tester.pump(const Duration(milliseconds: 250));
      expect(second.frames.length, writes);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('injected Theremin depth changes the four pitch outputs', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(844, 390);
    addTearDown(tester.view.reset);
    final session = TestCvSession();
    final depth = StreamController<ThereminDepthFrame>.broadcast();
    addTearDown(session.events.close);
    addTearDown(depth.close);
    await tester.pumpWidget(
      MaterialApp(
        home: ThereminPage(
          session: session,
          canWrite: true,
          depthSamples: () => depth.stream,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));
    expect(session.frames.last, [0, 0, 0, 0, 0, 167, 333, 417]);

    final width = ThereminDepthFrame.width;
    final samples = Uint16List(width * ThereminDepthFrame.height);
    samples.fillRange(0, samples.length, 1300);
    for (var y = 12; y < 21; y++) {
      for (var x = 12; x < 19; x++) {
        samples[y * width + x] = 500;
      }
    }
    depth.add(ThereminDepthFrame(samples, rotated: false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(session.frames.length, greaterThan(1));
    expect(session.frames.last.take(4), [0, 0, 0, 0]);
    expect(session.frames.last[4], greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    expect(depth.hasListener, isFalse);
    expect(session.lease, 0);
  });
}
