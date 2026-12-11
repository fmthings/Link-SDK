import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';

import '../cv_sync.dart';
import 'sketch_pattern.dart';

enum SketchPlayback {
  stopped,
  starting,
  waitingForSync,
  waitingForTransport,
  playing,
  stopping,
}

class SketchPlayer extends ChangeNotifier {
  SketchPlayer(this.session, this.pattern, {required this.canWrite}) {
    _disconnect = session.disconnected.listen((_) {
      connected = false;
      _requested = false;
      _followSync = false;
      _readProgress = null;
      state = SketchPlayback.stopped;
      _notify();
    });
  }

  final CvStreamSession session;
  final SketchPattern pattern;
  final bool canWrite;
  late final StreamSubscription<void> _disconnect;
  bool connected = true, _requested = false, _disposed = false;
  bool _followSync = false;
  bool get followSync => _followSync;
  double Function()? _readProgress;
  double get progress => _readProgress?.call() ?? 0;
  Future<void>? _running;
  String? error;
  SketchPlayback state = SketchPlayback.stopped;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _setState(SketchPlayback value) {
    if (value == state) return;
    state = value;
    _notify();
  }

  void play() {
    if (!_followSync) _start();
  }

  void setFollowSync(bool value) {
    if (!connected || !canWrite || value == _followSync) return;
    _followSync = value;
    _notify();
    if (!value) {
      unawaited(stop());
    } else if (_running == null) {
      _start();
    } else if (!_requested) {
      unawaited(
        _running!.then((_) {
          if (_followSync) _start();
        }),
      );
    }
  }

  void _start() {
    if (!connected || !canWrite || _disposed || _running != null) return;
    error = null;
    _requested = true;
    _setState(SketchPlayback.starting);
    _running = _run();
  }

  Future<void> stop() async {
    _requested = false;
    if (_running == null) return;
    if (connected) _setState(SketchPlayback.stopping);
    await _running;
  }

  double _beatsAt(CvStreamStatus sync, CvSyncAnchor anchor, int at) {
    final ticks =
        (sync.tick - anchor.tick).toSigned(32) +
        (at - sync.tickUs).toSigned(32) / sync.periodUs -
        anchor.fraction;
    return math.max(0, ticks) / sync.ticksPerBeat;
  }

