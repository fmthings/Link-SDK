# FM Link Control v1.0

Development interface first documented on 2026-11-16. The initial implementation covered framing, a restricted CBOR profile, six commands, and shared test vectors across C, Python, and Dart. BLE Control implements GATT and fragmentation in standard connection mode. The Dart codec and the macOS Flutter BLE and mock clients are implemented. Local firmware uploads reuse the macOS USB MIDI SysEx Control session. Standard USB MIDI and BLE MIDI retain their respective MIDI protocols.

Machine-readable definitions are in [schema/control_v1.json](schema/control_v1.json). Fixed test vectors are in [test_vectors/control_v1.json](test_vectors/control_v1.json). Update the C, Python, and Dart implementations and shared vectors together when changing fields, commands, or protocol versions. Decoders reject unknown versions.

## Entry points and responsibilities

| Entry point | Responsibility |
| --- | --- |
| [Dart device session](../dart/README.md) | API, data types, and transport interfaces |
| [Control codec](../dart/lib/fmlink_protocol.dart) | Complete frames, CRC, restricted CBOR, and BLE fragmentation |
| [BLE SDK](../flutter_ble/README.md) | Flutter Bluetooth discovery and connections |
| [USB SDK](../flutter_usb/README.md) | Apple USB MIDI SysEx |

At startup, before enabling any transport, firmware calls `control_service_init(nonzero_boot_session)` once. The application generates a nonzero 32-bit `session_id` once per boot using `esp_random`. All transports share it. The ID rejects requests from earlier boots and serves only to identify the boot session.

After collecting a complete frame, the transport adapter calls the service from task context:

```c
uint8_t response[FM_CONTROL_MAX_FRAME];
size_t response_size;
fm_frame_result_t result = control_service_handle(
    allow_write, request, request_size,
    response, sizeof(response), &response_size);
```

The trusted caller determines `allow_write` according to the connection policy. Request contents cannot grant write permission. `SAVE_CONFIG` writes flash synchronously, so BLE/GATT callbacks enqueue requests in a bounded queue for a worker task. The service holds no BLE, USB, or NVS handles. It uses the existing configuration manager, and flash I/O runs outside critical sections.

The response buffer must hold at least 276 bytes and must not overlap the request. Invalid frames or insufficient capacity fail before any business-level side effect and set `response_size=0`. Valid requests return a response containing a protocol status. Check both the frame result and the response status.

## Frame layout

All multi-byte header fields and the CRC are little-endian. CBOR integers follow CBOR's encoding rules.

| Offset | Bytes | Field | v1 constraint |
| --- | --- | --- | --- |
| 0 | 2 | Magic | ASCII FL, bytes 46 4C |
| 2 | 1 | Major | 1 |
| 3 | 1 | Minor | 0 |
| 4 | 1 | Kind | 1 = Request, 2 = Response |
| 5 | 1 | Command | See command IDs below. Unknown commands return UNSUPPORTED. |
| 6 | 1 | Status | 0 for requests, 0..8 for responses |
| 7 | 1 | Flags | 0 |
| 8 | 4 | Request ID | 1..4294967295, echoed in the response |
| 12 | 2 | Payload Length | 0..256. Requests carry a CBOR map except raw USB firmware blocks. |
| 14 | 1 | Header Length | 16 |
| 15 | 1 | Reserved | 0 |
| 16 | N | Payload | Restricted CBOR or a command 27 USB firmware block |
| 16+N | 4 | CRC | Covers the header and payload, excluding the CRC itself |

A frame is 20+N bytes long, up to 276 bytes. Each decode call takes exactly one complete frame. It rejects truncated frames, trailing bytes, and oversized frames. CRC-32/ISO-HDLC uses reflected polynomial `0xEDB88320` and init/xorout `0xFFFFFFFF`. The check value for `123456789` is `0xCBF43926`. The CRC checks frame integrity. The transport and session layers control access.

BLE fragmentation and USB MIDI SysEx framing are implemented. Asynchronous Event frames are currently unsupported. The BLE adapter fragments for the negotiated MTU, reassembles replies, handles timeouts, and clears state on disconnect. The SysEx adapter handles 7-bit encoding and bounded reassembly.

