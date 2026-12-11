import 'dart:math' as math;

import 'package:fmlink_sdk/fmlink_sdk.dart';

typedef CvSyncAnchor = ({int tick, double fraction});

const maxCvSyncPollUs = 320000;

int cvSyncPollUs(int statusUs) => (statusUs * 5).clamp(25000, maxCvSyncPollUs);

int cvStreamLatency(int previous, int elapsed) =>
    math.max(elapsed, (previous * 3 + elapsed) ~/ 4);

extension CvSyncTimeline on CvStreamStatus {
  int get ticksPerBeat => (source <= 2 || source == 5) ? 24 : 1;

  bool get hasClock =>
      periodUs > 0 &&
      (source == 4 ||
          (stream.deviceUs - tickUs).toSigned(32) <
              math.max(250000, 3 * periodUs));

  bool restartedSince(
    CvStreamStatus previous, {
    required bool followTransport,
  }) =>
      syncEpoch != previous.syncEpoch ||
      (followTransport &&
          transport == 0xfa &&
          transportRevision != previous.transportRevision);

  CvSyncAnchor? get startAnchor {
    if (transport != 0xfa) return null;
    // MIDI Start resets the firmware counter. Its first clock is tick 1.
    if (ticksPerBeat == 24) return (tick: 1, fraction: 0);
    if (source != 4) return null;
    // Link Start can occur between ticks when Start Snap is disabled.
    final ticks = (transportUs - tickUs).toSigned(32) / periodUs;
    final offset = ticks.round();
    return (tick: tick + offset, fraction: ticks - offset);
  }
}
