# Flutter USB transport

`fmlink_usb` provides the same USB MIDI SysEx API on macOS 12+, iOS/iPadOS 15+, Android 7.0+, and Windows 10/11. Flutter registers the native implementation for the current platform. See the [USB Control specification](../protocol/USB_CONTROL.md).

```yaml
dependencies:
  fmlink_sdk:
    path: /path/to/fm_link/link-sdk/dart
  fmlink_usb:
    path: /path/to/fm_link/link-sdk/flutter_usb
```

```dart
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:fmlink_usb/fmlink_usb.dart';

Future<DeviceInfo> identifyUsb(DiscoveredDevice device) async {
  final session = DeviceSession(UsbMidiControlTransport(device.id));
  try {
    return await session.connectAndIdentify();
  } finally {
    await session.close();
  }
}
```

Discover devices with `const UsbMidiControlBackend().devices()`. Let the user select a device by name, then pass the selected `DiscoveredDevice` to the example function. Connect the module in USB MIDI Device mode. An existing BLE or USB Control session can already hold the module. Use the Dart SDK's `CvStreamSession` for CV output.

The native plugin has one active USB Control connection per Flutter engine. Use `UsbMidiControlTransport` for opening, exchanging frames, and closing. A second transport is rejected while the current connection is opening, active, or closing. Await `DeviceSession.close()` before creating a new connection.

The [CV probe](../flutter_ble/README.md#cv-probe) runs this discovery and handshake, then schedules +1 V and 0 V on CV 1. [Read the first-frame and lease cleanup code](../flutter_ble/example/lib/cv_probe.dart).

## Platform setup

- Apple uses CoreMIDI. Connect the module directly or through a data-capable adapter.
- Android uses the system MIDI service. Build with Android SDK 36. The phone or tablet needs USB host/OTG and a MIDI byte-stream endpoint. Accept the USB permission prompt if Android displays it.
- Windows support is in preview. It uses desktop WinRT MIDI and the Windows SDK supplied with the Visual Studio Flutter toolchain. The plugin pairs input and output by physical device container. Close another application if it holds a MIDI port.

Use the module's native USB port in USB Device mode. A Control session already held over BLE or USB can block the handshake. Firmware files are supplied by the host app.
