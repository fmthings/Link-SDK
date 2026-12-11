import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';

import '../cv_sync.dart';
import 'euclidean_pattern.dart';

enum EuclideanPlayback { stopped, waiting, playing, stopping }

typedef EuclideanCycle = ({EuclideanTrack track, int start});
typedef EuclideanPosition = ({
  double step,
  int elapsedUs,
  List<EuclideanCycle> cycles,
});
typedef _ScheduledStep = ({
  int at,
  int step,
  int duration,
  List<EuclideanCycle> cycles,
});

class EuclideanPlayer extends ChangeNotifier {
  EuclideanPlayer(this._session, this._pattern) {
    _disconnect = _session.disconnected.listen((_) {
      connected = false;
      _readPlayhead = null;
      _notify();
    });
  }

  final CvStreamSession _session;
  final EuclideanPattern _pattern;
  EuclideanPosition? Function()? _readPlayhead;
  EuclideanPosition? get position => _readPlayhead?.call();
  late final StreamSubscription<void> _disconnect;
  Future<void>? _run;
  bool _requested = false, _disposed = false;
  bool connected = true;
  String? message;
  EuclideanPlayback state = EuclideanPlayback.stopped;

  bool get _active => _requested && connected;

  void play() {
    if (_run != null || !connected) return;
    _requested = true;
    _show(EuclideanPlayback.waiting, 'Waiting for Sync…');
    _run = _stream();
  }

