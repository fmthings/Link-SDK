import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';

enum ThereminOutput {
  stopped,
  claiming,
  live,
  stopping,
  disconnected,
  unsupported,
  busy,
  failed,
}

class ThereminPlayer {
  ThereminPlayer(this._session, this._readFrame) {
    _disconnect = _session.disconnected.listen((_) {
      _lease = null;
      _cancelTimer();
      _status.value = ThereminOutput.disconnected;
    });
  }

  static const _period = Duration(milliseconds: 20);
  final CvStreamSession _session;
  final List<int> Function() _readFrame;
  final _status = ValueNotifier(ThereminOutput.stopped);
  ValueListenable<ThereminOutput> get status => _status;

  late final StreamSubscription<void> _disconnect;
  Timer? _timer;
  Future<void>? _operation, _stopping;
  int? _lease;
  List<int>? _sent;
  bool _disposed = false;

  bool get _connected => _status.value != ThereminOutput.disconnected;

  Future<void> start() async {
    if (_disposed ||
        !_connected ||
        _stopping != null ||
        _operation != null ||
        _status.value == ThereminOutput.live) {
      return;
    }
    _sent = null;
    _status.value = ThereminOutput.claiming;
    await (_operation = _claim().whenComplete(() => _operation = null));
    _flush();
  }

  Future<void> _claim() async {
    var claimPending = false;
    try {
      final status = await _session.getCvStreamStatus();
      if (_status.value != ThereminOutput.claiming) return;
      if (status == null) {
        _status.value = ThereminOutput.unsupported;
        return;
      }
      if (status.stream.lease != 0) {
        _status.value = ThereminOutput.busy;
        return;
      }
      claimPending = true;
      final receipt = await _session.claimCvStream(0xff);
      if (!_connected) return;
      _lease = receipt.lease;
      if (_status.value != ThereminOutput.claiming) return;

      _status.value = ThereminOutput.live;
    } catch (error) {
      if (!_connected) return;
      if (claimPending && error is! CommandException) {
        await _session.releaseCvStreamOrDisconnect(null);
      }
      if (_status.value == ThereminOutput.claiming) {
        _status.value = error is CommandException && error.status == 4
            ? ThereminOutput.busy
            : ThereminOutput.failed;
      }
    }
  }

  void inputChanged() {
    if (_status.value != ThereminOutput.live) return;
    _timer ??= Timer.periodic(_period, (_) => _flush());
  }

  void _flush() {
    final lease = _lease;
    if (_status.value != ThereminOutput.live ||
        lease == null ||
        _operation != null) {
      return;
    }
    _cancelTimer();
    final frame = _readFrame();
    if (listEquals(frame, _sent)) return;
    _operation = _send(lease, frame).whenComplete(() => _operation = null);
  }

  Future<void> _send(int lease, List<int> frame) async {
    try {
      // One immediate frame updates all channels and replaces the device queue.
      // Sample the performer again only when the current write has replied.
      await _session.writeCvStream(lease, [frame]);
      if (_status.value == ThereminOutput.live) _sent = frame;
    } catch (_) {
      if (_status.value != ThereminOutput.live) return;
      _cancelTimer();
      _status.value = ThereminOutput.stopping;
      await _release();
      if (_connected && _stopping == null) {
        _status.value = ThereminOutput.failed;
      }
    }
  }

  Future<void> stop() {
    _cancelTimer();
    if (!_connected) return Future.value();
    final stopping = _stopping;
    if (stopping != null) return stopping;
    if (_operation == null && _lease == null) {
      _status.value = ThereminOutput.stopped;
      return Future.value();
    }
    _status.value = ThereminOutput.stopping;
    return _stopping = _finishStop().whenComplete(() => _stopping = null);
  }

  Future<void> _finishStop() async {
    await _operation;
    await _release();
    if (_connected) _status.value = ThereminOutput.stopped;
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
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
