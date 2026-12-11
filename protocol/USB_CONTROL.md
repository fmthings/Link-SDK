# FM Link USB Control

In the USB Device role, Link enumerates as a USB MIDI 1.0 device. Control on macOS uses Core MIDI to configure and monitor the module and to install local firmware over the same SysEx session. USB Host, BLE, UART0 debugging, and flashing use their existing transport paths.

## Descriptors and discovery

The development VID/PID is `303a:4008`, the product name is Link USB, and the serial number comes from the chip's MAC address. Interfaces 0 and 1 are Audio Control and MIDI Streaming, with bulk OUT/IN endpoints 01/81.

The Mac enumerates online Link USB devices and pairs the single source and destination in the same Core MIDI entity. After the user selects a device, the SDK sends GET_DEVICE_INFO and verifies the Control frame, response command, request ID, FM Link model, and nonzero boot session. macOS, iOS, and iPadOS share the [CoreMIDI adapter](../flutter_usb/darwin/fmlink_usb/Sources/fmlink_usb/MIDIControl.swift).

## SysEx envelope v1

```text
F0 7D 46 4C 01 op token[4] packed[0..316] F7
```

- `7D` is the non-commercial development ID and `46 4C` encodes FL. Whenever the client opens an endpoint, it generates a random nonzero 28-bit token and writes it as four 7-bit bytes, least significant group first. The token distinguishes connections.
- `op=01` carries one complete [Control v1 frame](PROTOCOL.md), including its header, request ID, payload, and original CRC. Each group packs up to seven original bytes. Write a mask first, with bit i holding bit 7 of original byte i. Then write the low seven bits of each original byte in order. Unused high bits in the last mask must be zero. A 20–276 byte frame takes 34–327 bytes after wrapping. The response uses the same op and token.
- `op=02` explicitly releases the session and `op=03` keeps it alive. Both have empty payloads. The current owner receives an echo, and the device sends the release echo after revoking the session. The Mac checks the link about every 500 ms while idle. Firmware revokes the epoch if USB goes offline, the client releases the session, or a foreground session has no valid traffic for more than 5 seconds. BLE can then try the handshake again.
- Starting with 0.2.35, the current owner can send `op=04` when entering the background and `op=05` when returning to the foreground, both with empty payloads. The device acknowledges both with an echo. After more than 5 seconds of background inactivity, the device retains the USB token, epoch, and ready indication and releases temporary output leases and incomplete uploads. Another USB client can take over with a valid handshake. BLE takeover still requires a button press. Unplugging or releasing always ends the session.
- The client waits for a reply to each request. Firmware assembles SysEx on cable 0 using CIN 4/5/6/7 and queues at most one complete pending message. A new F0 resets a partial message, and gaps longer than 2 seconds discard fragments. Core MIDI may send unrelated discovery messages when opening a port, so firmware filters the prefix before queueing. The Mac can retry the read-only handshake once with the same request ID. Ignore unknown prefixes, unknown operations, incorrect tokens, truncation, oversized messages, noncanonical masks, invalid Control headers, and CRC failures. Core MIDI callbacks can deliver standalone Note, CC, and real-time Clock messages between SysEx fragments. The Mac receiver skips real-time bytes and short messages. In testing, Core MIDI sometimes delivered an early F7 before a Clock byte and then delivered the rest of the same response. At F7, the receiver checks the length declared in the Control header, token, command, and request ID. It passes only a complete candidate frame to the SDK for CRC validation. Partial frames are bounded by the envelope limit. A new request, a new F0, or a disconnect clears any remainder. Firmware handles notes and real-time Clock on the existing MIDI event path. A separate worker runs the Control service and NVS operations.
- USB and BLE share the exclusive ownership rule in `control_link`. A valid USB GET_DEVICE_INFO request can claim an idle session. BLE requires physical button confirmation. The competing transport receives BUSY. After a timeout or disconnect, repeat the handshake. Do not automatically replay changes or saves.

The client waits up to 3 seconds per SysEx transaction. The CRC checks integrity. The boot session and revision detect reboots and stale writes. A standard local USB session can change and save settings. The `usb_port` component still handles USB OTG CC and role management and GPIO17 VBUS control. The `usb_midi` component owns the TinyUSB stack and descriptors and unloads the stack only after the Control worker stops.

## SysEx firmware installation (0.2.21 and later)

On a USB MIDI session that has completed GET_DEVICE_INFO, send command 27 with an empty CBOR map to check support. Each data request retains the Control v1 request ID and CRC and carries a little-endian uint32 total length, a little-endian uint32 offset, and 1–248 image bytes. The size limit is 4 MiB. Offset 0 starts an upload. Send each block only after validating the previous acknowledgment. Use the same MIDI endpoint pair for all requests, responses, progress queries, and reboot acknowledgments.

The final block acknowledgment confirms that the image has been handed to the installer. The module writes the alternate slot, verifies the signature, and selects that slot for boot. After reboot, repeat the handshake and verify the running version. A disconnect, an expired lease, or 15 seconds without a data block discards the staged image, even if keepalives continue. To migrate from older firmware, install the new version through Wi-Fi OTA or the existing UART development flashing path.

## SDK integration

The [Flutter USB SDK](../flutter_usb/README.md) uses CoreMIDI on Apple platforms, the MIDI service on Android, and WinRT MIDI on Windows. Windows pairs input and output endpoints by physical device container. All platforms use the same [Dart device session](../dart/README.md) to query capabilities and manage CV Stream leases.