## CBOR subset

- The top-level value is a definite-length map with up to 16 fields. The original business requests accept up to three fields. See the command-specific layouts below for extensions.
- Keys are unique uint32 values in strictly ascending order. Encode integers and lengths in their shortest form.
- Values may be uint32, negative int32, bool, or valid UTF-8 text. The complete payload is at most 256 bytes.
- Arrays, nested maps, byte strings, null, floating-point values, tags, indefinite lengths, and 64-bit integers are rejected.
- Unknown or duplicate fields, incorrect types, noncanonical encodings, and unconsumed trailing bytes invalidate the request. Configuration changes are never partially applied.
- GET_DEVICE_INFO, GET_CAPABILITIES, and GET_CONFIG requests carry the `A0` empty map. A zero-length payload is invalid. GET_MIDI_MONITOR uses command-specific fields for the cursor, batch size, and boot session.

## Commands and fields

| ID | Command | Request map | Success response |
| --- | --- | --- | --- |
| 1 | GET_DEVICE_INFO | {} | DeviceInfo |
| 2 | GET_CAPABILITIES | {} | Capabilities |
| 3 | GET_CONFIG | {} | ConfigSnapshot |
| 4 | SET_CONFIG | Logging: {0: revision, 1: monitor bool, 2: session}. Input: {0: revision, 2: session, 3: input uint32}. | ConfigSnapshot |
| 5 | SAVE_CONFIG | {0: expected_revision uint32, 2: session_id uint32} | ConfigSnapshot |

DeviceInfo fields: 0=model text, 1=hardware_revision text, 2=firmware_version text, 3=session_id uint32.

Capabilities fields: 0=ble_midi_rx bool, 1=usb_midi_device bool, 2=cv_output bool, 3=module_auto_detect bool, 4=configured_modules uint32, 5=output_channels uint32, 6=channels_per_dac uint32, 7=min_cv_mv negative int32, 8=max_cv_mv uint32, 9=max_payload uint32. The hardware voltage limits and channels per DAC describe the board model. When the single DAC's SPI output is active, `cv_output=true`, with one module and eight outputs. Counts come from software configuration, and `module_auto_detect` remains false.

ConfigSnapshot fields: 0=schema_version uint32, 1=revision uint32, 2=midi_monitor bool, 3=storage_ready bool, 4=saved_valid bool, 5=saved_revision uint32, 6=dirty bool. The monitor setting controls per-message UART MIDI logging only. MIDI reception, routing, and analog output are independent.

SET and SAVE requests require valid fields, write permission, the current `session_id`, and a matching `expected_revision`. Since firmware 0.2.36, SET_CONFIG returns OK after successful persistence. Since 0.2.37, failed persistence preserves the previous runtime settings and revision. SAVE remains available for compatibility. An identical save does not write flash again. The service reads ConfigSnapshot after the operation, so the response reflects the state at serialization time and may include a newer concurrent change. Use `saved_revision` and `dirty` to distinguish persisted state.

Restoring factory defaults is currently available through the UART development command. The initial command set reserved no IDs for remote FACTORY_RESET, OTA, or other future commands.

## Status and errors

| Status | Name | Meaning |
| --- | --- | --- |
| 0 | OK | Completed |
| 1 | INVALID | Invalid CBOR, fields, or parameters |
| 2 | UNSUPPORTED | Command not implemented |
| 3 | CONFLICT | Configuration revision mismatch |
| 4 | BUSY | Configuration storage operation in progress |
| 5 | STORAGE_ERROR | NVS save was not confirmed |
| 6 | NOT_READY | Service or storage unavailable |
| 7 | FORBIDDEN | Caller lacks write permission |
| 8 | SESSION_MISMATCH | Request belongs to another boot session |

Failed SET or SAVE operations return the current ConfigSnapshot, or an empty map if the service has not been initialized. Failed GET operations and unknown commands return an empty map. Invalid frames do not produce a protocol response. The transport discards them or reports a timeout.

The runtime revision resets to zero on every boot and the session ID changes. After reconnecting, read DeviceInfo, Capabilities, and ConfigSnapshot and discard pending requests from the old session. Clients do not retry writes automatically. A repeated SET after the revision has changed returns CONFLICT. A SET or SAVE with unchanged values has no additional configuration or flash side effects. On SESSION_MISMATCH, clear the cached session and synchronize again. The request ID is for reply correlation only.

