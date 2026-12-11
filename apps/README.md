# App models and players

`fmlink_apps` uses Flutter foundation for observable state and the device API for CV output. Import the public library from `package:fmlink_apps/fmlink_apps.dart`.

| App | Models and player |
| --- | --- |
| Sketch | `SketchPattern`, `SketchPlayer` |
| Life | `LifeBoard`, `LifeBrush`, `LifeScale`, `LifeTuning`, `LifePlayer` |
| Euclidean | `EuclideanTrack`, `EuclideanPattern`, `EuclideanPlayer` |
| Orbit | `OrbitSample`, `OrbitAttitude`, `OrbitPlayer` |
| Shaker | `ShakerWeights`, `ShakerPlayer` |
| Flute | `FluteVoice`, `FluteScale`, `FlutePlayer` |
| Theremin | `ThereminDepthFrame`, `ThereminDepthTracker`, `ThereminPitch`, `ThereminPlayer` |

Connect a device with the [Dart SDK](../dart/README.md) and pass its `DeviceSession` to the chosen player. For example, a Life host can keep a player for the lifetime of its own UI:

```dart
import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';

LifePlayer createLife(CvStreamSession session) {
  final player = LifePlayer(session);
  player
    ..setSeed(lifeGlider)
    ..patternLength = 16
    ..evolutionRate = 4;
  return player;
}
```

Use `paint()` to edit the board, `play()` to start, and `await stop()` to finish playback before disposing the player. The player follows the module's Sync state and manages the CV output lease. The host owns the device session and closes it after the player is done. See the [CV Stream specification](../protocol/PROTOCOL.md#cv-stream) for the device-side timing rules.

For instruments, feed the players data from your own inputs or the [native input package](../instrument_inputs/README.md). Ready-made Flutter pages are available in the [widget package](../flutter_app_widgets/README.md).
