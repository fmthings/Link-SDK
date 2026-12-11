import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';

import '../cv_sync.dart' show cvStreamLatency;
import 'flute_voice.dart';

enum FluteOutput {
  stopped('Output off'),
  claiming('Opening CV Stream…'),
  live('CV 1–8 live'),
  stopping('Releasing CV Stream…'),
  disconnected('Link disconnected'),
  unsupported('CV Stream unavailable'),
  busy('CV outputs are in use'),
  failed('CV Stream failed');

  const FluteOutput(this.label);
  final String label;
}

class FlutePlayer {
  FlutePlayer(this._session, this.voice, {int Function()? monotonicUs})
    : _nowUs = monotonicUs ?? _startClock() {
    voice.level.addListener(inputChanged);
    _disconnect = _session.disconnected.listen((_) {
      _cancelTick();
      _lease = null;
      _scheduled.clear();
      _status.value = FluteOutput.disconnected;
    });
  }

  static int Function() _startClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsedMicroseconds;
  }

  static const _periodUs = 16000;
  static const _sampleUs = 3000;
  static const _rampSamples = 6;
  final CvStreamSession _session;
  final FluteVoice voice;
  final int Function() _nowUs;
  final _scheduled = Queue<({int due, int breath})>();
  final _status = ValueNotifier(FluteOutput.stopped);
  ValueListenable<FluteOutput> get status => _status;
  late final StreamSubscription<void> _disconnect;
  Timer? _timer;
  Future<void>? _operation, _stopping;
  int? _lease;
  int _generation = 0;
  int _clockHostUs = 0, _clockDeviceUs = 0, _freeFrames = 0, _lastTickUs = 0;
  int _latencyUs = 0, _extraLeadUs = 0, _heldBreath = 0;
  List<int>? _sent;
  bool _disposed = false;

  bool get _connected => status.value != FluteOutput.disconnected;

  Future<void> start() async {
    final generation = _generation;
    final stopping = _stopping;
    if (stopping != null) await stopping;
    if (generation != _generation ||
        _disposed ||
        !_connected ||
        _operation != null ||
        _lease != null) {
      return;
    }
    _sent = null;
    _scheduled.clear();
    _heldBreath = _latencyUs = _extraLeadUs = 0;
    _status.value = FluteOutput.claiming;
    await (_operation = _claim().whenComplete(() => _operation = null));
    if (status.value != FluteOutput.live) return;
    _tick();
  }

  Future<void> _claim() async {
    var pendingClaim = false;
    try {
      final state = await _session.getCvStreamStatus();
      if (status.value != FluteOutput.claiming) return;
      if (state == null) {
        _status.value = FluteOutput.unsupported;
        return;
      }
      if (state.stream.lease != 0) {
        _status.value = FluteOutput.busy;
        return;
      }
      pendingClaim = true;
      final receipt = await _session.claimCvStream(0xff);
      if (!_connected) return;
      _lease = receipt.lease;
      _stamp(receipt);
      if (status.value == FluteOutput.claiming) {
        _status.value = FluteOutput.live;
      }
    } catch (error) {
      if (!_connected) return;
      if (pendingClaim && error is! CommandException) {
        await _session.releaseCvStreamOrDisconnect(null);
      }
      if (status.value == FluteOutput.claiming) {
        _status.value = error is CommandException && error.status == 4
            ? FluteOutput.busy
            : FluteOutput.failed;
      }
    }
  }

  void _stamp(CvStreamReceipt receipt) {
    _clockHostUs = _nowUs();
    _clockDeviceUs = receipt.deviceUs;
    _freeFrames = receipt.freeFrames;
  }

  int get _deviceNow =>
      (_clockDeviceUs + _nowUs() - _clockHostUs).toUnsigned(32);

  void _advanceBreath(int now) {
    while (_scheduled.isNotEmpty &&
        (now - _scheduled.first.due).toSigned(32) >= 0) {
      _heldBreath = _scheduled.removeFirst().breath;
    }
  }

  List<int> _withBreath(List<int> frame, int breath) => [
    frame[0],
    frame[1],
    breath,
    breath,
    ...frame.skip(4),
  ];

  void inputChanged() {
    if (_timer != null ||
        _operation != null ||
        status.value != FluteOutput.live) {
      return;
    }
    final delay = math.max(0, _lastTickUs + _periodUs - _nowUs());
    _timer = Timer(Duration(microseconds: delay), () {
      _timer = null;
      _tick();
    });
  }

  void _cancelTick() {
    _timer?.cancel();
    _timer = null;
  }

  void _dispatch(int lease, List<List<int>> frames, {int? start}) {
    _operation = _send(lease, frames, start: start).whenComplete(() {
      _operation = null;
      inputChanged();
    });
  }

  void _tick() {
    final lease = _lease;
    if (lease == null || _operation != null) return;
    _lastTickUs = _nowUs();
    final now = _deviceNow;
    _advanceBreath(now);
    final frame = voice.frame();
    final sent = _sent;
    if (listEquals(frame, sent)) return;

    final fingeringChanged =
        sent == null ||
        frame[0] != sent[0] ||
        frame[4] != sent[4] ||
        frame[5] != sent[5] ||
        frame[6] != sent[6] ||
        frame[7] != sent[7];
    if (fingeringChanged) {
      // An immediate frame replaces the pending ramp. Keep Breath at its
      // current estimate so pitch or a finger gate can change on its own.
      _dispatch(lease, [_withBreath(frame, _heldBreath)]);
      return;
    }

    // Only queue another short ramp after the current one starts playing.
    if (_freeFrames < _rampSamples) return;
    final remaining = _scheduled.isEmpty
        ? 0
        : (_scheduled.last.due - now).toSigned(32);
    if (_scheduled.length >= _rampSamples ||
        remaining > _rampSamples * _sampleUs) {
      inputChanged();
      return;
    }
    final from = _scheduled.isEmpty ? _heldBreath : _scheduled.last.breath;
    final difference = frame[2] - from;
    final lead = math.max(
      remaining + _sampleUs,
      _latencyUs.clamp(0, 80000) + 8000 + _extraLeadUs,
    );
    final start = (now + lead).toUnsigned(32);
    final frames = [
      for (var i = 1; i <= _rampSamples; i++)
        _withBreath(frame, from + (difference * i / _rampSamples).round()),
    ];
    _dispatch(lease, frames, start: start);
  }

  Future<void> _send(int lease, List<List<int>> frames, {int? start}) async {
    try {
      await _write(lease, frames, start: start);
    } on CommandException catch (error) {
      if (status.value != FluteOutput.live) return;
      if (start != null && const [1, 3, 4].contains(error.status)) {
        if (error.status == 1) {
          _extraLeadUs = math.min(64000, math.max(8000, 2 * _extraLeadUs));
        }
        _advanceBreath(_deviceNow);
        final fallback = voice.frame();
        final step = ((fallback[2] - _heldBreath) / 2).round();
        try {
          await _write(lease, [_withBreath(fallback, _heldBreath + step)]);
          return;
        } catch (_) {
          // A failed immediate write follows the usual lease shutdown.
        }
      }
      await _fail();
    } catch (_) {
      await _fail();
    }
  }

  Future<void> _write(int lease, List<List<int>> frames, {int? start}) async {
    final began = _nowUs();
    final receipt = await _session.writeCvStream(
      lease,
      frames,
      startUs: start ?? 0,
      intervalUs: start == null ? 0 : _sampleUs,
    );
    if (!_connected) return;
    _stamp(receipt);
    _latencyUs = cvStreamLatency(_latencyUs, _clockHostUs - began);
    final last = frames.last;
    _sent = last;
    if (start == null) {
      _scheduled.clear();
      _heldBreath = last[2];
    } else {
      _extraLeadUs = math.max(0, _extraLeadUs - 1000);
      for (var i = 0; i < frames.length; i++) {
        _scheduled.add((
          due: (start + i * _sampleUs).toUnsigned(32),
          breath: frames[i][2],
        ));
      }
    }
  }

  Future<void> _fail() async {
    if (status.value != FluteOutput.live) return;
    _cancelTick();
    _status.value = FluteOutput.stopping;
    await _release();
    if (_connected && _stopping == null) _status.value = FluteOutput.failed;
  }

  Future<void> stop() {
    _generation++;
    _cancelTick();
    if (!_connected || status.value == FluteOutput.stopped) {
      return Future.value();
    }
    final stopping = _stopping;
    if (stopping != null) return stopping;
    _status.value = FluteOutput.stopping;
    return _stopping = _finishStop().whenComplete(() => _stopping = null);
  }

  Future<void> _finishStop() async {
    await _operation;
    await _release();
    if (_connected) _status.value = FluteOutput.stopped;
  }

  Future<void> _release() async {
    final lease = _lease;
    _lease = null;
    _scheduled.clear();
    if (lease == null || !_connected) return;
    try {
      await _session.writeCvStream(lease, [voice.frame(silence: true)]);
    } catch (_) {
      // Release still clears queued data and restores assignments.
    }
    if (_connected) await _session.releaseCvStreamOrDisconnect(lease);
  }

  Future<void> dispose() async {
    _disposed = true;
    voice.level.removeListener(inputChanged);
    await stop();
    await _disconnect.cancel();
    _status.dispose();
  }
}
