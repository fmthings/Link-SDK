# Shared Control protocol

The [Control specification](PROTOCOL.md) defines the v1.0 wire format and commands. The [Control schema](schema/control_v1.json) lists command IDs, status codes, and fields. C, Python, and Dart share the [Control test vectors](test_vectors/control_v1.json).

## Implementation responsibilities

| Layer | Responsibility |
| --- | --- |
| Firmware `control_codec` | Frame headers, CRC, and restricted CBOR. USB MIDI SysEx validates frames during assembly. BLE validates frames after fragment reassembly. Both pass validated frames to `control_link`. |
| Firmware `control_link` | Tracks exclusive USB/BLE Control session ownership and connection generations. The UART debug interface calls the same `control_service` directly. |
| Firmware `control_service` | Validates command fields, write permissions, the boot session, and revisions. Delegates operations to the configuration manager or status provider and returns a correlated response. |
| Dart `DeviceSession` and Python `ControlClient` | Manage request IDs, response correlation, and session IDs, and issue configuration updates. The transport handles USB MIDI SysEx or BLE connections and fragmentation. |

See the [BLE](BLE_CONTROL.md) and [USB](USB_CONTROL.md) transport specifications. The [MIDI monitor specification](MIDI_MONITOR.md) documents monitor cursors and packed event words.

When changing the protocol, check the specification, field definitions, shared vectors, and compatibility with older configuration schemas. Run `dart test` from the [Dart SDK directory](../dart/README.md) to verify the shared Control and BLE vectors.
