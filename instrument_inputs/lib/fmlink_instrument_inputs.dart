/// Native instrument sensor streams.
library;

import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart'
    show EventChannel, MethodChannel, MissingPluginException, PlatformException;
import 'package:fmlink_apps/fmlink_apps.dart';

export 'package:fmlink_apps/fmlink_apps.dart'
    show
        FluteBreath,
        OrbitLandscape,
        OrbitRotation,
        OrbitSample,
        ThereminDepthFrame;

enum InstrumentInput { orbit, shaker, flute, theremin }

abstract final class InstrumentInputs {
  static const _capabilities = MethodChannel('fm_link/instrument_inputs');
  static const _depthCapabilities = MethodChannel(
    'fm_link/theremin_capabilities',
  );
  static const _orbit = EventChannel('fm_link/orbit_motion');
  static const _shaker = EventChannel('fm_link/shaker_motion');
  static const _flute = EventChannel('fm_link/flute_breath');
  static const _depth = EventChannel('fm_link/theremin_depth');

  /// Lists the inputs advertised for this device without starting capture.
  static Future<Set<InstrumentInput>> available() async {
    final platform = defaultTargetPlatform;
    if (platform != TargetPlatform.iOS && platform != TargetPlatform.android) {
      return {};
    }
    final inputs = platform == TargetPlatform.iOS
        ? {InstrumentInput.orbit, InstrumentInput.shaker, InstrumentInput.flute}
        : await _androidInputs();
    if (await supportsTheremin()) inputs.add(InstrumentInput.theremin);
    return inputs;
  }

  static Future<Set<InstrumentInput>> _androidInputs() async {
    try {
      final names =
          await _capabilities.invokeListMethod<String>('available') ?? [];
      final available = names.map((name) => name.toLowerCase()).toSet();
      return InstrumentInput.values
          .where((input) => available.contains(input.name))
          .toSet();
    } on PlatformException {
      return {};
    } on MissingPluginException {
      return {};
    }
  }

  /// Checks for a front-facing depth camera without requesting permission.
  static Future<bool> supportsTheremin() async {
    try {
      return await _depthCapabilities.invokeMethod<bool>('hasTrueDepth') ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Stream<OrbitSample> orbitSamples() =>
      _orbit.receiveBroadcastStream().map((event) {
        if (event case [
          double x,
          double y,
          double z,
          double w,
          double seconds,
          bool left,
        ]) {
          return OrbitSample(
            OrbitRotation(x, y, z, w),
            seconds,
            left ? OrbitLandscape.left : OrbitLandscape.right,
          );
        }
        throw const FormatException('Invalid Orbit motion sample');
      });

  /// Emits normalized gyroscope strength in the range 0–1.
  static Stream<double> shakerStrengths() =>
      _shaker.receiveBroadcastStream().map((event) => (event as int) / 32);

  static Stream<FluteBreath> breathSamples() =>
      _flute.receiveBroadcastStream().map((event) {
        if (event case [num level, String state]) {
          return (level: level.toDouble(), state: state);
        }
        throw const FormatException('Invalid Flute breath sample');
      });

  static Stream<ThereminDepthFrame> depthFrames() =>
      _depth.receiveBroadcastStream().map((event) {
        var [bool rotated, Uint8List bytes] = event as List;
        // Native bridges supply little-endian samples; views require alignment.
        if (bytes.offsetInBytes.isOdd) bytes = Uint8List.fromList(bytes);
        return ThereminDepthFrame(
          Uint16List.sublistView(bytes),
          rotated: rotated,
        );
      });
}
