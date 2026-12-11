![FM Link SDK](images/title.jpg)
# FM Link SDK

Build apps that connect to a Link module, configure it, and schedule CV and Gate output. The SDK provides a pure Dart device API, Flutter adapters for BLE and USB MIDI SysEx, and optional packages for building CV apps.

![FM Link Sample](images/Sample.png)

## Repository layout

| Directory | Package | Purpose |
| --- | --- | --- |
| [`dart/`](dart/README.md) | `fmlink_sdk` | Device sessions, configuration, MIDI monitoring, CV Stream, and protocol codecs. |
| [`flutter_ble/`](flutter_ble/README.md) | `fmlink_ble` | BLE discovery and transport. The minimal CV probe lives in `flutter_ble/example/`. |
| [`flutter_usb/`](flutter_usb/README.md) | `fmlink_usb` | USB MIDI SysEx with native implementations in `darwin/`, `android/`, and `windows/`. |
| [`apps/`](apps/README.md) | `fmlink_apps` | Models and CV players for Sketch, Life, Euclidean, Orbit, Shaker, Flute, and Theremin. |
| [`instrument_inputs/`](instrument_inputs/README.md) | `fmlink_instrument_inputs` | iOS and Android streams for orientation, shake, breath, and depth. |
| [`flutter_app_widgets/`](flutter_app_widgets/README.md) | `fmlink_app_widgets` | Ready-made Flutter pages and an app catalog. |
| [`protocol/`](protocol/README.md) | | Wire specifications, JSON schemas, and shared test vectors. |

Both adapters connect through `DeviceSession`. App players take a `CvStreamSession` and use it to claim output channels, schedule voltage frames on the module clock, and release the channels when playback stops. Your app manages the connection, navigation, and platform permissions. The [CV Stream specification](protocol/PROTOCOL.md#cv-stream) defines the timing and output limits.

## Choose what to install

- **Configure a module or send CV directly**. Use `fmlink_sdk` and either `fmlink_ble` or `fmlink_usb`.
- **Build your own interface around an existing instrument or sequencer**. Add `fmlink_apps`. Add `fmlink_instrument_inputs` if you need phone sensors.
- **Embed a ready-made instrument or sequencer**. Add `fmlink_app_widgets` and pass a connected session to its page.

Use Dart 3.14+ for the device SDK or Flutter 3.50+ for the Flutter packages. Clone this repository alongside your project and add the packages you use to your `pubspec.yaml`. Paths are relative to that file. For example, a BLE client needs these dependencies.

```yaml
dependencies:
  fmlink_sdk:
    path: ../link-sdk/dart
  fmlink_ble:
    path: ../link-sdk/flutter_ble
```

For USB, use `fmlink_usb` at `../link-sdk/flutter_usb`. The [CV probe](flutter_ble/README.md#cv-probe) supports both transports. It shows discovery, `DeviceSession.connectAndIdentify()`, CV 1 scheduling, and lease cleanup. BLE waits for confirmation on the module. USB requires the module in USB MIDI Device mode. See the [Dart session lifecycle](dart/README.md#connection-and-lease-lifecycle).

## Transport support

| Platform | BLE | USB MIDI SysEx | SDK verification |
| --- | --- | --- | --- |
| macOS | Flutter BLE adapter | CoreMIDI, macOS 12+ | Debug build and USB enumeration |
| iOS / iPadOS | Flutter BLE adapter | CoreMIDI, iOS / iPadOS 15+ | Unsigned device build |
| Android | Flutter BLE adapter | System MIDI service, Android 7.0+ with USB host support | Debug APK build |
| Windows | Preview | Preview, desktop WinRT MIDI on Windows 10 / 11 | Plugin registration and portable USB envelope test. Native build pending. |

Module handshake, unplug and reconnect, and physical CV/Gate measurements are tracked separately from builds. The standalone checks do not establish those hardware results.

The SDK implements [Control v1](protocol/PROTOCOL.md). Identify the device, check `DeviceCapabilities.cvOutput` for CV hardware, and call `getCvStreamStatus()` for CV Stream support. Older firmware may return `UNSUPPORTED`, which the typed API represents as `null` for that status. The SDK version, protocol version, and firmware version are separate. Record the firmware version from the handshake with each hardware test.

## Run the offline tests

```sh
cd dart
dart pub get
dart analyze
dart test
```

These tests use the [shared protocol vectors](protocol/test_vectors/) and run without a module.

Run `flutter pub get`, `flutter analyze`, and `flutter test` from the affected Flutter package when it has a `test/` directory. See [AGENTS.md](AGENTS.md#verify-changes) for platform and protocol checks.

## License and distribution

The SDK is licensed under [Apache License 2.0](LICENSE). Publish this directory as the repository root and keep the relative package paths. Consumers use the Git tag of the whole SDK with path dependencies.

From this directory, run `bash tool/export_sdk.sh <commit-or-tag> /tmp/link-sdk.tar` to verify and export the committed source. The command works here and in the standalone repository. Extract it outside the product checkout and run the SDK checks against the extracted source before tagging. The [SDK workflow](.github/workflows/sdk.yml) runs at the standalone repository root on pull requests and tags. Record the support evidence and API or protocol changes in the [changelog](CHANGELOG.md).