## Verification and client usage

The [Dart SDK tests](../dart/README.md) validate the shared frame, CBOR, and BLE fragmentation vectors. To connect a device, start with the [BLE SDK example](../flutter_ble/example/lib/main.dart) or the [USB SDK quick start](../flutter_usb/README.md).

## MIDI I/O monitoring

`GET_MIDI_ACTIVITY=13` returns a bitmask for MIDI port activity. `GET_MIDI_MONITOR=6` reads short messages using a cursor for diagnostics. Older firmware returns UNSUPPORTED for unavailable commands. See [MIDI_MONITOR.md](MIDI_MONITOR.md) for fields, capture points, and collection timeouts.

`GET_OUTPUT_ACTIVITY=17` takes an empty map. The response contains the MIDI port bitmask at key 0, identical to command 13, and the activity types for the eight CV outputs at key 1. CV 1 occupies the lowest four bits, followed by CV 2 through CV 8. A value of 0 means idle. Values 1–9 identify the most recent assignment type actually written to the DAC. Activity remains visible for 120 ms. Boot-time zeroing and restoration writes do not set the CV activity indicator.

### CV assignments

`GET_CV_ASSIGNMENTS=15` takes an empty map. `SET_CV_ASSIGNMENT=16` takes `{0: DAC index, 1: assignment, 2: session_id}` and requires write permission and the current boot session. DAC indices 0–7 map to CH1–CH8. Optional key 3 sets the next output's assignment. For paired writes, the starting index must be 0–6, and both outputs are validated and updated together. Both commands return the complete assignments at keys 0–7 on success. The `cv_output` capability reports whether analog output is active.

An assignment is a `uint32`. Bits 0–2 hold the low three mode bits, and bit 18 holds the high mode bit. Modes are 0 Unassigned (the entire word is zero), 1 Note Pitch, 2 CC, 3 Note Velocity, 4 Pitch Bend, 5 Note On/Off Gate, 6 Channel Aftertouch, 7 Poly Aftertouch, 8 Start, and 9 Stop. Bits 3–5 are the source mask (BLE=1, USB=2, TRS=4). Bits 6–10 are the MIDI channel (0 for all channels, 1–16 for one channel; Start and Stop require 0). Bits 11–17 are the parameter: the 0 V note for Note Pitch, the CC number for CC, and otherwise 0. Bits 19–21 encode Smooth in order: off, 5, 15, 30, 60, and 120 ms. Only Pitch Bend, both Aftertouch modes, and CC support Smooth. Bits 22–31 are reserved as zero in this format. Earlier mode 0–5 words and assignments with Smooth disabled retain their encoding.

Gate targets +5 V while any note is held and returns to 0 V on release of the last note. A Note On with zero velocity is treated as Note Off. Both Aftertouch modes map pressure 0–127 to nominal 0–5 V. Start and Stop produce nominal +5 V pulses for 10 ms, then return to 0 V. Another trigger on the same output extends the pulse. Start and Stop follow the selected Sync source. BLE, USB, and TRS use the Start and Stop messages of that MIDI Clock source. Clock IN supplies pulses only. With Ableton Link and Snap to 1 bar enabled, both Start and Stop trigger on the first four-beat bar boundary after the request becomes effective and the local device has received it, independently of the Clock OUT ratio. With Snap disabled, they follow the Link timestamp. Initial joins and reconnects establish a state baseline. Start and Stop retain the historical source bits on the wire, while Sync determines their source at runtime. Smooth applies a linear transition to each new target with an update period of about 2 ms.

A regular MIDI assignment responds to a single enabled input. Older multi-source masks remain readable. At runtime, the device chooses the first input in USB, TRS, BLE order from the intersection of the mask and enabled inputs. If the sole assigned source is disabled, the assignment is suspended until that input is re-enabled or a source is selected.

