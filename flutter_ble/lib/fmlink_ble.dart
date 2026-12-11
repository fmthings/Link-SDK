import 'dart:async';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';

import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:fmlink_sdk/fmlink_protocol.dart';

class BleDiscovery {
  final _attached = StreamController<DiscoveredDevice>.broadcast();
  int _scanGeneration = 0;

  static DiscoveredDevice _describe(BleDevice device) =>
      DiscoveredDevice(device.deviceId, device.name ?? 'FM Link', device.rssi);

  Stream<DiscoveredDevice> get devices => Stream.multi((stream) {
    final radio = UniversalBle.scanStream
        .where((device) => device.services.contains(controlServiceUuid))
        .map(_describe)
        .listen(stream.add, onError: stream.addError);
    final attached = _attached.stream.listen(stream.add);
    stream.onCancel = () async {
      await radio.cancel();
      await attached.cancel();
    };
  });

  Future<void> start() async {
    final generation = ++_scanGeneration;
    await UniversalBle.requestPermissions();
    final availability = await UniversalBle.getBluetoothAvailabilityState();
    if (generation != _scanGeneration) return;
    if (availability != AvailabilityState.poweredOn) {
      throw StateError('Enable Bluetooth and try again');
    }
    await UniversalBle.startScan(
      scanFilter: ScanFilter(withServices: [controlServiceUuid]),
    );
    unawaited(_findAttached(generation));
  }

  Future<Iterable<DiscoveredDevice>> attachedDevices() async =>
      (await UniversalBle.getSystemDevices(withServices: [controlServiceUuid]))
          .map(_describe);

  Future<void> _findAttached(int generation) async {
    try {
      // An OS MIDI driver can already hold the physical link to FM Link.
      final devices = await attachedDevices();
      if (generation != _scanGeneration) return;
      for (final device in devices) {
        _attached.add(device);
      }
    } catch (_) {
      // Platforms without connected-device discovery can still scan normally.
    }
  }

  Future<void> stop() {
    _scanGeneration++;
    return UniversalBle.stopScan();
  }
}

/// Owns one GATT connection. Create a new transport after closing this one.
class BleControlTransport implements ControlTransport, WifiCredentialSecurity {
  BleControlTransport(String deviceId)
    : _device = BleDevice(deviceId: deviceId, name: null);
  final BleDevice _device;
  final _disconnected = StreamController<void>.broadcast();
  final _assembler = FragmentAssembler();
  BleCharacteristic? _rx;
  BleCharacteristic? _tx;
  StreamSubscription<Uint8List>? _values;
  StreamSubscription<bool>? _connection;
  Completer<Uint8List>? _pending;
  int _message = 0;
  int _pdu = 20;
  bool _connected = false;
  Future<void>? _opening;
  Future<void>? _closing;
  @override
  Stream<void> get disconnected => _disconnected.stream;
  @override
  Future<void> connect() async {
    if (_closing != null || _opening != null || _connection != null) {
      throw StateError('Use a new BLE transport for each connection');
    }
    final opening = _opening = _open();
    try {
      await opening;
      if (_closing != null || !_connected) {
        throw StateError('Bluetooth connection closed');
      }
    } catch (_) {
      await close().onError((_, _) {});
      rethrow;
    } finally {
      _opening = null;
    }
  }

  Future<void> _open() async {
    _connection = _device.connectionStream.listen((connected) {
      if (!connected && _connected) {
        _lost();
      }
    });
    await _device.connect();
    _connected = true;
    final service = await _device.getService(
      controlServiceUuid,
      preferCached: false,
    );
    _rx = service.getCharacteristic(controlRxUuid);
    _pdu = 20;
    try {
      final mtu = await UniversalBle.requestMtu(
        _device.deviceId,
        247,
        timeout: const Duration(seconds: 2),
      );
      _pdu = (mtu - 3).clamp(20, 244);
    } catch (_) {
      // Fragment at the minimum ATT MTU if negotiation is unavailable.
    }
    final tx = service.getCharacteristic(controlTxUuid);
    _values = tx.onValueReceived.listen(
      (bytes) {
        final pending = _pending;
        if (pending == null ||
            pending.isCompleted ||
            bytes.length < 4 ||
            ByteData.sublistView(bytes).getUint16(2, Endian.little) !=
                _message) {
          return;
        }
        try {
          final result = _assembler.push(bytes);
          if (result != null) pending.complete(result);
        } catch (error, stack) {
          pending.completeError(error, stack);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (_pending != null && !_pending!.isCompleted) {
          _pending!.completeError(error, stack);
        }
      },
    );
    await tx.indications.subscribe();
    _tx = tx;
  }

  void _lost() {
    if (!_connected) return;
    _connected = false;
    _assembler.reset();
    final pending = _pending;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(
        StateError('Bluetooth disconnected. Please reconnect'),
      );
    }
    _disconnected.add(null);
  }

  @override
  Future<Uint8List> exchange(Uint8List request) async {
    if (!_connected || _rx == null) throw StateError('Bluetooth not connected');
    if (_pending != null) throw StateError('BLE transaction already active');
    _message = _message % 65535 + 1;
    _assembler.reset();
    final pending = Completer<Uint8List>();
    _pending = pending;
    final clock = Stopwatch()..start();
    // Install the error handler before writes: disconnect can occur during a write.
    final response = pending.future.timeout(const Duration(seconds: 5));
    var sent = false;
    response.ignore(); // The same future is awaited after all fragments are written.
    try {
      for (final fragment in fragmentFrame(request, _message, _pdu)) {
        if (!_connected) throw StateError('Bluetooth disconnected');
        final remaining = const Duration(seconds: 5) - clock.elapsed;
        if (remaining <= Duration.zero) {
          throw TimeoutException('BLE request timed out');
        }
        await _rx!.write(fragment, withResponse: true, timeout: remaining);
      }
      sent = true;
      return await response;
    } catch (error) {
      if (sent &&
          error is TimeoutException &&
          switch (request[5]) {
            ControlCommand.getStatusSnapshot ||
            ControlCommand.getUsbStatus ||
            ControlCommand.getBleMidiStatus ||
            ControlCommand.getLinkStatus ||
            ControlCommand.getOutputActivity ||
            ControlCommand.getOtaStatus => true,
            _ => false,
          }) {
        rethrow;
      }
      // A write may already have been applied. Close and require resynchronization.
      try {
        await close();
      } catch (_) {
        /* Keep the original transaction error. */
      }
      rethrow;
    } finally {
      if (!pending.isCompleted) {
        pending.completeError(StateError('Transaction ended'));
      }
      _pending = null;
      _assembler.reset();
    }
  }

  @override
  Future<bool> secureWifiCredentials() async {
    try {
      final characteristic = await _device.getCharacteristic(
        wifiSecurityUuid,
        service: controlServiceUuid,
      );
      // Reading this characteristic lets the OS negotiate link encryption.
      final value = await characteristic.read(
        timeout: const Duration(seconds: 30),
      );
      return value.length == 1 && value.single == 1;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    await _opening?.onError((_, _) {});
    if (_connection == null) return;
    final tx = _connected ? _tx : null;
    _lost();
    _rx = null;
    _tx = null;
    await _values?.cancel();
    _values = null;
    await _connection?.cancel();
    _connection = null;
    if (tx != null) {
      try {
        await tx.indications.unsubscribe(timeout: const Duration(seconds: 2));
      } catch (_) {
        // The radio link may have dropped before this subscription was removed.
      }
    }
    await _device.disconnect();
  }
}
