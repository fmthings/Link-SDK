# Working on the FM Link SDK

These instructions cover this directory and its packages. Treat `link-sdk/` as a standalone repository. A clean checkout must build with the dependencies declared in its package manifests. Link Control and firmware source may be absent. See the [README](README.md) for platform support and setup.

## Where to work

| Path | Owns |
| --- | --- |
| [`dart/`](dart/README.md) | Pure Dart device sessions, CV Stream, transport interfaces, and protocol codecs. |
| [`flutter_ble/`](flutter_ble/README.md) | BLE discovery, transport, and the runnable CV probe in `example/`. |
| [`flutter_usb/`](flutter_usb/README.md) | USB MIDI SysEx. Apple code lives in `darwin/`, Android code in `android/`, and Windows code in `windows/`. |
| [`apps/`](apps/README.md) | The seven app models and players. Players take a `CvStreamSession` from the host. |
| [`instrument_inputs/`](instrument_inputs/README.md) | Native motion, breath, and depth streams on iOS and Android. |
| [`flutter_app_widgets/`](flutter_app_widgets/README.md) | Optional pages, tutorials, previews, and app catalog. |
| [`protocol/`](protocol/README.md) | Wire specifications, schemas, and shared test vectors. |

- Prefer the documented `lib/fmlink_*.dart` entry points for cross-package imports. Keep internal helpers under the owning package. Preserve package names and relative paths used by hosts.
- Keep `dart/` usable without Flutter or native plugins. Put BLE, USB, and sensor operations in their respective adapters. Keep device discovery, navigation, and permission declarations in the host.
- Keep playback and input processing independent of pages. Expose reusable behavior through models and players. Reuse the shared widgets and existing tests when working on the supplied pages.
- Put catalog previews in `flutter_app_widgets/assets/previews/` and use the lowercase app name for each `.webp` filename. Flutter bundles that directory directly.

## Device and protocol changes

- Route device requests through `DeviceSession`. Preserve request ordering, reply correlation, boot-session checks, and disconnect handling. Use the existing BLE approval flow and avoid replaying writes after a timeout or reconnect.
- Treat the [Control specification](protocol/PROTOCOL.md), schemas, and vectors as a shared contract with firmware and other clients. Update them together when intentionally changing wire behavior. Preserve command IDs, field meanings, and transport identifiers when adding compatible features. Use advertised capabilities to handle older firmware.
- For [CV Stream](protocol/PROTOCOL.md#cv-stream), claim only the outputs used by the app. Write integer millivolts in ascending channel order. Use the device clock and available queue slots for scheduling. Account for timestamp wraparound and protocol payload and timing limits.
- Stop scheduling when the session disconnects. On playback stop or failure, use the existing lease cleanup path. A queued stream holds its last frame when empty, so schedule Gate Off where the instrument requires it.

## Verify changes

Use Dart 3.14+ for the core and Flutter 3.50+ for the Flutter packages. From the SDK root, run the core checks in `dart/`:

```sh
cd dart
dart pub get
dart analyze
dart test
```

- For a Flutter package, run `flutter pub get` and `flutter analyze` from its directory. Run the affected tests where present. Use a mock transport or `CvStreamSession` to verify frames and lease cleanup without hardware.
- For native changes, build the [CV probe](flutter_ble/README.md#cv-probe) on the affected platform. The [USB quickstart](flutter_usb/README.md) documents platform prerequisites. Verify the SDK also resolves in a consumer that has only this repository.
- The Windows USB envelope test is a portable C++17 executable at `flutter_usb/windows/test/control_sysex_test.cpp`. Run it for codec changes. Verify WinRT compilation on Windows separately.
- Report which checks ran. Distinguish compilation, protocol tests, device handshake, and physical CV/Gate measurements. Keep generated runners, local SDK paths, and build caches out of the published files.
- Before tagging, run `bash tool/export_sdk.sh <commit-or-tag> /tmp/link-sdk.tar` and verify the extracted SDK. Update `CHANGELOG.md` with public API, platform, and firmware compatibility evidence.
