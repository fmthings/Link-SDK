# Flutter BLE transport

`fmlink_ble` provides `BleDiscovery` and `BleControlTransport`. It depends on Flutter 3.50, the [pure Dart SDK](../dart/README.md), and `universal_ble 3.3.0`. You can also use the pure Dart core on its own.

Add the path dependencies to your Flutter project's `pubspec.yaml`. Include `fmlink_sdk` if you import session types directly.

```yaml
dependencies:
  fmlink_sdk:
    path: /path/to/fm_link/link-sdk/dart
  fmlink_ble:
    path: /path/to/fm_link/link-sdk/flutter_ble
```

Subscribe to `BleDiscovery.devices` before calling `start()`. Once the user selects a device, cancel the subscription, call `stop()`, and pass the selected device ID to the BLE transport.

```dart
final session = DeviceSession(BleControlTransport(deviceId));
try {
  await session.connectAndIdentify(
    waitForApproval: true,
    onApprovalWait: (waiting) {
      if (waiting) print('Press the button on your Link module.');
    },
  );
  final cv = await session.getCvStreamStatus();
  // Check capability, then claim and write CV using the device clock.
} finally {
  await session.close();
}
```

The host app declares Bluetooth permissions. On Apple platforms, set `NSBluetoothAlwaysUsageDescription`. For sandboxed macOS builds also set the `com.apple.security.device.bluetooth` entitlement. On Android declare `BLUETOOTH_SCAN` and `BLUETOOTH_CONNECT` on Android 12+, with legacy Bluetooth and location permissions through Android 11. The adapter requests runtime access when scanning starts. See the [BLE Control specification](../protocol/BLE_CONTROL.md).

A `BleControlTransport` owns one GATT connection. Close its session after link loss, then construct a new transport and session to reconnect.

## CV probe

Generate the host runner from the SDK root. Use `macos`, `ios`, `android`, or `windows` with the matching Flutter toolchain. The script installs the sample's permission declarations in the generated runner.

```sh
python3 tool/prepare_probe.py macos
cd flutter_ble/example
flutter pub get
flutter run -d macos
```

Select **Scan Bluetooth** or **Find USB devices**, then choose a module. Bluetooth waits for button confirmation. For USB, connect a module in USB MIDI Device mode. The probe schedules CV 1 at +1 V for 50 ms and then 0 V, then releases the lease and restores the module's current CV Assignment behavior. [See the first-frame function](example/lib/cv_probe.dart). Run `flutter test` from the example directory to check the frames and lost-claim cleanup with a substitute transport.
