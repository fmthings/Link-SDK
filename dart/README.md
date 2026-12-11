# Dart device SDK

Pure Dart device sessions, transport interfaces, and protocol codecs.

```text
dart/
├── pubspec.yaml
└── lib/
    ├── fmlink_sdk.dart        # Device sessions, types, and transport interfaces
    ├── fmlink_protocol.dart   # Frame codec and BLE fragmentation
    └── src/
        ├── device_session/    # Request serialization, correlation, and connection generations
        ├── models/            # Device, configuration, CV Stream, and MIDI models
        ├── protocol/          # Control frames, CRC, restricted CBOR, and BLE fragmentation
        └── transport/         # Connection and complete-frame exchange interfaces
```

Import the device API from `package:fmlink_sdk/fmlink_sdk.dart` and pass a USB, BLE, or mock adapter that implements `ControlTransport` to `DeviceSession`. Flutter apps can use the [BLE adapter](../flutter_ble/README.md) or the [USB MIDI adapter](../flutter_usb/README.md). To write a low-level adapter, import `fmlink_protocol.dart`. The pure Dart core has no third-party runtime dependencies.

```dart
import 'package:fmlink_sdk/fmlink_sdk.dart';

Future<DeviceInfo> readDevice(ControlTransport transport) async {
  final session = DeviceSession(transport);
  try {
    return await session.connectAndIdentify();
  } finally {
    await session.close();
  }
}
```

For BLE, use `connectAndIdentify(waitForApproval: true, onApprovalWait: ...)` to handle module button confirmation. The callback receives `true` on the first approval request and `false` when the wait ends. The default timeout is 30 seconds and can be set with `approvalTimeout`. Console programs can omit the callback. The SDK closes the connection on handshake failure. After a successful handshake, the caller closes the session.

## Connection and lease lifecycle

- The host owns one transport and one `DeviceSession` per connection. Await `connectAndIdentify()` before using typed operations. The lower-level `connect()` opens the transport for callers implementing their own handshake. A custom transport supplies bounded exchanges, reports disconnect, and releases partial opens. The session serializes commands and validates replies.
- On link loss, stop scheduling and await `close()`. Reconnect the built-in adapters with a fresh session and transport, identify again, and re-read device state. A timeout can leave the outcome of a write unknown. Resume from the state reported by the new session.
- Players borrow `CvStreamSession` and own only their CV lease. After a successful claim, use `releaseCvStreamOrDisconnect(lease)` during cleanup. If a claim may have reached the module and its reply was lost, pass `null` to check and release that connection's lease. An explicit claim rejection does not require cleanup. If cleanup fails, the helper can close the host's connection.

The [CV probe](../flutter_ble/README.md#cv-probe) shows discovery and connection. [Its first-frame function](../flutter_ble/example/lib/cv_probe.dart) schedules two frames in integer millivolts from the device clock and releases the lease. See the [Control v1 specification](../protocol/PROTOCOL.md#cv-stream) for the payload, timing, and queue limits.

Run `dart pub get`, `dart analyze`, and `dart test` from this directory. Tests read the [shared protocol vectors](../protocol/test_vectors/) directly.
