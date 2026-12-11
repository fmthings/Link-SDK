import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';

/// Enumerates Link endpoints and bridges the native USB connection.
///
/// Use [UsbMidiControlTransport] to open, exchange with, and close an endpoint.
/// Direct backend calls bypass its connection ownership checks.
class UsbMidiControlBackend {
  const UsbMidiControlBackend();
  MethodChannel get channel => const MethodChannel('fm_link/usb_control');
  Future<List<DiscoveredDevice>> devices() async {
    if (!Platform.isMacOS &&
        !Platform.isIOS &&
        !Platform.isAndroid &&
        !Platform.isWindows) {
      throw UnsupportedError(
        'USB is not supported on this platform. Use Bluetooth.',
      );
    }
    final values = await channel.invokeListMethod<Object?>('devices') ?? [];
    return values.map((value) {
      final row = Map<String, Object?>.from(value as Map);
      return DiscoveredDevice(row['id'] as String, row['name'] as String, null);
    }).toList();
  }

  Future<void> open(String path) =>
      channel.invokeMethod<void>('open', {'path': path});
  Future<Uint8List> exchange(Uint8List bytes) async {
    final response = await channel.invokeMethod<Uint8List>('exchange', bytes);
    if (response == null) throw StateError('Empty response from USB');
    return response;
  }

  Future<bool> get connected async =>
      await channel.invokeMethod<bool>('connected') ?? false;
  Future<void> close() => channel.invokeMethod<void>('close');
}

class UsbMidiControlTransport implements UsbMidiTransport {
  UsbMidiControlTransport(
    this.path, {
    this.backend = const UsbMidiControlBackend(),
  });
  final String path;
  final UsbMidiControlBackend backend;
  // The plugin has one native connection behind the engine's method channel.
  static UsbMidiControlTransport? _owner;
  final _disconnected = StreamController<void>.broadcast();
  Timer? _timer;
  Future<void>? _opening;
  Future<void>? _closing;
  int _generation = 0;
  @override
  Stream<void> get disconnected => _disconnected.stream;
  @override
  Future<void> connect() async {
    if (_owner != null)
      throw StateError('A USB Control connection is already in use');
    _owner = this;
    final generation = ++_generation;
    final opening = _opening = Future.microtask(() => backend.open(path));
    try {
      await opening;
    } catch (_) {
      if (generation == _generation) _owner = null;
      rethrow;
    } finally {
      _opening = null;
    }
    if (generation != _generation) throw StateError('Connection closed');
    _watch(generation);
  }

  void _watch(int generation) {
    final background = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.paused || AppLifecycleState.hidden => true,
      _ => false,
    };
    _timer = Timer(
      background
          ? const Duration(seconds: 2)
          : const Duration(milliseconds: 500),
      () async {
        try {
          final connected = await backend.connected;
          if (generation != _generation) return;
          if (!connected) {
            await close();
            return;
          }
          _watch(generation);
        } catch (_) {
          if (generation == _generation) await close().onError((_, _) {});
        }
      },
    );
  }

  @override
  Future<Uint8List> exchange(Uint8List request) async {
    if (_timer == null) throw StateError('USB not connected');
    final generation = _generation;
    final Uint8List response;
    try {
      response = await backend.exchange(request);
    } catch (_) {
      if (generation == _generation) await close().onError((_, _) {});
      rethrow;
    }
    if (generation != _generation) throw StateError('Connection closed');
    return response;
  }

  @override
  Future<void> close() {
    if (_owner != this) return Future.value();
    return _closing ??= _close();
  }

  Future<void> _close() async {
    _generation++;
    _timer?.cancel();
    _timer = null;
    try {
      await _opening?.onError((_, _) {});
      await backend.close();
    } finally {
      _owner = null;
      _closing = null;
      _disconnected.add(null);
    }
  }
}
