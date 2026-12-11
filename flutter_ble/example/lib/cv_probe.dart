import 'package:fmlink_sdk/fmlink_sdk.dart';

/// Schedules a short pulse on CV 1 on an identified session.
Future<void> sendCv1Probe(DeviceSession session) async {
  final status = await session.getCvStreamStatus();
  if (status == null) throw StateError('CV Stream is unsupported.');
  if (status.stream.lease != 0) throw StateError('CV Out is in use.');

  final CvStreamReceipt claim;
  try {
    claim = await session.claimCvStream(1);
  } on CommandException {
    // The module rejected the claim. Leave any existing lease alone.
    rethrow;
  } catch (_) {
    await session.releaseCvStreamOrDisconnect(null);
    rethrow;
  }

  try {
    await session.writeCvStream(
      claim.lease,
      [
        [1000],
        [0],
      ],
      startUs: (claim.deviceUs + 250000).toUnsigned(32),
      intervalUs: 50000,
    );
    await Future<void>.delayed(const Duration(milliseconds: 400));
  } finally {
    await session.releaseCvStreamOrDisconnect(claim.lease);
  }
  if ((await session.getCvStreamStatus())?.stream.lease != 0) {
    throw StateError('Could not confirm release of CV Out.');
  }
}