  Future<void> _run() async {
    const mask = (1 << SketchPattern.trackCount) - 1;
    var batchSize = 7; // Eight signed voltages per frame, within Control's 256-byte payload.
    const queueAheadUs = 420000;
    final clock = Stopwatch()..start();
    int? lease;
    var claimPending = false;
    var clockDeviceUs = 0, clockHostUs = 0, writeUs = 40000;
    var stage = 'reading Sync';

    int deviceNow() => clockDeviceUs + clock.elapsedMicroseconds - clockHostUs;
    void observe(CvStreamReceipt receipt, int sentUs) {
      final receivedUs = clock.elapsedMicroseconds;
      clockDeviceUs = receipt.deviceUs;
      clockHostUs = (sentUs + receivedUs) ~/ 2;
    }

    try {
      var sentUs = clock.elapsedMicroseconds;
      var sync = await session.getCvStreamStatus();
      if (sync == null) {
        error = 'This firmware does not support CV Stream.';
        return;
      }
      if (!_requested) return;
      observe(sync.stream, sentUs);
      int? nextUs;
      CvSyncAnchor? anchor;
      int? firstQueuedUs, lastQueuedUs;
      var reachedFirst = false;
      var lastPollUs = clock.elapsedMicroseconds;
      var statusUs = lastPollUs - sentUs;
      int pollInUs() {
        // Leave time for writes even when status reads are slow over BLE.
        final interval = _followSync ? cvSyncPollUs(statusUs) : maxCvSyncPollUs;
        return interval - (clock.elapsedMicroseconds - lastPollUs);
      }

      Future<void> waitForPoll(int limitUs) => Future<void>.delayed(
        Duration(milliseconds: (pollInUs().clamp(0, limitUs) + 999) ~/ 1000),
      );

      var timingChanged = false;
      var clearRevision = pattern.clearRevision;
      var lateWrites = 0;
      var queued = false;
      while (_requested && connected) {
        if (pollInUs() <= 0) {
          stage = 'reading Sync';
          sentUs = clock.elapsedMicroseconds;
          final latest = await session.getCvStreamStatus();
          if (!_requested || !connected) break;
          if (latest == null ||
              (lease != null && latest.stream.lease != lease)) {
            throw StateError('CV Stream lease lost.');
          }
          observe(latest.stream, sentUs);
          lastPollUs = clock.elapsedMicroseconds;
          statusUs = cvStreamLatency(statusUs, lastPollUs - sentUs);
          if (latest.restartedSince(sync!, followTransport: _followSync)) {
            anchor = null;
            timingChanged = true;
          }
          sync = latest;
        }

        final current = sync!;
        if (_followSync && !current.playing) {
          _readProgress = null;
          if (lease != null) {
            stage = 'releasing CV Out';
            await session.releaseCvStream(lease);
            lease = null;
            lastPollUs = -maxCvSyncPollUs;
          }
          anchor = null;
          nextUs = firstQueuedUs = lastQueuedUs = null;
          queued = false;
          reachedFirst = false;
          _setState(SketchPlayback.waitingForTransport);
          await waitForPoll(35000);
          continue;
        }
        final hasClock = current.hasClock;
        if (!hasClock ||
            timingChanged ||
            clearRevision != pattern.clearRevision) {
          _readProgress = null;
          firstQueuedUs = lastQueuedUs = null;
          reachedFirst = false;
          if (queued && lease != null) {
            stage = 'clearing queued CV frames';
            sentUs = clock.elapsedMicroseconds;
            final receipt = await session.writeCvStream(lease, [
              List.filled(SketchPattern.trackCount, 0),
            ]);
            observe(receipt, sentUs);
            queued = false;
          }
          nextUs = null;
          timingChanged = false;
          clearRevision = pattern.clearRevision;
          if (!hasClock) {
            anchor = null;
            _setState(SketchPlayback.waitingForSync);
            await waitForPoll(35000);
            continue;
          }
        }
        if (!_requested || !connected) break;
        if (lease == null) {
          if (current.stream.lease != 0) {
            error = 'Another App is using CV Out.';
            return;
          }
          claimPending = true;
          stage = 'opening CV Stream';
          sentUs = clock.elapsedMicroseconds;
          final claim = await session.claimCvStream(mask);
          lease = claim.lease;
          claimPending = false;
          observe(claim, sentUs);
          if (!_requested || !connected) break;
          if (_followSync) {
            writeUs = math.max(statusUs, clock.elapsedMicroseconds - sentUs);
          }
        }
        final deviceUs = deviceNow();
        final period = current.periodUs;
        final interval = (writeUs * 2 ~/ batchSize)
            .clamp(
              25000,
              math.min(450000, 700000 ~/ math.max(1, batchSize - 1)),
            )
            .toInt();
        // Reserve time for the whole batch within the firmware's two-second horizon.
        final maxLead = 1900000 - (batchSize - 1) * interval;
        final lead = _followSync && !queued
            ? (writeUs * 2).clamp(12000, maxLead - 40000)
            : (writeUs + math.max(80000, writeUs ~/ 3)).clamp(
                140000,
                maxLead - 40000,
              );
        // Retain contiguous frames while there is enough time to deliver the next packet.
        final remaining = nextUs == null ? 0 : (nextUs - deviceUs).toSigned(32);
        if (remaining >
            math.min(maxLead, math.max(queueAheadUs, lead + writeUs ~/ 2))) {
          await waitForPoll(30000);
          continue;
        }
        final ticksPerBeat = current.ticksPerBeat;
        int start = remaining > writeUs + 30000
            ? nextUs!
            : deviceUs + math.max(lead, remaining).toInt();
        if (anchor == null && _followSync) {
          // Output as soon as frames can arrive, at the phase Sync has reached.
          anchor =
              current.startAnchor ??
              (
                tick: current.tick - (current.tick - 1) % ticksPerBeat,
                fraction: 0,
              );
        } else if (anchor == null) {
          final minimumTick =
              current.tick +
              ((start - current.tickUs).toSigned(32) / period).ceil();
          final onBeat = minimumTick + (1 - minimumTick) % ticksPerBeat;
          final at =
              (current.tickUs - deviceUs).toSigned(32) +
              (onBeat - current.tick) * period;
          if (at > maxLead) {
            _setState(SketchPlayback.waitingForSync);
            await Future<void>.delayed(const Duration(milliseconds: 35));
            continue;
          }
          start = deviceUs + at;
          anchor = (tick: onBeat, fraction: 0);
        }
        final frames = List.generate(batchSize, (index) {
          final at = start + index * interval;
          return pattern.frame(_beatsAt(current, anchor!, at) / pattern.length);
        });
        stage = 'sending CV frames';
        sentUs = clock.elapsedMicroseconds;
        final CvStreamReceipt receipt;
        try {
          receipt = await session.writeCvStream(
            lease,
            frames,
            startUs: start.toUnsigned(32),
            intervalUs: interval,
          );
          lateWrites = 0;
        } on CommandException catch (failure) {
          if (failure.status != 1 || ++lateWrites > 2) rethrow;
          // Recompute a fresh batch after a rejected deadline.
          final elapsed = clock.elapsedMicroseconds - sentUs;
          writeUs = math.max(writeUs, elapsed);
          if (elapsed > 550000) {
            batchSize = (batchSize * 450000 ~/ elapsed).clamp(1, batchSize);
          }
          lastPollUs = -maxCvSyncPollUs;
          if (!queued) anchor = null;
          continue;
        }
        if (_requested && connected) _setState(SketchPlayback.playing);
        queued = true;
        final elapsed = clock.elapsedMicroseconds - sentUs;
        writeUs = math.max(elapsed, (writeUs * 3 + elapsed) ~/ 4);
        observe(receipt, sentUs);
        nextUs = start + batchSize * interval;
        firstQueuedUs ??= start;
        lastQueuedUs = nextUs - interval;
        if (_requested && connected) {
          _readProgress ??= () {
            final current = sync;
            final phaseAnchor = anchor;
            if (current == null ||
                phaseAnchor == null ||
                firstQueuedUs == null ||
                lastQueuedUs == null) {
              return 0;
            }
            final now = deviceNow();
            if (!reachedFirst && (now - firstQueuedUs).toSigned(32) < 0) {
              return 0;
            }
            reachedFirst = true;
            final at = (now - lastQueuedUs).toSigned(32) > 0
                ? lastQueuedUs
                : now;
            return (_beatsAt(current, phaseAnchor, at) / pattern.length) % 1;
          };
        }
      }
    } catch (e, stack) {
      if (e is CommandException) claimPending = false;
      if (_requested && connected) {
        debugPrint('Sketch playback failed while $stage: $e');
        debugPrintStack(stackTrace: stack, maxFrames: 6);
        error = switch (e) {
          CommandException(status: 4) =>
            'CV Stream is busy. Try playing again.',
          CommandException(status: 1) when stage == 'sending CV frames' =>
            'CV frames reached the module too late. Try USB Control.',
          _ => 'Sketch stopped while $stage. $e',
        };
      }
    } finally {
      _readProgress = null;
      if (connected && (lease != null || claimPending)) {
        try {
          await session.releaseCvStreamOrDisconnect(lease);
        } catch (_) {
          error = 'Could not release CV Out. Disconnect the module.';
        }
      }
      _requested = false;
      _running = null;
      if (error != null) _followSync = false;
      _setState(SketchPlayback.stopped);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _readProgress = null;
    unawaited(stop());
    unawaited(_disconnect.cancel());
    super.dispose();
  }
}