Clients that support voltage ranges use `GET_CV_VOLTAGE_ASSIGNMENTS=18` with an empty map and `SET_CV_VOLTAGE_ASSIGNMENT=19`. The write request extends command 16 with key 4 for the selected output's range. A paired write also supplies keys 3 and 5, with key 5 holding the next output's range. Both commands return assignments at keys 0–7 and ranges at keys 8–15. Range word 0 selects the mode's default. A custom range is `1 + ((min + 50) << 7) + (max + 50)`, where `min` and `max` are integers from −50 to +50 in units of 0.1 V and `min <= max`. Earlier clients can continue using commands 15 and 16. Command 16 resets the written outputs to their mode defaults.

Polyphonic clients use `GET_CV_VOICE_ASSIGNMENTS=21` and `SET_CV_VOICE_ASSIGNMENT=22`, which use the command 18 and 19 request and response layouts. Bits 22–25 of the assignment word identify Voice 0–8 (0 selects the original monophonic mapping). Bits 26–27 encode the allocation mode (0 Standard, 1 Lowest First, 2 Highest First). Note Pitch, Note Gate, and Note Velocity support polyphony. Polyphony requires one source. Channel 0 accepts all channels from that source, such as for an MPE controller. Other values filter to the specified channel. Outputs with the same source, channel, and allocation mode share a note stack whose capacity is the highest configured voice number. Standard keeps assigned slots. When full, a new note steals the earliest assigned sounding slot. When a slot frees up, the most recently stolen note that is still held is restored. Lowest First and Highest First sort currently held pitches. Older read commands return their original fields, and writes through older commands configure monophonic output.

From firmware 0.2.46, Poly Aftertouch uses Voice 1–8 and shares the note stack for its source, channel, and allocation mode. The note parameter must be 0. The output follows the pressure of the note currently assigned to that voice. A new note starts at zero pressure and an idle voice outputs 0 V. Upgrading migrates older fixed-note assignments to Voice 1. Legacy monophonic reads report these outputs as unassigned.

From firmware 0.2.48, commands 31 and 32 support Clock (mode 13). The source mask is 7, channel and range are 0, and the parameter is the ratio plus 8. Ratios −8 to −2 divide the clock and 1 to 8 multiply it. Each output follows the main Sync source. At ×1, MIDI, Internal, and Link yield one pulse per quarter note. Clock IN yields one pulse per input edge. The ratio is independent of the physical Clock OUT ratio. The output is a short pulse from 0 V to +5 V.

From firmware 0.2.49, Clock OUT and CV Clock use a 5 ms high pulse for every Sync source. If multiplying Clock IN would leave no low interval, the output falls back to the input rate. Edges that arrive while an output is busy can be skipped.

DAC8568C calibration uses `CV_CALIBRATION=20`. Key 0 selects the operation: 0 begin, 1 record, 2 save, 3 cancel, or 4 query. Writes require key 2 for the current boot session ID. Record, save, and cancel also require key 1 for the calibration token. Record takes key 3 for the zero-based measurement step and key 4 for the measured signed millivolts at the CV jack. Firmware outputs nominal +5000, 0, and −5000 mV on each output in order. A successful response gives the calibration token at key 0 and the next step at key 1. Step 24 means the results can be saved. Query takes key 0 and returns `{0:0,1:0|1}` to indicate whether a calibration table is loaded. It leaves outputs unchanged. Calibration suspends MIDI-driven CV. Cancel, Control disconnect, or two minutes of inactivity resets outputs to 0 V before ordinary mappings resume. Save writes one calibration table for all eight outputs and leaves existing MIDI assignments unchanged.

Note Pitch retains its 0 V reference note and 1 V/oct slope. The voltage range sets its limits. CC and both Aftertouch modes map 0–127 to the range endpoints. Note On Velocity uses valid velocities 1–127. Pitch Bend maps 0, 8192, and 16383 to the lower limit, midpoint, and upper limit. Default ranges are −5 to +5 V for Note Pitch and Pitch Bend and 0 to +5 V for the remaining variable-level modes. Gate and Start/Stop retain fixed levels. From firmware 0.2.36, the device saves all eight assignments, voices, smoothing settings, and voltage ranges in one NVS record and applies them after successful persistence. The record is restored at boot. Initial defaults are CH1 Note Pitch and CH2–CH8 unassigned.

