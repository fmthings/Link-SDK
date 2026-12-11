import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';

import '../cv_sync.dart';
import 'life_pattern.dart';

enum LifePlayback { stopped, waiting, playing, stopping }

typedef _ScheduledStep = ({int at, LifeStep step});
typedef LifeCursor = ({double column, LifeStep step});

class LifePlayer extends ChangeNotifier {
  LifePlayer(this._session) {
    _disconnect = _session.disconnected.listen((_) {
      _connected = false;
      _notify();
    });
  }

  final CvStreamSession _session;
  late final StreamSubscription<void> _disconnect;
  final _clock = Stopwatch()..start();
  final _random = math.Random();
  final _scheduled = Queue<_ScheduledStep>();
  var _deviceOffset = 0;
  _ScheduledStep? _played;
  LifeBoard _seed = lifeGlider;
  LifeEvolution? _evolution;
  int? _lease;
  bool _claimPending = false;
  Future<void>? _run;
  bool _stopping = false, _disposed = false, _connected = true;
  bool get connected => _connected;

  int evolutionRate = 4;
  static const normalLength = 16;
  int patternLength = normalLength;
  LifeTuning tuning = LifeTuning();
  String? error;
  LifePlayback state = LifePlayback.stopped;
  LifeBoard get board => _evolution?.visibleAt(_now) ?? _seed;

  bool get _running => !_stopping && _connected;
  int get _now => _clock.elapsedMicroseconds + _deviceOffset;

  LifeCursor? get cursor {
    final now = _now;
    _advancePlayhead(now);
    final current = _played;
    if (current == null) return null;
    final next = _scheduled.firstOrNull;
    final column = current.step.column;
    if (next == null) return (column: column.toDouble(), step: current.step);
    final progress = ((now - current.at) / (next.at - current.at)).clamp(
      0.0,
      1.0,
    );
    final distance = (next.step.column - column) % lifeSize;
    return (
      column: (column + distance * progress) % lifeSize,
      step: current.step,
    );
  }

  void _advancePlayhead(int now) {
    while (_scheduled.isNotEmpty && _scheduled.first.at <= now) {
      _played = _scheduled.removeFirst();
    }
  }

  void setSeed(LifeBoard board) {
    _seed = board;
    if (!_stopping) _evolution?.editAt(_now, (_) => board);
    _notify();
  }

  void paint(LifeBrush brush, LifeCell from, LifeCell to) {
    LifeBoard stroke(LifeBoard board) {
      final next = List<int>.of(board);
      brush.stroke(next, from, to);
      return listEquals(next, board) ? board : next;
    }

    final evolution = _evolution;
    if (evolution == null || _stopping) {
      final next = stroke(_seed);
      if (identical(next, _seed)) return;
      _seed = next;
    } else if (!evolution.editAt(_now, stroke)) {
      return;
    }
    _notify();
  }

  void play() {
    if (_run != null || !_connected) return;
    _stopping = false;
    error = null;
    _setState(LifePlayback.waiting);
    _run = _play();
  }

