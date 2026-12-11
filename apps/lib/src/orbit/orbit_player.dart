import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';

import 'orbit_motion.dart';

enum OrbitOutput {
  stopped(),
  connecting(),
  live(),
  stopping(),
  disconnected('Link disconnected'),
  unsupported('CV Stream unavailable'),
  busy('CV outputs in use'),
  failed('CV output interrupted');

  const OrbitOutput([this.label]);
  final String? label;
}

class OrbitPlayer {
  OrbitPlayer(this._session) {
    _disconnect = _session.disconnected.listen((_) {
      _lease = null;
      _cancelOutput();
      _status.value = OrbitOutput.disconnected;
    });
  }

  static const _period = Duration(milliseconds: 20);
  final CvStreamSession _session;
  final _status = ValueNotifier(OrbitOutput.stopped);
  ValueListenable<OrbitOutput> get status => _status;

  late final StreamSubscription<void> _disconnect;
  Timer? _sendTimer;
  Future<void>? _operation, _stopping;
  int? _lease;
  var _latest = orbitZeroVolts;
  (OrbitVoltages, bool)? _sent;
  bool _gateHeld = false;
  bool _disposed = false;

  bool get _connected => _status.value != OrbitOutput.disconnected;

  void motion(OrbitVoltages voltages) {
    if (_latest == voltages) return;
    _latest = voltages;
    if (_status.value == OrbitOutput.live) {
      _sendTimer ??= Timer.periodic(_period, (_) => _flush());
    }
  }

  void setGate(bool held) {
    if (_gateHeld == held) return;
    _gateHeld = held;
    _flush();
  }

  Future<void> start() async {
    if (_disposed ||
        !_connected ||
        _stopping != null ||
        _operation != null ||
        _status.value == OrbitOutput.live) {
      return;
    }
    _status.value = OrbitOutput.connecting;
    await (_operation = _claim().whenComplete(() => _operation = null));
    _flush();
  }

  Future<void> _claim() async {
    var claimPending = false;
    try {
      final status = await _session.getCvStreamStatus();
      if (_status.value != OrbitOutput.connecting) return;
      if (status == null) {
        _status.value = OrbitOutput.unsupported;
        return;
      }
      if (status.stream.lease != 0) {
        _status.value = OrbitOutput.busy;
        return;
      }
      claimPending = true;
      final claim = await _session.claimCvStream(0xff);
      if (!_connected) return;
      _lease = claim.lease;
      if (_status.value != OrbitOutput.connecting) return;

      _status.value = OrbitOutput.live;
    } catch (error) {
      if (!_connected) return;
      if (claimPending && error is! CommandException) {
        await _session.releaseCvStreamOrDisconnect(null);
      }
      if (_status.value == OrbitOutput.connecting) {
        _status.value = error is CommandException && error.status == 4
            ? OrbitOutput.busy
            : OrbitOutput.failed;
      }
    }
  }

  void _flush() {
    if (_status.value != OrbitOutput.live || _operation != null) return;
    _clearSendTimer();

    final frame = (_latest, _gateHeld);
    if (_sent == frame) return;
    _operation = _send(_lease!, frame).whenComplete(() {
      _operation = null;
      // A release during an in-flight write should follow its reply immediately.
      if (_gateHeld != (_sent?.$2 ?? false)) _flush();
    });
  }

  Future<void> _send(int lease, (OrbitVoltages, bool) frame) async {
    final ((:x, :y, :z), gateHeld) = frame;
    final gate = gateHeld ? 5000 : 0;
    try {
      // An immediate frame replaces the device queue. Keep only the latest
      // pose locally and never enqueue another write while waiting for a reply.
      await _session.writeCvStream(lease, [
        [x, x, y, y, z, z, gate, gate],
      ]);
      if (_status.value == OrbitOutput.live) _sent = frame;
    } catch (_) {
      if (_status.value != OrbitOutput.live) return;
      _cancelOutput();
      _status.value = OrbitOutput.stopping;
      await _release();
      if (_connected) _status.value = OrbitOutput.failed;
    }
  }

  Future<void> stop() {
    _cancelOutput();
    if (!_connected) return Future.value();
    final stopping = _stopping;
    if (stopping != null) return stopping;
    if (_operation == null && _lease == null) {
      _status.value = OrbitOutput.stopped;
      return Future.value();
    }
    _status.value = OrbitOutput.stopping;
    return _stopping = _finishStop().whenComplete(() => _stopping = null);
  }

  Future<void> _finishStop() async {
    await _operation;
    await _release();
    if (_connected) _status.value = OrbitOutput.stopped;
  }

  void _clearSendTimer() {
    _sendTimer?.cancel();
    _sendTimer = null;
  }

  void _cancelOutput() {
    _clearSendTimer();
    _gateHeld = false;
    _sent = null;
    _latest = orbitZeroVolts;
  }

  Future<void> _release() async {
    final lease = _lease;
    _lease = null;
    if (lease != null && _connected) {
      await _session.releaseCvStreamOrDisconnect(lease);
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await stop();
    await _disconnect.cancel();
    _status.dispose();
  }
}