See [USB_CONTROL.md](USB_CONTROL.md) for USB MIDI SysEx framing, sessions, and Apple transport details.

### CV Stream

`CV_STREAM=24` provides a CV output lease, a main Sync snapshot, and voltage frame scheduling. Writes require the current boot `session_id` and a ready USB or BLE Control connection. Older firmware returns UNSUPPORTED.

| Operation | Request |
| --- | --- |
| 0 Status | `{0:0}` |
| 1 Claim | `{0:1,1:output_mask,2:session_id}` |
| 2 Write | `{0:2,1:lease,2:session_id,3:start_us,4:interval_us,5:samples}` |
| 3 Release | `{0:3,1:lease,2:session_id}` |

Bits 0–7 of the output mask map to CV 1–8. Valid masks range from 1 to 255. Only one output lease may be active at a time. The selected channels switch to stream output when the first frame becomes due. On explicit release or disconnect, the device drops pending frames and restores the current CV Assignment targets for those channels. Calibration retains its existing priority.

`samples` is frame-major. For each frame, supply one integer millivolt value per selected channel in ascending channel order, in the range −5000 to +5000. Encode each value as four lowercase hexadecimal digits. For example, `ec7800001388` represents −5000, 0, and +5000 mV. The device validates each batch atomically. The queue holds up to 64 frames and the Control payload limit is 256 bytes. Scheduled frames are due at `start_us + n * interval_us` and must follow all queued frames. The minimum interval is 1000 µs and the last frame may be scheduled up to two seconds ahead. A single frame with zero interval can specify a future start. Set both start and interval to zero for an immediate write that replaces the queue. Once the queue empties, the device holds the last frame. Failed writes leave the queue unchanged. A full queue returns BUSY and an ordering conflict returns CONFLICT.

Successful responses include the current connection's lease ID at key 0 (0 means no lease), free queue slots at key 1, and device monotonic time in microseconds modulo 2³² at key 2. Status responses add keys 3–15 in this order: main Sync source (as in GET_CONFIG), ratio, timing epoch, tick timestamp, tick interval, low 32 bits of the tick counter, scheduled external clock pulse count, playing state, transport message, transport revision, transport timestamp, Song Position, and the connection's output mask. Use signed 32-bit time differences to handle timestamp wraparound. Sync reflects the selected source and ratio. CV frames become due on the device clock.

## USB/BLE Control session exclusivity

USB MIDI SysEx and BLE both go through `control_link` before calling the shared service. Start every new transport session with an empty-map `GET_DEVICE_INFO` request. A valid USB handshake can claim the session immediately. For BLE, press the module button once when the client prompts and the main LED flashes green, then complete the handshake on the same connection. Requests sent before the handshake return `NOT_READY` (6). Handshakes and commands from another transport return `BUSY` (4) before reaching the service.

Press the user button once to start Bluetooth discovery. The four jack LEDs sweep back and forth. Establishing a physical BLE link ends discovery, and the client can still start the Control handshake. The connection becomes ready once the entire USB response is queued or all BLE response indications have been acknowledged. The main LED fades in and out once over one second, in orange for USB or blue for BLE, then stays that color. Repeated device info reads leave the LED steady.

An explicit SysEx close, a timeout, USB going offline, BLE disconnecting, or unsubscribing from Control indications releases the session and invalidates its epoch and all earlier epochs. Even a queued worker that reaches the handshake after disconnecting cannot claim the session. Control advertising resumes when a BLE Control session ends and a link slot is free. To enter or exit BLE MIDI discovery, hold the button for at least two seconds and release it. The Control session stays active. Release events from stale epochs or other transports leave the current session and discovery state intact. A request from an old epoch cannot claim the session again. An operation already in the service may finish, including an NVS save, but its response cannot mark a new connection ready. After a disconnect, do not automatically replay changes or saves.

## MIDI routing, latency, and Clock OUT (configuration schema 10)

