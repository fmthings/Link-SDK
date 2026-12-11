# MIDI I/O monitor v1

This diagnostic feature uses the existing Control request/response channel. It adds no GATT service, asynchronous push, or persistent setting. Client monitoring operates independently of the MIDI serial monitor and continues when UART logging is disabled.

## Command 13 (GET_MIDI_ACTIVITY)

The request is an empty CBOR map. Success returns `{0: active_mask}`. Bits 0–5 represent BLE IN, BLE OUT, USB IN, USB OUT, TRS IN, and TRS OUT, in that order. Each activity bit stays set for 120 ms after the most recent event in that direction. BLE OUT is always 0 in the current firmware.

While monitoring is enabled, the client waits 50 ms after each query before polling again and updates the activity indicators when the bitmap changes. This command only reads activity and works while the device is idle. When paused, the client stops polling and turns off the indicators.

## Command 6 (GET_MIDI_MONITOR)

Send CBOR `{0: cursor, 1: limit, 2: boot_session_id}` with uint32 values. The limit is 0–6.

- Optional key 3 filters CV Learn events. Value 0 returns all events. Value 1 returns input events eligible for Learn. Values 2, 3, and 4 return only Note On, Note Off, and note-release CC 120/123 on BLE, USB, and TRS respectively. Each page examines at most 64 records. The cursor includes skipped records and may advance on an empty page. Omit key 3 for older firmware.
- Set `cursor` to the last returned `next_cursor`, the sequence number already read.
- Each valid read extends detailed capture for two seconds. Start capture with `limit=0` to seek to the tail. Detailed capture pauses automatically when reads stop. The activity bitmap continues to update. The detailed monitor's `lost` count includes only captured records overwritten in the ring.
- `limit=0` seeks to the current tail and returns only status. Use it to start or resume monitoring. Events during a pause are not replayed.
- A session mismatch returns `SESSION_MISMATCH`. An invalid layout, out-of-range value, or cursor ahead of the latest record returns `INVALID`.
- Reads leave the buffer unchanged and clients can maintain independent cursors. The existing CRC, request correlation, and single-connection policy apply.

A successful response is a flat CBOR map with up to 16 keys.

| Key | Meaning |
| --- | --- |
| 0 | next_cursor |
| 1 | latest_sequence |
| 2 | lost, the number of records overwritten before this cursor could read them |
| 3 | count, 0–6 |
| 4+2*i | device_timestamp_ms of record i, uint32 |
| 5+2*i | packed_event of record i, uint32 |

The current firmware's ring holds 512 records (4 KiB). Older firmware holds 64. Writes take constant work in a short critical section and require no allocation, waiting, serial output, or BLE operations. The cursor advances modulo 2³² and supports valid sessions fewer than 2³¹ records behind. After a device restart, read the new session and seek to the tail. If records are overwritten, the monitor returns the earliest records still available and reports `lost`. The MIDI processing queue is unaffected.

## packed_event

| Bit | Contents |
| --- | --- |
| 0..1 | Port (0 BLE, 1 USB, 2 TRS on UART1, 3 Internal) |
| 2 | Direction (0 IN, 1 OUT) |
| 3..4 | data_length, 0..2 |
| 5..12 | Raw MIDI status, including channel |
| 13..19 | data1, or 0 if no data bytes are present |
| 20..26 | data2, or 0 if fewer than two data bytes are present |
| 27..31 | Reserved, must be 0 |

Timestamps use the device's monotonic millisecond clock and wrap after about 49.7 days. They are independent of host time, original BLE timestamps, and electrical timing at the physical port. Clients display channels 1–16, raw hexadecimal bytes, and decoded messages such as Note, CC, Pitch Bend, and Realtime. Note 60 displays as C3, matching the current firmware.

## I/O recording points and limits

- IN records parsed short messages that the running BLE, USB, or TRS application successfully takes from `event_bus`. Messages lost before reaching the processing queue do not count toward this ring's `lost` total.
- USB OUT records messages when `usb_midi_send` successfully submits them to the TinyUSB transmit queue. This records queue acceptance only.
- TRS OUT records messages after UART1 successfully sends them and confirms completion. UART1 starts by default. The current application does not automatically forward messages.
- The current BLE MIDI implementation only receives. It generates no BLE OUT entries and adds no automatic MIDI THRU.
- Actual TRS/UART1 transmissions during startup, safe shutdown, and other operations count as OUT. Failed sends are excluded.
- The short-message decoder skips SysEx, so this version omits it from the monitor.

Diagnostic tools fetch detailed records in batches of up to six. Activity indicators query only the bitmap. USB OUT is recorded on transmit queue submission and TRS OUT is recorded after UART1 finishes sending.

See the [packed event test vectors](test_vectors/midi_monitor_v1.json) and the [Control command and error vectors](test_vectors/control_v1.json).

TRS uses fixed pins GPIO9 RX and GPIO11 TX at 31250 baud, 8N1, without inversion. UART0 on GPIO43/44 remains the development console. Wire-format port 2 is unchanged and clients label it TRS. Run `trs status` on the UART console to inspect startup, RX, drops, framing errors, and TX status.
