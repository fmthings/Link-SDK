# BLE Control v1 developer interface

This document describes the M2 development implementation of the BLE GATT and fragmentation adapter. It uses the shared Control v1 frames and commands.

See the [BLE schema](schema/ble_control_v1.json) for UUIDs and fields and the [BLE test vectors](test_vectors/ble_control_v1.json) for fragmentation examples.

## GATT

| Item | UUID | Properties |
| --- | --- | --- |
| Service | a5e2a226-fe1a-4b03-aaec-2b6ce886e2f5 | Private primary service |
| RX | a5e2a226-fe1a-4b03-aaec-2b6c00000002 | Write with response |
| TX | a5e2a226-fe1a-4b03-aaec-2b6c00000003 | Indicate. The client must subscribe first |
| Wi-Fi Security | a5e2a226-fe1a-4b03-aaec-2b6c00000004 | Encrypted read. Returns the single byte `01` on success |

The device uses its existing public address and the name `Link BLE`. NimBLE supports two physical links. Two clients on the same host share one physical link. Two hosts can use one link each. Legacy advertising updates as services become available. When MIDI discovery is enabled, the primary advertisement includes the standard MIDI UUID. When both services are discoverable, the scan response includes the Control UUID. Control clients also enumerate devices already connected to the system that expose the Control UUID. With both UUIDs advertised, the scan response has room for an 11-byte name and shows the full 8-byte name `Link BLE`.

## Fragment format

Each GATT value contains a 6-byte fragment header followed by at least 1 data byte. The maximum is 282 bytes, subject to the negotiated ATT MTU.

| Offset | Field |
| --- | --- |
| 0 | Fragment version 1 |
| 1 | Flags (START=1, END=2). All other bits must be zero |
| 2–3 | message_id, nonzero little-endian uint16 |
| 4–5 | offset, little-endian uint16 |
| 6… | Consecutive bytes of the complete Control v1 frame |

A START fragment must have offset 0. It replaces any partial message on the same connection. Later fragments must match the message_id and use the number of bytes already received as their offset. Overlapping, missing, or duplicate follow-up fragments are rejected.

END must arrive at exactly `20+payload_length` bytes of the original Control frame. An early END, a frame longer than 276 bytes, or a complete frame without END is rejected. If no new fragment arrives for more than 2 seconds, the reassembly state expires. A disconnect, host reset, or unsubscribe also clears in-flight state. The existing `control_codec` and `control_service` validate the CRC, protocol version, CBOR, and command.

Clients use 20-byte PDUs by default, carrying 14 data bytes per fragment, to support the minimum MTU. Firmware fragments its response according to the negotiated MTU. TX uses indications and waits for acknowledgment of each fragment. The complete response has a 2-second deadline and uses the same message_id as the request. If the response fails, the device closes the connection so any pending indication or partial response cannot enter the next transaction. Clients discard requests from the old session and resynchronize before issuing further changes or saves.

## Bounded queue and worker behavior

Host and GATT callbacks perform bounded copies, reassembly, and nonblocking enqueueing. The worker calls `control_service_handle` and accesses NVS. One static request slot and one worker process requests. Additional requests are rejected until the response completes. An unsubscribed client, a busy worker, or a full queue results in ATT Insufficient Resources.

Each request records the connection handle, generation, and connection information at receipt. The worker verifies the connection and generation before execution and drops requests queued for more than 2 seconds. A disconnect advances the generation, so queued requests and responses from an old generation cannot reach a new connection that reuses the handle. A configuration save that has already started may finish after disconnect. After a timeout or disconnect, query the effective configuration to confirm the outcome.

## Standard connection mode

BLE MIDI, regular Control, and Wi-Fi scans use the standard connection. Before sending Wi-Fi credentials, the client reads the Wi-Fi Security characteristic so the operating system can negotiate link encryption. The firmware checks encryption on the current connection before running `SET_WIFI`.

Clients on the current connection that have subscribed to TX can read, change, and save settings. The BLE adapter passes `allow_write=true` to `control_service_handle` under the trusted application policy. The shared protocol checks the CRC, fields, boot `session_id`, and revision for integrity and consistency. These checks do not authenticate clients. The firmware does not initiate security negotiation, display a passkey, or persist bonding keys in NVS. Existing application settings are preserved.

## Client integration

Discover devices with the [Flutter BLE adapter](../flutter_ble/README.md) and complete the handshake with `DeviceSession.connectAndIdentify(waitForApproval: true)`. Read device information and capabilities again after reconnecting. Adapters in other languages can use the GATT conventions and fragmentation test vectors documented here.

## Discovery and Control ownership

Control clients can discover the module at power-on while the main LED cycles through colors. To enter or exit BLE MIDI discovery, hold the GPIO8 user button for at least two seconds and release it. During discovery the white jack LEDs fade in a back-and-forth sweep. When MIDI first subscribes to notifications or receives a valid packet, all four LEDs fade together once.

After subscribing to TX, the Control client sends an empty-map GET_DEVICE_INFO handshake. If USB holds the session, the request returns BUSY. Starting with 0.2.24, an unapproved BLE handshake returns FORBIDDEN with CBOR `{0:true}`. Version 0.2.25 adds key 1, with value 1 indicating a single press to confirm. On receiving the response, the client waits up to 30 seconds on the same connection and retries only GET_DEVICE_INFO. With 0.2.25, the main LED flashes green and the user presses the button once. With 0.2.24, the user holds it for two seconds and releases it. Press and release must belong to the same pending session. A disconnect, unsubscribe, or USB claiming the session first clears pending approval.

After a successful Control handshake, the main LED fades blue once over one second and then stays blue. Control indications and MIDI notifications have separate sessions. Unsubscribing releases only that service. A physical disconnect clears all sessions on the link. After a Control session ends, Control advertising resumes when a link slot is free. Starting MIDI discovery again requires another long press and release. When MIDI ends, the white jack LEDs flash twice. See the [session exclusivity rules](PROTOCOL.md).

The fragment timeout is 2 seconds. The next GATT fragment triggers cleanup and accounting for expired state. A disconnect resets it immediately. The worker blocks while waiting for a complete frame and does not poll for expired buffers. Buffer capacity is fixed, and a continuation after expiry cannot resume the old frame.