The Control frame remains v1. ConfigSnapshot returns 16 fields. Keys 0–6 retain their meaning. Key 7 is the `midi_inputs` bitmap (BLE=1, USB=2, TRS=4), 8 is `ble_buffer_ms` (0–250), 9 is `clock_source` (BLE=0, USB=1, TRS=2, Clock IN=3, Ableton Link=4, Internal=5), 10 is `outputs` (USB=2, TRS=4, Clock OUT=8), 11 is `midi_clock_out:bool`, 12 is `usb_role:uint32` (1 Device, 2 Host, 3 Auto/Try.SNK, applied at next boot), 13 is `clock_ratio:int` (schema 8 and later), 14 is `link_snap:bool` (schema 9 and later, enabled by default), and 15 is `internal_bpm` (20–300, default 120). BLE MIDI TX is unavailable. Leave bit 0 of `outputs` clear.

The SET_CONFIG routing request `{0:expected_revision,2:session_id,5:midi_inputs,6:clock_source,7:outputs,8:midi_clock_out}` applies all four parameters atomically. Logging `{0,1,2}` and buffering `{0,2,4}` retain their layouts. Legacy input selection `{0,2,3}` selects a single input and makes the clock follow that source. The request layouts are mutually exclusive and use the existing revision and session checks. The response contains the full effective configuration. Older clients can still save explicitly.

Performance messages are merged from the enabled inputs. Clock, Start, Continue, Stop, and Song Position are accepted only from the selected clock source, independently of the performance input switches. USB does not echo USB input. Other eligible messages go to the selected outputs. The MIDI clock switch leaves physical Clock OUT independent. Each valid Clock IN pulse generates one F8 and optionally one Clock OUT pulse (1:1, with no PPQN conversion or Start/Stop messages). For the same note and channel, the device tracks each source and destination. It sends Note Off only after all sources release the note. The last processed CC takes effect, with no priority override.

A routing change increments an internal epoch, flushes pending playback, and clears notes on the previous MIDI destinations. Changing latency while BLE is an enabled input or clock source also clears pending playback. Normal is 75 ms and Low latency is 0 ms. This buffer applies only to BLE. USB and TRS route directly. IN monitoring uses the receive timestamp and OUT monitoring records at the transmitter. Hardware still counts Clock IN edges separately from the MIDI monitor ports.

Set the Internal BPM with SET_CONFIG key 12. Selecting Internal or booting with it selected sends Start, then sends clock at 24 PPQN to the enabled MIDI outputs. Clock OUT applies its ratio to the quarter-note interval. A short press of Func toggles Stop/Start and triggers any assigned Stop/Start CV outputs. Pending BLE Control pairing takes priority. Playback state is stored in RAM only.

NVS schema 10 appends a two-byte little-endian BPM to schema 9. NVS schema 9 uses 14 bytes in this order: `FMCF`, schema, monitor, inputs, ble_buffer_ms, clock_source, outputs, midi_clock_out, usb_role, clock_ratio+8, link_snap. Schema 8 uses the first 13 bytes. Schemas 1–3 use 8 bytes, schema 4 uses 11 bytes, and schemas 5–7 use 12 bytes. Migration preserves existing parameters and defaults the ratio to ×1. An explicit save updates NVS. Dart and Python can read schemas 1–10.

Set Link quantization with `SET_CONFIG {0:expected_revision,2:session_id,11:link_snap}`.

Set the Clock OUT ratio with `SET_CONFIG {0:expected_revision,2:session_id,10:clock_ratio}`. Values `-8..-2` divide the clock. Values `1..8` multiply the clock or keep its original rate. The ratio is independent of performance routing. With Link selected, the ratio is based on the Link beat. With BLE, USB, or TRS MIDI selected, physical Clock OUT treats every 24 F8 messages as a beat and sends one pulse per beat at ×1. Clock IN uses each input edge as the reference. USB and TRS forward external MIDI Clock at its original rate. Starting with firmware 0.1.1, selecting Link and enabling `midi_clock_out` sends 24 F8 messages per beat to the selected MIDI outputs on the Link timeline. When a peer is present, the clock continues while playback is stopped. FA and FC follow the same Link Start/Stop schedule.

## Ableton Link status

`GET_LINK_STATUS=9` takes an empty map. The response has key 0 `wifi_online:bool` (the station has an IPv4 address), key 1 `enabled:bool` (Link is enabled), key 2 `peers:uint32`, and key 3 `tempo_millibpm:uint32`. With clock source 4 selected and the ratio set to ×1, physical Clock OUT emits one 1 ms pulse per beat. It stays low when there are no peers. This clock source drives the jack. Performance MIDI still follows the configured inputs and destinations.

