import 'dart:async';
import 'dart:developer' as developer;
import 'dart:math' as math;

import 'package:fmlink_sdk/fmlink_sdk.dart';

import 'shaker_weights.dart';

/// Schedules short, independent Gate patterns on all eight CV outputs.
class ShakerPlayer {
  ShakerPlayer(
    this._session, {
    ShakerWeights? weights,
    math.Random? random,
    this.onFlash,
  }) : weights = weights ?? ShakerWeights(),
       _random = random ?? math.Random() {
    _disconnect = _session.disconnected.listen((_) {
      _connected = false;
      _requested = false;
      _lease = null;
      _strength = 0;
      _cancelScheduledOutput();
    });
  }

  static const _pulseUs = 4000;
  static const _slotUs = 2 * _pulseUs;
  static const _slots = 3;
  static const _batchFrames = _slots * 2;
  static const _low = [0, 0, 0, 0, 0, 0, 0, 0];

  final CvStreamSession _session;
  final math.Random _random;
  ShakerWeights weights;
  final void Function(int mask)? onFlash;
  final _pendingFlashes = <Timer>{};
  int _flashGeneration = 0;
  final _clock = Stopwatch()..start();
  late final StreamSubscription<void> _disconnect;
  Future<void>? _work;
  Timer? _refill;
  bool _requested = false, _connected = true, _dirty = false;
  bool _releaseRequested = false, _disposed = false;
  bool _needsSilence = false;
  double _strength = 0;
  double _grainProgress = 1, _nextGrain = 1;

  bool get _moving => _strength > 0;
  bool get _active => _requested && !_releaseRequested && _connected;
  bool get _playing => _active && _moving;
  int? _lease, _nextBatchUs;
  CvStreamReceipt? _receipt;
  int _receiptHostUs = 0, _leadUs = 6000, _batchLeadUs = 0;
  int _lateMarginUs = 0, _retryDelayUs = _pulseUs;

  void start() {
    if (_disposed || !_connected || _requested) return;
    _requested = true;
    _schedule();
  }

  void motion(double strength) {
    if (!_requested) return;
    final wasMoving = _moving;
    _strength = strength.clamp(0.0, 1.0);
    if (wasMoving == _moving) return;
    if (!_moving) _cancelScheduledOutput();
    _schedule();
  }

  Future<void> stop() {
    _requested = false;
    _strength = 0;
    _cancelScheduledOutput();
    _releaseRequested = true;
    return _schedule();
  }

  Future<void> _schedule() {
    _dirty = true;
    return _work ??= Future<void>.microtask(_drain).whenComplete(() {
      _work = null;
      if (_dirty) _schedule();
    });
  }

  Future<void> _drain() async {
    while (_dirty) {
      _dirty = false;
      if (!_connected) return;
      if (_releaseRequested) {
        _releaseRequested = false;
        await _release();
      }
      if (!_active) continue;

      var claimPending = false;
      try {
        if (_lease == null) {
          final status = await _session.getCvStreamStatus();
          if (!_active) continue;
          if (status == null || status.stream.lease != 0) {
            _requested = false;
            continue;
          }
          claimPending = true;
          final receipt = await _session.claimCvStream(0xff);
          claimPending = false;
          if (!_connected) continue;
          _lease = receipt.lease;
          if (!_active) continue;
          await _silence(receipt.lease);
        }
        if (!_active) continue;
        if (!_moving) {
          if (_needsSilence) await _silence(_lease!);
        } else if (!(_refill?.isActive ?? false)) {
          await _queueBatch(_lease!);
        }
      } catch (error) {
        _requested = false;
        _strength = 0;
        _refill?.cancel();
        if (_connected && claimPending && error is! CommandException) {
          await _session.releaseCvStreamOrDisconnect(null);
        } else {
          await _release();
        }
      }
    }
  }

