import 'dart:async';
import 'dart:typed_data';

import '../models/cv_assignment.dart';
import '../models/cv_stream.dart';
import '../models/device.dart';
import '../models/device_preset.dart';
import '../models/midi_monitor.dart';
import '../protocol/control_codec.dart';
import '../transport/control_transport.dart';

class CommandException implements Exception {
  const CommandException(this.status, this.body);
  final int status;
  final Map<int, Object> body;
  @override
  String toString() => switch (status) {
    3 => 'Configuration changed elsewhere. Current values loaded; review and retry.',
    4 => 'Device busy. Disconnect other clients or try later.',
    6 => 'Connection not ready. Hold the module button for discovery and reconnect.',
    8 => 'Device restarted. Please reconnect.',
    5 => 'Save failed. Check device storage.',
    7 =>
      'Device rejected request. Accept the Bluetooth pairing prompt and retry.',
    _ => 'Device returned error $status',
  };
}

enum OtaPhase {
  idle, checking, ready, writing, rebooting, failed, current;

  bool get inProgress => this == checking || this == writing || this == rebooting;
}

typedef OtaStatus = ({
  OtaPhase phase,
  int bytes,
  int size,
  int error,
  String version,
});

enum CvCalibrationAction { begin, measure, save, cancel }

/// Borrowed access to CV output on an established Control connection.
///
/// The host owns the connection. The player owns its output lease until it
/// stops, fails, or receives a disconnect.
abstract interface class CvStreamSession {
  Stream<void> get disconnected;
  Future<CvStreamStatus?> getCvStreamStatus();
  Future<CvStreamReceipt> claimCvStream(int outputMask);
  Future<CvStreamReceipt> writeCvStream(
    int lease,
    List<List<int>> frames, {
    int startUs = 0,
    int intervalUs = 0,
  });
  Future<void> releaseCvStream(int lease);

  /// Finish a known claim, or query this connection's lease if its claim reply
  /// was lost. Call only for a claim owned by this player. A failed cleanup can
  /// close the host's connection.
  Future<void> releaseCvStreamOrDisconnect(int? lease);
}

/// Owns a transport, serializes Control requests, and correlates replies.
///
/// Await [connectAndIdentify] before issuing commands. Await [close] when done.
/// When reconnecting after a failure, use a new session and transport. A
/// reusable custom transport may be opened again following a completed close.
class DeviceSession implements CvStreamSession {
  DeviceSession(this.transport);
  final ControlTransport transport;
  @override
  Stream<void> get disconnected => transport.disconnected;
  int? _sessionId;
  var _requestId = 1, _generation = 0;
  var _active = false;
  var _supportsOutputActivity = true;
  bool? _supportsHid;
  bool? _supportsCvVoltageRange, _supportsCvVoices;
  bool _supportsMonitorFilter = true;
  int? _usbIdentity;
  int _usbPortCount = 0;
  final _unsupportedStatusCommands = <int>{};
  bool get supportsCvVoices => _supportsCvVoices == true;
  bool get supportsCvVoltageRange => _supportsCvVoltageRange == true;
  Future<void> _tail = Future.value();
  int _pendingTransactions = 0;
  bool get hasPendingTransactions => _pendingTransactions != 0;
  StreamSubscription<void>? _disconnect;
  Future<void>? _closing;

  Future<void> connect() async {
    if (_disconnect != null || _closing != null) {
      throw StateError('A device session is already open or closing');
    }
    final generation = ++_generation;
    _sessionId = null;
    _requestId = 1;
    _supportsOutputActivity = true;
    _supportsCvVoltageRange = null;
    _supportsHid = null;
    _supportsMonitorFilter = true;
    _unsupportedStatusCommands.clear();
    _usbIdentity = null;
    _supportsCvVoices = null;
    final disconnect = _disconnect = transport.disconnected.listen((_) {
      _generation++;
      _active = false;
      _sessionId = null;
    });
    try {
      await transport.connect();
      if (generation != _generation) throw StateError('Connection closed');
      _active = true;
    } catch (_) {
      if (identical(disconnect, _disconnect)) await close().onError((_, _) {});
      rethrow;
    }
  }