## USB status (backward-compatible read-only extension)

`GET_BLE_MIDI_STATUS=23` takes an empty map. It returns `{0: state}`, where 0 means idle, 1 means BLE MIDI is advertising, and 2 means a BLE MIDI session is connected. This state is independent of the Control transport.

`GET_USB_STATUS=7` takes an empty map. The response keys are 0 `mode` uint (0 negotiating, 1 Device, 2 Host), 1 `enabled` bool, 2 `mounted` bool, 3 `vbus_enabled` bool (requested state, without voltage readback), 4 `vid` uint, 5 `pid` uint, 6 `midi_port` uint (zero-based), 7 `cable` uint (within the endpoint), 8 `rx_events` uint, 9 `rx_dropped` uint, 10 `io_errors` uint, 11 `product` text, and 12 `active_policy` uint (1 Device, 2 Host, 3 Auto). Older firmware omits key 12, so the client falls back to `mode`. The application registers a status provider at startup. The service operates independently of USB drivers and hardware. It returns `UNSUPPORTED` when no provider is registered. Clients tolerate older firmware that lacks this command. In Host RX-only mode, disable the USB output controls and preserve the saved routing bits.

Starting with 0.2.26, BLE clients poll with `GET_STATUS_SNAPSHOT=28`, which takes an empty map. Response keys 0–12 match GET_USB_STATUS. At key 13, bit 0 indicates Wi-Fi online, bit 1 indicates Link enabled, and bits 2–3 hold the BLE MIDI state (0 idle, 1 discoverable, 2 connected). Keys 14 and 15 hold the peer count and tempo in thousandths of a BPM. The three services are sampled in sequence within one request. If older firmware returns `UNSUPPORTED`, the client uses the original commands for the rest of the connection.

Version 0.2.34 adds `USB_MIDI_PORT=29`. An empty map returns `{0: number of mounted Host MIDI input ports}`. Write `{0:port,1:(vid<<16)|pid,2:session_id}` to select a zero-based port. Starting with 0.2.36, firmware persists port selection by VID/PID. Starting with 0.2.37, a storage failure returns `STORAGE_ERROR` and a device disconnect during the switch returns `CONFLICT`. Success returns an empty map. Key 6 of the next snapshot gives the actual selected port. Older clients continue to use command 28.

## USB roles and reboot

The SET_CONFIG role request `{0:expected_revision,2:session_id,9:usb_role}` selects 1 Device, 2 Host, or 3 Auto. A change increments the revision and persists the policy, which takes effect at the next reboot. Starting with ConfigSnapshot schema 6, key 12 reports the pending boot policy. GET_USB_STATUS `mode` reports the current role, which can differ. In Auto mode, the policy stays at 3 and the actual role is selected on each attachment. With nothing attached, neither USB stack starts. Compare pending settings against `active_policy`.

`REBOOT=8` takes `{0:expected_revision,2:session_id}` and requires write permission, the current boot session, a matching revision, and saved configuration. Unsaved changes or a revision conflict return `CONFLICT` with the effective configuration. Success also returns the effective configuration. The application starts cleanup and reboots only after the reply is sent and acknowledged. Closing the connection after acknowledgment leaves the accepted reboot scheduled. Do not automatically retry if the connection drops or the reply fails. A reboot changes the boot session, so close the old connection and repeat the handshake. Save configuration before requesting a reboot.

## Wi-Fi provisioning

BLE and USB SysEx share the following commands. The module's ESP32-S3 scans for nearby 2.4 GHz open or password-protected networks.

| Command | Request | Successful response |
| --- | --- | --- |
| `START_WIFI_SCAN=10` | `{2: session_id}` | `{0: scan_id}`, reusing the current scan ID while a scan is in progress |
| `GET_WIFI_SCAN=11` | `{0: scan_id, 1: offset}`, starting at 0 | `{0: next_offset, 1+3*i: ssid, 2+3*i: rssi, 3+3*i: secured}`, up to five entries per page. `next_offset=0` marks the end |
| `SET_WIFI=12` | `{0: false, 2: session_id}` | Starting with 0.2.13, disconnects Wi-Fi and retains credentials. Reprovision or reboot to reconnect |
| `SET_WIFI=12` | `{0: ssid, 1: password, 2: session_id}` | An empty map indicates the credentials are saved to NVS and a reconnect is scheduled |