  Future<void> stop() async {
    _stopping = true;
    if (_run == null) return;
    _setState(LifePlayback.stopping);
    await _run;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _setState(LifePlayback value) {
    if (state == value) return;
    state = value;
    _notify();
  }

  Future<void> _play() async {
    try {
      await _stream();
    } catch (failure) {
      if (failure is CommandException) _claimPending = false;
      if (_running) {
        error = failure is CommandException && failure.status == 4
            ? 'CV Out is busy. Try again.'
            : 'Playback stopped. $failure';
      }
    } finally {
      if (_connected && (_lease != null || _claimPending)) {
        try {
          await _session.releaseCvStreamOrDisconnect(_lease);
        } catch (_) {
          error = 'Could not release CV Out. Disconnect the module.';
        }
      }
      _resetPlayback();
      _lease = null;
      _claimPending = false;
      _run = null;
      _setState(LifePlayback.stopped);
    }
  }

  void _resetPlayback() {
    _scheduled.clear();
    _played = null;
    _evolution = null;
  }

  Future<void> _stream() async {
    const pollUs = 240000;
    int? lastOffUs, lastGridStep, anchorTick;
    var length = patternLength;
    int freeFrames = 0, nextPoll = 0, writeUs = 45000, readUs = 45000, late = 0;
    var clockKnown = false;
    CvStreamStatus? sync;
    LifeStep? previous;

    int observe(CvStreamReceipt receipt, int sentUs) {
      final receivedUs = _clock.elapsedMicroseconds;
      final midpoint = (sentUs + receivedUs) ~/ 2;
      final correction = (receipt.deviceUs - midpoint - _deviceOffset).toSigned(
        32,
      );
      _deviceOffset += clockKnown ? correction ~/ 4 : correction;
      clockKnown = true;
      freeFrames = receipt.freeFrames;
      return receivedUs - sentUs;
    }

    Future<void> wait() =>
        Future<void>.delayed(const Duration(milliseconds: 16));

    while (_running) {
      final hostUs = _clock.elapsedMicroseconds;
      final buffered = (lastOffUs ?? _now) - _now;
      // Refill first if a status request would consume the remaining lead.
      if (hostUs >= nextPoll &&
          (sync == null ||
              lastOffUs == null ||
              freeFrames < 2 ||
              buffered > readUs + writeUs + 20000 ||
              hostUs >= nextPoll + pollUs)) {
        final sentUs = _clock.elapsedMicroseconds;
        final latest = await _session.getCvStreamStatus();
        if (!_running) break;
        if (latest == null) {
          error = 'This firmware does not support CV Stream.';
          return;
        }

        if (_lease != null && latest.stream.lease != _lease) {
          _lease = null;
          error = 'CV Out lease ended. Press Play to resume.';
          return;
        }
        readUs = cvStreamLatency(readUs, observe(latest.stream, sentUs));
        nextPoll = _clock.elapsedMicroseconds + pollUs;
        final hasClock = latest.hasClock;
        if (hasClock && _lease == null && latest.stream.lease != 0) {
          error = 'Another App is using CV Out.';
          return;
        }
        if (!hasClock || (sync != null && sync.syncEpoch != latest.syncEpoch)) {
          if (_lease case final lease?) {
            await _session.releaseCvStream(lease);
            _lease = null;
          }
          _resetPlayback();
          anchorTick = lastGridStep = lastOffUs = null;
          previous = null;
          _setState(LifePlayback.waiting);
        }
        sync = hasClock ? latest : null;
      }

      final current = sync;
      if (current == null) {
        await wait();
        continue;
      }
      if (_lease == null) {
        _claimPending = true;
        final sentUs = _clock.elapsedMicroseconds;
        final receipt = await _session.claimCvStream(0xff);
        _lease = receipt.lease;
        _claimPending = false;
        if (!_running) break;
        writeUs = cvStreamLatency(writeUs, observe(receipt, sentUs));
      }

      final now = _now;
      _advancePlayhead(now);
      final ticksPerBeat = current.ticksPerBeat;
      final beatUs = current.periodUs * ticksPerBeat;
      final stepUs = beatUs * patternLength / lifeSize;
      final tickAt = now + (current.tickUs - now).toSigned(32);
      final lead = (writeUs + readUs + 25000).clamp(110000, 800000);
      final deadline = (writeUs + 15000).clamp(25000, 800000);
      final earliest = lastOffUs == null
          ? now + lead
          : math.max(now + deadline, lastOffUs + 1);
      if (anchorTick == null) {
        final nextTick =
            current.tick + ((earliest - tickAt) / current.periodUs).ceil();
        anchorTick = nextTick + (1 - nextTick) % ticksPerBeat;
      }
      final origin =
          tickAt + (anchorTick - current.tick).toSigned(32) * current.periodUs;
      final evolution = _evolution ??= LifeEvolution(_seed, origin);
      final generationUs = evolutionRate == 0
          ? 0
          : (beatUs / evolutionRate).round();
      if (now >= origin) {
        evolution.advance(now, generationUs);
        evolution.visibleAt(now);
      }
      if (patternLength != length) {
        length = patternLength;
        lastGridStep = null;
      }
      var gridStep = math.max(0, ((earliest - origin - .5) / stepUs).ceil());
      if (lastGridStep != null) gridStep = math.max(gridStep, lastGridStep + 1);
      final start = (origin + gridStep * stepUs).round();
      final lookahead = math.max(420000, lead + readUs).clamp(0, 1100000);
      if (start > now + lookahead || freeFrames < 2) {
        await wait();
        continue;
      }

      final stride = math.max(1, (2000 / stepUs).ceil());
      final stepInterval = stepUs * stride;
      final half = (stepInterval / 2).round().clamp(1000, 700000);
      // One write always includes the falling edge for every Gate it raises.
      final count = stepInterval / 2 > 700000
          ? 1
          : math.min(math.min(3, freeFrames ~/ 2), (850000 ~/ half + 1) ~/ 2);
      final steps = <_ScheduledStep>[];
      var step = previous;
      for (var i = 0; i < count; i++) {
        final at = start + 2 * half * i;
        step = LifeStep(
          (gridStep + i * stride) % lifeSize,
          evolution.advance(at, generationUs),
          step,
          tuning,
          _random,
        );
        steps.add((at: at, step: step));
      }

      // A completed pulse already leaves its Gate low and preserves Pitch.
      // Consecutive rests only need a playhead timestamp, not another CV write.
      if (previous == null ||
          steps.any((entry) => entry.step.rows.isNotEmpty)) {
        final sentUs = _clock.elapsedMicroseconds;
        try {
          final receipt = await _session.writeCvStream(
            _lease!,
            [
              for (final entry in steps) ...[
                entry.step.frame(gate: true),
                entry.step.frame(gate: false),
              ],
            ],
            startUs: start.toUnsigned(32),
            intervalUs: half,
          );
          writeUs = cvStreamLatency(writeUs, observe(receipt, sentUs));
        } on CommandException catch (failure) {
          if (failure.status != 1 || ++late > 2) rethrow;
          writeUs = math.max(writeUs, _clock.elapsedMicroseconds - sentUs);
          nextPoll = 0;
          continue;
        }
      }
      late = 0;
      lastGridStep = gridStep + (count - 1) * stride;
      lastOffUs = start + (count * 2 - 1) * half;
      previous = steps.last.step;
      _scheduled.addAll(steps);
      if (_running) _setState(LifePlayback.playing);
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