  Future<void> stop() async {
    _requested = false;
    final run = _run;
    if (run == null) return;
    _readPlayhead = null;
    _show(EuclideanPlayback.stopping, 'Stopping…');
    await run;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _show(EuclideanPlayback next, [String? text]) {
    if (state == next && message == text) return;
    state = next;
    message = text;
    _notify();
  }

  Future<void> _stream() async {
    const writeMarginUs = 8000;
    final clock = Stopwatch()..start();
    var offset = 0, freeFrames = 0, lastReceiptHost = 0;
    int? offsetMin, offsetMax;
    var writeLatency = 30000, readLatency = 30000, pollAt = 0;
    var writeLead = writeMarginUs;
    int? lease;
    var claiming = false;
    String? failure;
    CvStreamStatus? sync;
    CvSyncAnchor? anchor;
    var nextStep = 0;
    int? lastRise, lastOff;
    var lateWrites = 0;
    int? rejectedAt;
    final scheduled = Queue<_ScheduledStep>();
    _ScheduledStep? played;
    List<EuclideanCycle>? cycles;
    double? displayed;

    int now() => clock.elapsedMicroseconds + offset;

    EuclideanPosition? readPlayhead() {
      final at = now();
      while (scheduled.isNotEmpty && scheduled.first.at <= at) {
        played = scheduled.removeFirst();
      }
      final current = played;
      if (current == null) return null;
      final next = scheduled.firstOrNull;
      final duration = next != null && next.step == current.step + 1
          ? next.at - current.at
          : current.duration;
      final elapsedUs = math.max(0, at - current.at);
      final position = current.step + (elapsedUs / duration).clamp(0.0, .999);
      final visible = math.max(displayed ?? position, position);
      displayed = visible;
      return (step: visible, elapsedUs: elapsedUs, cycles: current.cycles);
    }

    int observe(CvStreamReceipt receipt, int sent) {
      final received = clock.elapsedMicroseconds;
      final elapsed = received - sent;
      // The firmware stamps the receipt inside the transaction. Intersect
      // offset bounds so a slow reply cannot pull a good clock backwards.
      final upper = offset + (receipt.deviceUs - sent - offset).toSigned(32);
      final lower = upper - elapsed;
      // Allow up to 500 ppm of drift between the host and device clocks.
      final drift = 1 + (received - lastReceiptHost) ~/ 2000;
      final minimum = math.max(lower, (offsetMin ?? lower) - drift);
      final maximum = math.min(upper, (offsetMax ?? upper) + drift);
      offsetMin = minimum <= maximum ? minimum : lower;
      offsetMax = minimum <= maximum ? maximum : upper;
      offset = offsetMin! + (offsetMax! - offsetMin!) ~/ 2;
      lastReceiptHost = received;
      freeFrames = receipt.freeFrames;
      return elapsed;
    }

    void observeWrite(CvStreamReceipt receipt, int sent) {
      writeLatency = cvStreamLatency(writeLatency, observe(receipt, sent));
      final requestTime = (receipt.deviceUs - sent - offsetMin!).toSigned(32);
      writeLead = cvStreamLatency(
        writeLead,
        requestTime + writeMarginUs,
      ).clamp(writeMarginUs, 650000);
    }

    Future<void> pause() =>
        Future<void>.delayed(const Duration(milliseconds: 12));

    void resetGrid() {
      scheduled.clear();
      played = null;
      cycles = null;
      displayed = null;
      _readPlayhead = null;
      anchor = null;
      lastRise = lastOff = null;
      nextStep = 0;
      rejectedAt = null;
      lateWrites = 0;
    }

    Future<void> release() async {
      final current = lease;
      if (current == null) return;
      await _session.releaseCvStream(current);
      lease = null;
      pollAt = 0;
    }

    try {
      while (_active) {
        final host = clock.elapsedMicroseconds;
        final buffered = (lastOff ?? now()) - now();
        if (host >= pollAt &&
            (sync == null ||
                lastOff == null ||
                freeFrames < 2 ||
                buffered > readLatency + writeLatency + 20000 ||
                host >= pollAt + 120000)) {
          final latest = await _session.getCvStreamStatus();
          if (!_active) break;
          if (latest == null) {
            failure = 'This firmware does not support CV Stream.';
            break;
          }
          if (lease != null && latest.stream.lease != lease) {
            lease = null;
            failure = 'CV Out lease ended. Press Play to retry.';
            break;
          }
          readLatency = cvStreamLatency(
            readLatency,
            observe(latest.stream, host),
          );
          pollAt =
              clock.elapsedMicroseconds +
              (lastOff == null
                  ? math.min(160000, cvSyncPollUs(readLatency))
                  : 160000);
          final previous = sync;
          sync = latest;
          if (previous != null &&
              latest.restartedSince(previous, followTransport: true)) {
            await release();
            resetGrid();
            continue;
          }
        }

        if (!_active) break;
        final current = sync!;
        final deviceNow = now();
        final tickUs = deviceNow + (current.tickUs - deviceNow).toSigned(32);
        // MIDI snapshots count 24 effective ticks per quarter. Link snapshots
        // already reflect the ratio. At half speed, two Clock IN pulses
        // advance one step.
        final ticksPerStep = switch (current.source) {
          < 3 => 12.0,
          3 => 2.0,
          _ => .5,
        };
        final stepUs = current.periodUs * ticksPerStep;
        final waitingForTransport = !current.playing && current.source != 3;
        final clockExpired =
            current.source != 4 &&
            (current.stream.deviceUs - current.tickUs).toSigned(32) >
                math.max(
                  120000,
                  current.periodUs * math.max(3, current.pulses + 1),
                );
        final waiting = waitingForTransport
            ? 'Waiting for Sync transport…'
            : current.periodUs == 0 || clockExpired
            ? 'Waiting for Sync…'
            : stepUs < 2000
            ? 'Sync is too fast for Gate output.'
            : null;

        if (waiting != null) {
          await release();
          resetGrid();
          if (!_active) break;
          _show(EuclideanPlayback.waiting, waiting);
          await pause();
          continue;
        }

        final activeLease = lease;
        if (activeLease == null) {
          if (current.stream.lease != 0) {
            failure = 'CV Out is busy. Try again.';
            break;
          }
          claiming = true;
          final sent = clock.elapsedMicroseconds;
          final receipt = await _session.claimCvStream(
            EuclideanPattern.outputMask,
          );
          lease = receipt.lease;
          claiming = false;
          observeWrite(receipt, sent);
          if (!_active) break;
          final clearSent = clock.elapsedMicroseconds;
          final cleared = await _session.writeCvStream(receipt.lease, [
            EuclideanPattern.low,
          ]);
          observeWrite(cleared, clearSent);
          pollAt = 0;
          continue;
        }

        final lead = (writeLatency + readLatency + 30000).clamp(95000, 650000);
        final startAnchor = current.startAnchor;
        final earliest = math.max(
          deviceNow +
              (lastRise == null && startAnchor == null
                  ? math.max(lead, writeLead)
                  : writeLead),
          (rejectedAt ?? deviceNow) + 1,
        );
        if (anchor == null) {
          final tick =
              ((current.tick + (earliest - tickUs) / current.periodUs) /
                      ticksPerStep)
                  .ceil() *
              ticksPerStep;
          anchor = startAnchor ?? (tick: tick.floor(), fraction: tick % 1);
        }
        final phaseAnchor = anchor!;
        final origin =
            tickUs +
            ((phaseAnchor.tick - current.tick).toSigned(32) +
                    phaseAnchor.fraction) *
                current.periodUs;
        final target = origin + nextStep * stepUs;
        final previous = lastRise;
        // Follow new snapshots gradually. A phase adjustment must not jump
        // over the next step or put its rising edge inside the preceding Gate.
        final predicted = previous == null ? target : previous + stepUs;
        final correction = ((target - predicted) * .35).clamp(
          -stepUs / 8,
          stepUs / 8,
        );
        final edge = lastOff == null
            ? predicted + correction
            : math.max(predicted + correction, lastOff! + 1000);
        final missed = math.max(0, ((earliest - .5 - edge) / stepUs).ceil());
        final first = nextStep + missed;
        final start = (edge + missed * stepUs).round();
        final lookahead = math
            .max(180000, lead + writeLatency + 10000)
            .clamp(0, 900000);
        if (start > deviceNow + lookahead || freeFrames < 2) {
          await pause();
          continue;
        }

        final half = (stepUs / 2).round().clamp(1000, 600000);
        // Each batch pairs every rising frame with an all-low frame. Six
        // eight-channel frames fit in one Control payload.
        final count = stepUs / 2 > 600000
            ? 1
            : math.min(
                math.min(3, freeFrames ~/ 2),
                1 + (deviceNow + lookahead - start) ~/ (2 * half),
              );
        var nextCycles =
            cycles ??
            List<EuclideanCycle>.generate(
              EuclideanPattern.outputCount,
              (output) => (track: _pattern[output], start: 0),
            );
        final frames = <List<int>>[];
        final queued = <_ScheduledStep>[];
        for (var i = 0; i < count; i++) {
          final step = first + i;
          final previousCycles = nextCycles;
          final gates = <int>[];
          for (
            var output = 0;
            output < EuclideanPattern.outputCount;
            output++
          ) {
            var cycle = nextCycles[output];
            var phase = step - cycle.start;
            final edit = _pattern[output];
            if (edit != cycle.track) {
              // Copy on edit so pending frames keep their original rhythm.
              if (identical(nextCycles, previousCycles)) {
                nextCycles = List.of(previousCycles);
              }
              phase = phase % cycle.track.steps % edit.steps;
              cycle = nextCycles[output] = (track: edit, start: step - phase);
            }
            gates.add(cycle.track.hits(phase) ? 5000 : 0);
          }
          frames
            ..add(gates)
            ..add(EuclideanPattern.low);
          queued.add((
            at: start + i * 2 * half,
            step: step,
            duration: stepUs.round(),
            cycles: nextCycles,
          ));
        }
        final sent = clock.elapsedMicroseconds;
        try {
          final receipt = await _session.writeCvStream(
            activeLease,
            frames,
            startUs: start.toUnsigned(32),
            intervalUs: half,
          );
          observeWrite(receipt, sent);
        } on CommandException catch (error) {
          if (error.status == 4) {
            freeFrames = 0;
            pollAt = 0;
            continue;
          }
          if (error.status != 1 || ++lateWrites > 2) rethrow;
          rejectedAt = start;
          // The rejected timestamp cannot be queued again. Grow the queue
          // budget without treating one stalled exchange as the new deadline.
          writeLatency = math.max(
            writeLatency,
            clock.elapsedMicroseconds - sent,
          );
          continue;
        }
        lateWrites = 0;
        rejectedAt = null;
        nextStep = first + count;
        final last = start + (count - 1) * 2 * half;
        lastRise = last;
        lastOff = last + half;
        cycles = nextCycles;
        readPlayhead();
        scheduled.addAll(queued);
        if (_active) {
          _readPlayhead = readPlayhead;
          _show(EuclideanPlayback.playing);
        }
      }
    } catch (error) {
      if (error is CommandException) claiming = false;
      if (_active) {
        debugPrint('Euclidean playback failed: $error');
        failure = switch (error) {
          CommandException(status: 4) => 'CV Out is busy. Try again.',
          CommandException(status: 6) =>
            'CV Out is unavailable on this module.',
          CommandException(status: 1) =>
            'CV frames arrived late. Try USB Control.',
          _ => 'Playback stopped. Check the Control connection and try again.',
        };
      }
    } finally {
      resetGrid();
      if (connected && (lease != null || claiming)) {
        try {
          await _session.releaseCvStreamOrDisconnect(lease);
        } catch (_) {
          if (connected) {
            failure = 'Could not release CV Out. Reconnect Control.';
          }
        }
      }
      _requested = false;
      _run = null;
      _show(EuclideanPlayback.stopped, failure);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    unawaited(_disconnect.cancel());
    super.dispose();
  }
}