Scan commands may return `BUSY` while a scan is pending or the station is connecting. Clients can retry after a short delay. An SSID must be 1–32 UTF-8 bytes. Use an empty password for open networks, or an 8–63 byte password or 64-digit hexadecimal key for protected networks. Starting a scan or saving credentials follows the existing write permission and boot session rules. Saving over BLE also requires an encrypted link. Check `GET_LINK_STATUS.wifi_online` to confirm connectivity.

### Signed firmware updates

`START_OTA=25` takes `{0: install:bool, 2: session_id:uint32}` and returns an empty map on success. Use `false` to check the fixed release endpoint and `true` to install the image selected by the check. Writes require the current boot session and, on BLE, link encryption. Save the configuration before installing.

`GET_OTA_STATUS=26` takes an empty map. Response keys 0–4 report the stage, bytes written, image size in bytes, ESP error code, and candidate version. Stage values 0–6 are idle, checking, ready, writing, rebooting, failed, and current. Starting with 0.2.10, the module reports rebooting with error code 0 after switching boot slots. If it must reboot after an installation failure, it reports a nonzero error code. On receiving the final result, Control acknowledges it with `{0:true, 2:session_id}` using the same command. The module reboots on acknowledgment or waits up to 10 seconds if the client is offline. Older or single-slot firmware may return `UNSUPPORTED`. After installation, reconnect and read the device version to confirm the result.

### Native USB firmware upload (command 27)

After the USB SysEx session completes the GET_DEVICE_INFO handshake, send an empty CBOR map to check support. Each data frame carries a little-endian uint32 total length, a little-endian uint32 file offset, and 1–248 raw data bytes. Standard request IDs, CRCs, and responses still apply. Wait for a successful response with the matching ID before sending the next frame. Offset 0 starts a new file and subsequent offsets must be contiguous. A disconnect or 15 seconds without a valid block discards the partial file. The last response confirms submission to the installation worker. Verify the final result with GET_OTA_STATUS and check the firmware version after reconnecting. This command is available over USB only.

### USB HID Game Pad Learn (0.2.42)

Commands 31/32 extend GET/SET_CV_VOICE_ASSIGNMENT(S) with the same output, pair, session and 16-field response layout. Existing MIDI words and voltage ranges retain their encoding. A HID mapping uses bit 31 of the mapping word, bits 30–28 for kind (0 stick, 1 trigger, 2 button), bits 27–20 for interface, 19–12 for report ID (0 for unnumbered reports), 11–8 for occurrence and 7–0 for usage. Its second word carries VID in the high half and PID in the low half. Older assignment commands present HID slots as unassigned. On boot, read the 64-byte cv_v2 record or fall back to the 48-byte cv_v1 record. Only a changed assignment commits cv_v2.

PAD_LEARN (30) takes {0: action, 1: token, 2: boot session}. Begin (1, token 0) returns a new token at key 0. End (0) releases the matching connection's token. Capture lasts up to 12 seconds. While listening, GET_MIDI_MONITOR with CV Learn filter accepts the token at key 4 and returns either the existing MIDI batch or a two-field HID candidate (key 0 binding, key 1 VID/PID). No HID report is appended to the diagnostic ring. Reading a candidate leaves all outputs and saved settings unchanged. Control commits through the ordinary per-output assignment operation.

0.2.43 adds PAD_LEARN action 3 to begin paired-stick capture. Action 1 retains single-axis capture for earlier clients. A paired monitor candidate carries X binding, VID/PID and Y binding at keys 0–2. SET_CV_STICK_PAIR (33) takes X output, X binding, boot session, Y binding, VID/PID and Y output at keys 0–5. Outputs must differ. The module checks the Y slot under the assignment write lock and commits both bindings in one cv_v2 record, returning the normal 16-field assignment snapshot. An occupied Y slot returns CONFLICT unless the request exactly repeats the existing pair.
