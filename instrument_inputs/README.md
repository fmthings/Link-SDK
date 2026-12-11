# Instrument inputs

`fmlink_instrument_inputs` exposes native phone sensors to Flutter on iOS and Android. Import `package:fmlink_instrument_inputs/fmlink_instrument_inputs.dart` and subscribe to a stream while the instrument is open. Cancel the subscription when you leave the instrument.

| Input | Stream |
| --- | --- |
| Orientation and sample time | `InstrumentInputs.orbitSamples()` |
| Normalized gyro strength | `InstrumentInputs.shakerStrengths()` |
| Breath level and state | `InstrumentInputs.breathSamples()` |
| Front-camera depth frames in millimeters | `InstrumentInputs.depthFrames()` |

Call `InstrumentInputs.available()` to list advertised inputs and `supportsTheremin()` to check for a supported front depth camera. iOS advertises its three standard instrument inputs. Sensor access and availability are confirmed when capture starts. Depth requires a supported front depth camera on either platform.

On iOS, add the usage descriptions for the inputs you use to your host's `Info.plist` (`NSMotionUsageDescription`, `NSMicrophoneUsageDescription`, or `NSCameraUsageDescription`). On Android, declare `RECORD_AUDIO` for Flute or `CAMERA` for Theremin in your host's manifest. The native plugin requests runtime access when those streams start.

This package returns sensor data. Pass it to a player from the [app API](../apps/README.md) to drive CV or Gate.