  /// Opens the transport and establishes the Control session.
  ///
  /// Enable [waitForApproval] for BLE. When the module requests a button
  /// press, [onApprovalWait] reports when the prompt starts and ends.
  /// A failed handshake closes the connection.
  Future<DeviceInfo> connectAndIdentify({
    bool waitForApproval = false,
    Duration approvalTimeout = const Duration(seconds: 30),
    void Function(bool waiting)? onApprovalWait,
  }) async {
    final generation = _generation + 1;
    await connect();
    final connection = _disconnect;
    final elapsed = Stopwatch()..start();
    var waiting = false;
    try {
      while (_active && generation == _generation) {
        try {
          return await getDeviceInfo();
        } on CommandException catch (error) {
          if (!waitForApproval || error.status != 7 || error.body[0] != true) {
            rethrow;
          }
          if (elapsed.elapsed >= approvalTimeout) {
            throw StateError(
              'Module confirmation timed out. Connect again to retry.',
            );
          }
          if (!waiting) {
            waiting = true;
            onApprovalWait?.call(true);
          }
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
      throw StateError('Connection lost. Please reconnect');
    } catch (_) {
      if (identical(connection, _disconnect)) {
        await close().onError((_, _) {});
      }
      rethrow;
    } finally {
      if (waiting) onApprovalWait?.call(false);
    }
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    if (!_active) {
      return Future.error(StateError('Connection lost. Please reconnect'));
    }
    final generation = _generation;
    _pendingTransactions++;
    final result = _tail.then((_) async {
      if (!_active || generation != _generation) {
        throw StateError('Connection lost. Please reconnect');
      }
      return action();
    }).whenComplete(() {
      _pendingTransactions--;
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<Map<int, Object>> _request(int command, Map<int, Object> body) =>
      _exchange(command, encodeCbor(body));

  Future<Map<int, Object>> _exchange(int command, Uint8List payload) async {
    final generation = _generation, id = _requestId;
    _requestId = id % 0xffffffff + 1;
    final bytes = await transport.exchange(
      encodeFrame(ControlFrame(1, command, 0, id, payload)),
    );
    if (!_active || generation != _generation) {
      throw StateError('Connection changed. Please reconnect');
    }
    final f = decodeFrame(bytes);
    if (f.kind != 2 || f.command != command || f.requestId != id) {
      throw const ProtocolException('correlation');
    }
    final values = decodeCbor(f.payload);
    if (f.status != 0) {
      if (f.status == 8) {
        _sessionId = null;
      }
      throw CommandException(f.status, values);
    }
    return values;
  }

  Future<DeviceInfo> _info() async {
    final info = DeviceInfo.fromMap(
      await _request(ControlCommand.getDeviceInfo, {}),
    );
    if (transport is UsbMidiTransport && info.model != 'FM Link') {
      throw const FormatException('Unexpected USB MIDI device.');
    }
    _sessionId = info.sessionId;
    return info;
  }

  Future<DeviceInfo> getDeviceInfo() => _serial(_info);
  Future<DeviceCapabilities> getCapabilities() => _serial(
    () async => DeviceCapabilities.fromMap(
      await _request(ControlCommand.getCapabilities, {}),
    ),
  );
  Future<ConfigSnapshot> getConfig() => _serial(_readConfig);
  Future<ConfigSnapshot> _readConfig() async =>
      ConfigSnapshot.fromMap(await _request(ControlCommand.getConfig, {}));

  Future<(ConfigSnapshot, List<CvAssignment>?)> readPresetConfiguration() =>
      _serial(() async => (await _readConfig(), await _readCvAssignments()));

  Future<ConfigSnapshot> applyPreset(DevicePreset preset) => _serial(() async {
    var current = await _readConfig();
    final target = preset.config;
    final schema = current.schemaVersion;
    final routingChanged =
        current.midiInputs != target.midiInputs ||
        current.clockSource != target.clockSource ||
        current.outputs != target.outputs ||
        current.midiClockOut != target.midiClockOut;
    final bufferChanged = current.bleBufferMs != target.bleBufferMs;
    final snapChanged = current.linkSnap != target.linkSnap;
    final bpmChanged = current.internalBpm != target.internalBpm;
    final ratioChanged = current.clockRatio != target.clockRatio;
    final legacyInput =
        target.clockSource < 3 &&
        target.midiInputs == (1 << target.clockSource) &&
        target.outputs == current.outputs &&
        target.midiClockOut == current.midiClockOut;
    if ((routingChanged && schema < 4 && (schema < 2 || !legacyInput)) ||
        ((target.clockSource == 5 || bpmChanged) && schema < 10) ||
        (target.clockSource == 4 && schema < 7) ||
        (bufferChanged && schema < 3) ||
        (ratioChanged && schema < 8) ||
        (snapChanged && schema < 9)) {
      throw UnsupportedError(
        'This firmware cannot apply the preset’s MIDI or Sync settings.',
      );
    }
    final cv = preset.assignments;
    final existingCv = cv == null ? null : await _readCvAssignments();
    if (cv != null &&
        (existingCv == null ||
            cv.any(
              (a) =>
                  (a.event.isHid && _supportsHid != true) ||
                  (!supportsCvVoices && a.voice != 0) ||
                  (!supportsCvVoltageRange && a.voltageRange != null),
            ))) {
      throw UnsupportedError(
        'This firmware cannot apply the preset’s CV assignments.',
      );
    }

    if (bpmChanged) {
      current = await _writeConfig(ControlCommand.setConfig, current.revision, {12: target.internalBpm});
    }
    if (routingChanged) {
      current = await _writeConfig(
        ControlCommand.setConfig,
        current.revision,
        schema < 4
            ? {3: target.clockSource}
            : {
                5: target.midiInputs,
                6: target.clockSource,
                7: target.outputs,
                8: target.midiClockOut,
              },
      );
    }
    if (bufferChanged) {
      current = await _writeConfig(ControlCommand.setConfig, current.revision, {
        4: target.bleBufferMs,
      });
    }
    if (snapChanged) {
      current = await _writeConfig(ControlCommand.setConfig, current.revision, {
        11: target.linkSnap,
      });
    }
    if (ratioChanged) {
      current = await _writeConfig(ControlCommand.setConfig, current.revision, {
        10: target.clockRatio,
      });
    }
    if (cv != null && existingCv != null) {
      for (var index = 0; index < cv.length; index++) {
        final assignment = cv[index];
        final existing = existingCv[index];
        if (assignment.word != existing.word ||
            assignment.detailWord != existing.detailWord) {
          await _writeCvAssignment(index, assignment);
        }
      }
    }
    return current.dirty
        ? _writeConfig(ControlCommand.saveConfig, current.revision)
        : current;
  });
  Future<OtaStatus?> getOtaStatus() =>
      _optionalStatus(ControlCommand.getOtaStatus, (body) {
        validateFields(body, [int, int, int, int, String]);
        final phase = body[0] as int;
        if (phase < 0 || phase >= OtaPhase.values.length)
          throw const ProtocolException('OTA phase');
        return (
          phase: OtaPhase.values[phase],
          bytes: body[1] as int,
          size: body[2] as int,
          error: body[3] as int,
          version: body[4] as String,
        );
      });

  Future<void> acknowledgeOtaResult() => _serial(() async {
    await _sessionRequest(ControlCommand.getOtaStatus, {0: true});
  });

  Future<void> startOta({required bool install}) => _serial(() async {
    await _secureControlWrite();
    await _sessionRequest(ControlCommand.startOta, {0: install});
  });

  Future<void> uploadUsbFirmware(Uint8List image, void Function(int) progress) =>
      _serial(() async {
        if (image.length < 288 || image.length > 4 * 1024 * 1024 || image.first != 0xe9) {
          throw const FormatException('Select a signed FM Link application .bin.');
        }
        await _request(ControlCommand.usbFirmware, {});
        final packet = Uint8List(256);
        final header = ByteData.sublistView(packet)..setUint32(0, image.length, Endian.little);
        int lastPercent = -1;
        for (int offset = 0; offset < image.length;) {
          final count = (image.length - offset).clamp(1, packet.length - 8);
          header.setUint32(4, offset, Endian.little);
          packet.setRange(8, 8 + count, image, offset);
          await _exchange(ControlCommand.usbFirmware, Uint8List.sublistView(packet, 0, 8 + count));
          offset += count;
          final percent = offset * 100 ~/ image.length;
          if (percent != lastPercent) {
            progress(percent);
            lastPercent = percent;
          }
        }
      });

  Future<({UsbStatus usb, BleMidiStatus ble, LinkStatus link})?> getStatusSnapshot() async {
    final snapshot = await _optionalStatus(ControlCommand.getStatusSnapshot, (body) {
        final flags = body[13];
        if (body.length != 16 || body.keys.any((key) => key < 0 || key > 15) ||
            flags is! int || flags < 0 || flags >> 2 >= BleMidiStatus.values.length) {
          throw const ProtocolException('status snapshot');
        }
        return (
          usb: UsbStatus.fromMap({for (var i = 0; i < 13; i++) i: body[i]!}),
          ble: BleMidiStatus.values[flags >> 2],
          link: LinkStatus.fromMap({0: flags.isOdd, 1: (flags & 2) != 0, 2: body[14]!, 3: body[15]!}),
        );
      });
    if (snapshot != null) await _loadUsbPorts(snapshot.usb);
    return snapshot;
  }

  Future<BleMidiStatus?> getBleMidiStatus() =>
      _optionalStatus(ControlCommand.getBleMidiStatus, BleMidiStatus.fromMap);

  Future<UsbStatus?> getUsbStatus() async {
    final usb = await _optionalStatus(ControlCommand.getUsbStatus, UsbStatus.fromMap);
    await _loadUsbPorts(usb);
    return usb;
  }

  Future<void> _loadUsbPorts(UsbStatus? usb) async {
    if (usb == null || !usb.host || !usb.mounted) {
      _usbIdentity = null;
      return;
    }
    final identity = (usb.vid << 16) | usb.pid;
    if (_usbIdentity != identity) {
      _usbPortCount = await _optionalStatus(ControlCommand.usbMidiPort, (body) {
        validateFields(body, [int]);
        return body[0] as int;
      }) ?? 0;
      _usbIdentity = identity;
    }
    usb.portCount = _usbPortCount;
  }

  Future<void> selectUsbMidiPort(UsbStatus usb, int port) => _serial(() async {
    RangeError.checkValueInInterval(port, 0, usb.portCount - 1);
    await _sessionRequest(ControlCommand.usbMidiPort, {0: port, 1: (usb.vid << 16) | usb.pid});
  });
  Future<LinkStatus?> getLinkStatus() =>
      _optionalStatus(ControlCommand.getLinkStatus, LinkStatus.fromMap);
  Future<List<CvAssignment>?> getCvAssignments() => _serial(_readCvAssignments);

  Future<List<CvAssignment>?> _readCvAssignments() async {
    if (_supportsHid != false) {
      final result = await _readOptional(ControlCommand.getCvHidAssignments,
          (body) => CvAssignment.decode(body, withVoltage: true));
      _supportsHid = result != null;
      if (result != null) {
        _supportsCvVoices = _supportsCvVoltageRange = true;
        return result;
      }
    }
    if (_supportsCvVoices != false) {
      final result = await _readOptional(
        ControlCommand.getCvVoiceAssignments,
        (body) => CvAssignment.decode(body, withVoltage: true),
      );
      _supportsCvVoices = result != null;
      if (result != null) {
        _supportsCvVoltageRange = true;
        return result;
      }
    }
    if (_supportsCvVoltageRange != false) {
      final result = await _readOptional(
        ControlCommand.getCvVoltageAssignments,
        (body) => CvAssignment.decode(body, withVoltage: true),
      );
      _supportsCvVoltageRange = result != null;
      if (result != null) return result;
    }
    return _readOptional(ControlCommand.getCvAssignments, CvAssignment.decode);
  }

  Future<List<CvAssignment>> setCvAssignment(
    int output,
    CvAssignment value, {
    CvAssignment? next,
  }) => _serial(() async {
    RangeError.checkValueInInterval(
      output,
      0,
      CvAssignment.outputCount - (next == null ? 1 : 2),
    );
    if (_supportsCvVoltageRange == null) {
      if (_sessionId == null) await _info();
      await _readCvAssignments();
    }
    return _writeCvAssignment(output, value, next: next);
  });

  Future<List<CvAssignment>> clearCvAssignments() => _serial(() async {
    final current = await _readCvAssignments();
    if (current == null) {
      throw UnsupportedError('CV assignments are unavailable.');
    }
    var confirmed = current;
    for (var i = 0; i < current.length; i += 2) {
      if (current[i].event == CvEvent.unassigned &&
          current[i + 1].event == CvEvent.unassigned) {
        continue;
      }
      confirmed = await _writeCvAssignment(
        i,
        CvAssignment.none,
        next: CvAssignment.none,
      );
    }
    return confirmed;
  });

  Future<({List<int> outputs, List<CvAssignment> assignments})>
  applyLearnedCvNotes(int preferred, List<CvAssignment> assignments) =>
      applyLearnedCvGroup(preferred, assignments);

  Future<({List<int> outputs, List<CvAssignment> assignments})>
  applyLearnedCvGroup(int preferred, List<CvAssignment> assignments) =>
      _serial(() async {
        final current = await _readCvAssignments();
        if (current == null) {
          throw UnsupportedError('CV assignments are unavailable.');
        }

        final free = current.map((a) => a.event == CvEvent.unassigned).toList();
        if (assignments.isNotEmpty && assignments.first.event == CvEvent.hidStick) {
          RangeError.checkValidIndex(preferred, current);
          final [x, y] = assignments;
          if (y.event != CvEvent.hidStick || x.hidDevice != y.hidDevice || x.word == y.word) {
            throw const ProtocolException('stick pair');
          }
          for (var offset = 1; offset < free.length; offset++) {
            final next = (preferred + offset) % free.length;
            if (!free[next]) continue;
            final body = await _sessionRequest(ControlCommand.setCvStickPair, {
              0: preferred, 1: x.word, 3: y.word, 4: x.hidDevice, 5: next,
            });
            return (outputs: [preferred, next], assignments: CvAssignment.decode(body, withVoltage: true));
          }
          return (outputs: <int>[], assignments: current);
        }
        final voices = assignments.length ~/ 2;
        var pairs = <int>[];
        final slots = voices * 2;
        int? block;
        for (var start = 0; start + slots <= free.length; start++) {
          if (!free.skip(start).take(slots).every((slot) => slot)) continue;
          if (start == preferred) {
            block = start;
            break;
          }
          if (block == null ||
              (start <= preferred && preferred < start + slots &&
                  preferred >= block + slots)) {
            block = start;
          }
        }
        if (block != null) {
          pairs = List.generate(voices, (voice) => block! + 2 * voice);
        }

        // The scan from zero finds the maximum number of adjacent pairs.
        // Check the selected jack and its preceding jack first to keep priority.
        for (final start in {preferred, preferred - 1, 0}) {
          if (pairs.length == voices) break;
          if (start != 0 &&
              (start < 0 ||
                  start + 1 >= free.length ||
                  !free[start] ||
                  !free[start + 1])) {
            continue;
          }
          final candidate = <int>[];
          for (final (from, end) in [(start, free.length), (0, start)]) {
            for (var i = from; i + 1 < end && candidate.length < voices; i++) {
              if (free[i] && free[i + 1]) {
                candidate.add(i);
                i++;
              }
            }
          }

          if (candidate.length > pairs.length) pairs = candidate;
        }

        var confirmed = current;
        for (final (voice, output) in pairs.indexed) {
          confirmed = await _writeCvAssignment(
            output,
            assignments[voice * 2],
            next: assignments[voice * 2 + 1],
          );
        }
        return (
          outputs: [for (final output in pairs) ...[output, output + 1]]..sort(),
          assignments: confirmed,
        );
      });

  Future<List<CvAssignment>> _writeCvAssignment(
    int output,
    CvAssignment value, {
    CvAssignment? next,
  }) async {
    if ((value.event.isHid || next?.event.isHid == true) && _supportsHid != true) {
      throw UnsupportedError('USB gamepad mapping requires newer firmware.');
    }
    final withVoltage = supportsCvVoltageRange;
    if (!supportsCvVoices && (value.voice != 0 || (next?.voice ?? 0) != 0)) {
      throw UnsupportedError('CV voice allocation requires newer firmware.');
    }
    final range = value.detailWord, nextRange = next?.detailWord;
    if (!withVoltage && (range != 0 || (nextRange ?? 0) != 0)) {
      throw UnsupportedError('CV voltage range requires newer firmware.');
    }
    return CvAssignment.decode(
      await _sessionRequest(
        _supportsHid == true ? ControlCommand.setCvHidAssignment : supportsCvVoices
            ? ControlCommand.setCvVoiceAssignment
            : withVoltage
            ? ControlCommand.setCvVoltageAssignment
            : ControlCommand.setCvAssignment,
        {
          0: output,
          1: value.word,
          if (next != null) 3: next.word,
          if (withVoltage) 4: range,
          if (withVoltage && nextRange != null) 5: nextRange,
        },
      ),
      withVoltage: withVoltage,
    );
  }

  Future<({int token, int step})> calibrateCv(
    CvCalibrationAction action, {
    int? token,
    int? step,
    int? measuredMv,
  }) => _serial(() async {
    final body = await _sessionRequest(ControlCommand.cvCalibration, {
      0: action.index,
      1: ?token,
      3: ?step,
      4: ?measuredMv,
    });
    validateFields(body, [int, int]);
    final nextToken = body[0] as int;
    final nextStep = body[1] as int;
    if (nextToken <= 0 ||
        (token != null && token != nextToken) ||
        nextStep < 0 ||
        nextStep > CvAssignment.outputCount * 3 ||
        (step != null && nextStep != step + 1)) {
      throw const ProtocolException('calibration progress');
    }
    return (token: nextToken, step: nextStep);
  });

  @override
  Future<CvStreamStatus?> getCvStreamStatus() =>
      _optionalStatus(ControlCommand.cvStream, decodeCvStreamStatus, {0: 0});

  @override
  Future<CvStreamReceipt> claimCvStream(int outputMask) =>
      _serial(() => _cvStreamWrite({0: 1, 1: outputMask}));

  /// Channels are ordered by the active output mask, low to high.
  /// A single frame with zero start and interval replaces the pending queue.
  @override
  Future<CvStreamReceipt> writeCvStream(
    int lease,
    List<List<int>> frames, {
    int startUs = 0,
    int intervalUs = 0,
  }) => _serial(() {
    const hex = '0123456789abcdef';
    final channels = frames.firstOrNull?.length ?? 0;
    if (channels < 1 || channels > 8) {
      throw const ProtocolException('cv_stream_samples');
    }
    final samples = Uint8List(frames.length * channels * 4);
    var offset = 0;
    for (final frame in frames) {
      if (frame.length != channels) {
        throw const ProtocolException('cv_stream_samples');
      }
      for (final mv in frame) {
        if (mv < -5000 || mv > 5000) {
          throw const ProtocolException('cv_stream_samples');
        }
        for (var shift = 12; shift >= 0; shift -= 4) {
          samples[offset++] = hex.codeUnitAt((mv >> shift) & 0xf);
        }
      }
    }
    return _cvStreamWrite({
      0: 2,
      1: lease,
      3: startUs,
      4: intervalUs,
      5: String.fromCharCodes(samples),
    });
  });

  @override
  Future<void> releaseCvStream(int lease) => _serial(() async {
    await _cvStreamWrite({0: 3, 1: lease});
  });

  @override
  Future<void> releaseCvStreamOrDisconnect(int? lease) async {
    try {
      lease ??= (await getCvStreamStatus())?.stream.lease;
      if (lease != null && lease != 0) await releaseCvStream(lease);
    } catch (_) {
      await close();
    }
  }

  Future<CvStreamReceipt> _cvStreamWrite(Map<int, Object> fields) async {
    final body = await _sessionRequest(ControlCommand.cvStream, fields);
    validateFields(body, [int, int, int]);
    return decodeCvStreamReceipt(body);
  }

  Future<T?> _optionalStatus<T>(
    int command,
    T Function(Map<int, Object>) decode, [
    Map<int, Object> fields = const {},
  ]) => _serial(() async {
    if (_unsupportedStatusCommands.contains(command)) return null;
    final result = await _readOptional(command, decode, fields);
    if (result == null) _unsupportedStatusCommands.add(command);
    return result;
  });

  Future<T?> _readOptional<T>(
    int command,
    T Function(Map<int, Object>) decode, [
    Map<int, Object> fields = const {},
  ]) async {
    try {
      return decode(await _request(command, fields));
    } on CommandException catch (e) {
      if (e.status == 2) return null;
      rethrow;
    }
  }

  Future<T> _waitForWifi<T>(
    Future<T> Function() request,
    Stopwatch elapsed,
    bool Function()? cancelled,
  ) async {
    void checkScanWindow() {
      if (cancelled?.call() == true) throw StateError('Wi-Fi scan cancelled');
      if (elapsed.elapsed >= const Duration(seconds: 7)) {
        throw TimeoutException('Wi-Fi scan timed out');
      }
    }

    while (true) {
      try {
        final result = await _serial(() {
          checkScanWindow();
          return request();
        });
        checkScanWindow();
        return result;
      } on CommandException catch (e) {
        if (e.status != 4) rethrow;
        checkScanWindow();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }

  /// Null means this firmware only supports manual UART provisioning.
  Future<List<WifiNetwork>> scanWifi({bool Function()? cancelled}) async {
    final elapsed = Stopwatch()..start();
    final Map<int, Object> started;
    try {
      started = await _waitForWifi(
        () => _sessionRequest(ControlCommand.startWifiScan, {}),
        elapsed,
        cancelled,
      );
    } on CommandException catch (e) {
      if (e.status != 2) rethrow;
      throw UnsupportedError('Update firmware to configure Wi-Fi');
    }
    validateFields(started, [int]);
    final id = started[0] as int;
    final networks = <WifiNetwork>[];
    var offset = 0;
    do {
      final page = await _waitForWifi(
        () => _request(ControlCommand.getWifiScan, {0: id, 1: offset}),
        elapsed,
        cancelled,
      );
      validateFields(page, [
        int,
        for (var i = 1; i < page.length; i += 3) ...[String, int, bool],
      ]);
      for (var i = 1; i < page.length; i += 3) {
        networks.add(
          WifiNetwork(
            page[i] as String,
            page[i + 1] as int,
            page[i + 2] as bool,
          ),
        );
      }
      final next = page[0] as int;
      if (next != 0 && (next <= offset || next > 24)) {
        throw const ProtocolException('wifi scan cursor');
      }
      offset = next;
    } while (offset != 0);
    return networks;
  }

  Future<void> _secureControlWrite() async {
    final channel = transport;
    if (channel is WifiCredentialSecurity &&
        !await (channel as WifiCredentialSecurity).secureWifiCredentials()) {
      throw const CommandException(7, {});
    }
  }

  Future<void> disconnectWifi() => _serial(() async {
    await _secureControlWrite();
    await _sessionRequest(ControlCommand.setWifi, {0: false});
  });

  Future<void> saveWifi(String ssid, String password) => _serial(() async {
    await _secureControlWrite();
    await _sessionRequest(ControlCommand.setWifi, {0: ssid, 1: password});
  });

  Future<ConfigSnapshot> setMidiInput(int source, int revision) =>
      _setConfigValue(3, source, 0, 2, revision);
  Future<ConfigSnapshot> setBleBuffer(int milliseconds, int revision) =>
      _setConfigValue(4, milliseconds, 0, 250, revision);
  Future<ConfigSnapshot> setLinkSnap(bool enabled, int revision) => _serial(
    () => _writeConfig(ControlCommand.setConfig, revision, {11: enabled}),
  );
  Future<ConfigSnapshot> setClockRatio(int ratio, int revision) => _serial(() {
    if (!clockOutputRatios.contains(ratio)) {
      throw const ProtocolException('argument');
    }
    return _writeConfig(ControlCommand.setConfig, revision, {10: ratio});
  });
  Future<ConfigSnapshot> setInternalBpm(int bpm, int revision) =>
      _setConfigValue(12, bpm, 20, 300, revision);
  Future<ConfigSnapshot> setUsbRole(int role, int revision) =>
      _setConfigValue(9, role, 1, 3, revision);
  Future<ConfigSnapshot> reboot(int revision) =>
      _serial(() => _writeConfig(ControlCommand.reboot, revision));
  Future<ConfigSnapshot> saveConfig(int revision) =>
      _serial(() => _writeConfig(ControlCommand.saveConfig, revision));

  Future<ConfigSnapshot> _setConfigValue(
    int key,
    int value,
    int min,
    int max,
    int revision,
  ) => _serial(() {
    if (value < min || value > max) throw const ProtocolException('argument');
    return _writeConfig(ControlCommand.setConfig, revision, {key: value});
  });

  Future<ConfigSnapshot> setRouting(
    int inputs,
    int clockSource,
    int outputs,
    bool midiClockOut,
    int revision,
  ) => _serial(() {
    if (inputs < 0 ||
        inputs > 7 ||
        clockSource < 0 ||
        clockSource > 5 ||
        outputs < 0 ||
        (outputs & ~14) != 0) {
      throw const ProtocolException('argument');
    }
    return _writeConfig(ControlCommand.setConfig, revision, {
      5: inputs,
      6: clockSource,
      7: outputs,
      8: midiClockOut,
    });
  });

  Future<Map<int, Object>> _sessionRequest(
    int command,
    Map<int, Object> fields,
  ) async {
    final session = _sessionId ?? (await _info()).sessionId;
    return _request(command, {...fields, 2: session});
  }

  Future<ConfigSnapshot> _writeConfig(
    int command,
    int revision, [
    Map<int, Object> fields = const {},
  ]) async {
    if (revision < 0 || revision > 0xffffffff) {
      throw const ProtocolException('argument');
    }
    return ConfigSnapshot.fromMap(
      await _sessionRequest(command, {0: revision, ...fields}),
    );
  }

  Future<int> _readMidiActivity() async {
    final body = await _request(ControlCommand.getMidiActivity, {});
    validateFields(body, [int]);
    return _validateMidiMask(body[0] as int);
  }

  int _validateMidiMask(int mask) {
    if (mask < 0 || mask > 0x3f) {
      throw const ProtocolException('activity_mask');
    }
    return mask;
  }

  Future<int> getMidiActivity() => _serial(_readMidiActivity);

  Future<({int midi, int cv})> getOutputActivity() => _serial(() async {
    if (_supportsOutputActivity) {
      try {
        final body = await _request(ControlCommand.getOutputActivity, {});
        validateFields(body, [int, int]);
        final cv = body[1] as int;
        if (cv < 0 || cv > 0xffffffff) {
          throw const ProtocolException('cv_activity_mask');
        }
        for (var i = 0; i < CvAssignment.outputCount; i++) {
          if (((cv >> (4 * i)) & 0xf) >= CvEvent.values.length) {
            throw const ProtocolException('cv_activity_mask');
          }
        }
        return (midi: _validateMidiMask(body[0] as int), cv: cv);
      } on CommandException catch (error) {
        if (error.status != 2) rethrow;
        _supportsOutputActivity = false;
      }
    }
    return (midi: await _readMidiActivity(), cv: 0);
  });

  Future<int?> beginPadLearn() => _serial(() async {
    if (_supportsHid == false) return null;
    try {
      Map<int, Object> body;
      try {
        body = await _sessionRequest(ControlCommand.padLearn, {0: 3, 1: 0});
      } on CommandException catch (error) {
        if (error.status != 1) rethrow;
        body = await _sessionRequest(ControlCommand.padLearn, {0: 1, 1: 0});
      }
      validateFields(body, [int]);
      return body[0] as int;
    } on CommandException catch (e) {
      if (e.status != 2) rethrow;
      _supportsHid = false;
      return null;
    }
  });

  Future<void> endPadLearn(int token) => _serial(() async {
    await _sessionRequest(ControlCommand.padLearn, {0: 0, 1: token});
  });

  Future<MidiMonitorBatch> readMidiMonitor(
    int cursor, {
    int limit = 6,
    MidiMonitorFilter filter = MidiMonitorFilter.all,
    int? padToken,
  }) => _serial(() async {
    if (cursor < 0 || cursor > 0xffffffff || limit < 0 || limit > 6) {
      throw const ProtocolException('argument');
    }
    final fields = {0: cursor, 1: limit};
    if (_supportsMonitorFilter && filter != MidiMonitorFilter.all) {
      try {
        return MidiMonitorBatch.fromMap(
          await _sessionRequest(ControlCommand.getMidiMonitor, {
            ...fields,
            3: filter.index,
            if (padToken != null) 4: padToken,
          }),
          allowHid: padToken != null,
        );
      } on CommandException catch (e) {
        if (e.status != 1) rethrow;
        _supportsMonitorFilter = false;
      }
    }
    return MidiMonitorBatch.fromMap(
      await _sessionRequest(ControlCommand.getMidiMonitor, fields),
    );
  });

  Future<void> close() =>
      _closing ??= _close().whenComplete(() => _closing = null);

  Future<void> _close() async {
    _generation++;
    _active = false;
    _sessionId = null;
    await _disconnect?.cancel();
    _disconnect = null;
    await transport.close();
  }
}