  Future<void> _queueBatch(int lease) async {
    var now = _clock.elapsedMicroseconds;
    if (_receipt == null || now - _receiptHostUs > 2000000) {
      final status = await _session.getCvStreamStatus();
      if (!_playing) return;
      if (status?.stream.lease != lease) {
        _requested = false;
        _lease = null;
        _cancelScheduledOutput();
        return;
      }
      _stamp(status!.stream, now);
      now = _clock.elapsedMicroseconds;
    }

    final earliest = _earliestStart(now);
    final next = _nextBatchUs;
    final wait = next == null ? 0 : (next - earliest).toSigned(32);
    // Keep only a short batch ahead of the transport lead.
    if (_receipt!.freeFrames < _batchFrames) {
      _receipt = null;
      _wakeAfter(math.max(wait, _pulseUs));
      return;
    }
    if (wait > 0) {
      _wakeAfter(wait);
      return;
    }

    final start = earliest == 0 ? 1 : earliest;
    // Every 8 ms slot has room for a high frame and its 4 ms falling edge.
    // Accumulate grains across batches to keep slower motion sparse.
    final grainsPerSlot = (8 + 72 * _strength) * (_slotUs / 1000000);
    final voltage = (2500 + 2500 * _strength).round();
    var progress = _grainProgress;
    var nextGrain = _nextGrain;
    var flashMasks = 0;
    List<List<int>>? frames;
    for (var slot = 0; slot < _slots; slot++) {
      progress += grainsPerSlot;
      if (progress >= nextGrain) {
        final mask = weights.draw(_random);
        // Pack the three 8-channel masks in their 8 ms slot order.
        flashMasks |= mask << (slot * 8);
        (frames ??= List.filled(_batchFrames, _low))[slot * 2] = List.generate(
          ShakerWeights.count,
          (index) => mask & (1 << index) == 0 ? 0 : voltage,
        );
        progress -= nextGrain;
        nextGrain = 0.85 + _random.nextDouble() * 0.3;
      }
    }
    if (frames == null) {
      _advanceBatch(start, progress, nextGrain);
      return;
    }
    _needsSilence = true;
    final flashGeneration = _flashGeneration;
    try {
      final receipt = await _session.writeCvStream(
        lease,
        frames,
        startUs: start,
        intervalUs: _pulseUs,
      );
      _stamp(receipt, now);
      if (flashGeneration == _flashGeneration) _flashBatch(flashMasks, start);
      _batchLeadUs = math.max(_leadUs, _batchLeadUs - 1000);
      _lateMarginUs = math.max(0, _lateMarginUs - 500);
      _retryDelayUs = _pulseUs;
      _advanceBatch(start, progress, nextGrain);
    } on CommandException catch (error) {
      if (!const [1, 3, 4].contains(error.status)) rethrow;
      if (error.status == 1) {
        // Short status replies do not predict the cost of a fragmented write.
        // Give a rejected timed batch more margin on the next attempt.
        _lateMarginUs = math.min(200000, math.max(16000, _lateMarginUs * 2));
      }
      if (_retryDelayUs == _pulseUs) {
        developer.log(
          'Timed Gate batch rejected (${error.status}); refreshing queue state',
          name: 'Shaker',
        );
      }
      _receipt = null;
      if (_playing) {
        _wakeAfter(_retryDelayUs);
        _retryDelayUs = math.min(_retryDelayUs * 2, 100000);
      }
    }
  }

  void _flashBatch(int masks, int start) {
    final flash = onFlash;
    if (flash == null || !_playing) return;
    final deviceNow =
        _receipt!.deviceUs + _clock.elapsedMicroseconds - _receiptHostUs;
    for (var slot = 0; masks != 0; slot++, masks >>= 8) {
      final mask = masks & 0xff;
      if (mask == 0) continue;
      final delay = (start + slot * _slotUs - deviceNow).toSigned(32);
      if (delay < -65000) continue;
      late final Timer timer;
      timer = Timer(Duration(microseconds: math.max(0, delay)), () {
        _pendingFlashes.remove(timer);
        flash(mask);
      });
      _pendingFlashes.add(timer);
    }
  }

  void _cancelScheduledOutput() {
    _refill?.cancel();
    _flashGeneration++;
    for (final timer in _pendingFlashes) {
      timer.cancel();
    }
    _pendingFlashes.clear();
    if (!_disposed) onFlash?.call(0);
  }

  void _advanceBatch(int start, double progress, double nextGrain) {
    _grainProgress = progress;
    _nextGrain = nextGrain;
    _nextBatchUs = (start + _batchFrames * _pulseUs).toUnsigned(32);
    if (_playing) {
      final earliest = _earliestStart(_clock.elapsedMicroseconds);
      _wakeAfter(math.max(0, (_nextBatchUs! - earliest).toSigned(32)));
    }
  }

  void _wakeAfter(int microseconds) {
    _refill = Timer(Duration(microseconds: microseconds), _schedule);
  }

  int _earliestStart(int now) =>
      (_receipt!.deviceUs +
              now -
              _receiptHostUs +
              math.max<int>(_leadUs, _batchLeadUs) +
              _lateMarginUs)
          .toUnsigned(32);

  void _stamp(CvStreamReceipt receipt, int sent) {
    final received = _clock.elapsedMicroseconds;
    _receipt = receipt;
    _receiptHostUs = (sent + received) ~/ 2;
    _leadUs = (received - sent + 3500).clamp(6000, 160000);
  }

  Future<void> _silence(int lease) async {
    final sent = _clock.elapsedMicroseconds;
    // A single immediate frame replaces all queued pulses.
    final receipt = await _session.writeCvStream(lease, [_low]);
    _stamp(receipt, sent);
    _needsSilence = false;
    _nextBatchUs = null;
    _grainProgress = _nextGrain = 1;
    _retryDelayUs = _pulseUs;
  }

  Future<void> _release() async {
    final lease = _lease;
    _lease = null;
    _cancelScheduledOutput();
    _receipt = null;
    _nextBatchUs = null;
    _grainProgress = _nextGrain = 1;
    _batchLeadUs = 0;
    _lateMarginUs = 0;
    _retryDelayUs = _pulseUs;
    final needsSilence = _needsSilence;
    _needsSilence = false;
    if (!_connected || lease == null) return;
    try {
      if (needsSilence) await _session.writeCvStream(lease, [_low]);
    } catch (_) {
      // Releasing the lease also restores the device's CV assignments.
    } finally {
      if (_connected) await _session.releaseCvStreamOrDisconnect(lease);
    }
  }

  void dispose() {
    _disposed = true;
    unawaited(stop().whenComplete(_disconnect.cancel));
  }
}
