import CoreMIDI
import Foundation

func usbMidiError(_ message: String) -> NSError {
  NSError(domain: "USB MIDI", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

/// USB MIDI 1.0 adapter. Call public methods on one serial queue.
final class MIDIControl {
  private var client = MIDIClientRef()
  private var input = MIDIPortRef()
  private var output = MIDIPortRef()
  private var destination = MIDIEndpointRef()
  private var lastReplyTime = -Double.infinity
  private var token = [UInt8]()
  private let condition = NSCondition()
  private var partial = [UInt8]()
  private var shortBytesRemaining = 0
  private var response: Data?
  private var expected = Data()
  private var acknowledged: UInt8?
  private static let prefix: [UInt8] = [0xf0, 0x7d, 70, 76, 1]
  init() {
    MIDIClientCreateWithBlock("USB MIDI Control" as CFString, &client) { _ in }
    MIDIOutputPortCreate(client, "Control out" as CFString, &output)
  }
  deinit { close(); MIDIClientDispose(client) }

  private func pairs() -> [(String, MIDIEndpointRef, MIDIEndpointRef)] {
    var result = [(String, MIDIEndpointRef, MIDIEndpointRef)]()
    for i in 0..<MIDIGetNumberOfDevices() {
      let device = MIDIGetDevice(i)
      var name: Unmanaged<CFString>?
      var offline: Int32 = 0
      guard MIDIObjectGetStringProperty(device, kMIDIPropertyName, &name) == 0,
            name?.takeRetainedValue() as String? == "Link USB",
            MIDIObjectGetIntegerProperty(device, kMIDIPropertyOffline, &offline) == 0, offline == 0 else { continue }
      for j in 0..<MIDIDeviceGetNumberOfEntities(device) {
        let entity = MIDIDeviceGetEntity(device, j)
        guard MIDIEntityGetNumberOfSources(entity) == 1, MIDIEntityGetNumberOfDestinations(entity) == 1 else { continue }
        let src = MIDIEntityGetSource(entity, 0), dst = MIDIEntityGetDestination(entity, 0)
        result.append(("\(src)/\(dst)", src, dst))
      }
    }
    return result
  }
  func devices() -> [[String: String]] { pairs().map { ["id": $0.0, "name": "FM Link USB MIDI"] } }
  func open(_ id: String) throws {
    close()
    guard let pair = pairs().first(where: { $0.0 == id }) else { throw usbMidiError("USB MIDI device disconnected.") }
    let session = UInt32.random(in: 1..<0x10000000)
    token = (0..<4).map { UInt8((session >> ($0 * 7)) & 127) }
    guard MIDIInputPortCreateWithBlock(client, "Control in" as CFString, &input, { [weak self] list, _ in
      self?.receive(list)
    }) == 0, MIDIPortConnectSource(input, pair.1, nil) == 0 else { throw usbMidiError("Could not open MIDI endpoints.") }
    destination = pair.2
  }
  private func receive(_ list: UnsafePointer<MIDIPacketList>) {
    condition.lock()
    defer { condition.unlock() }
    var packet = UnsafeRawPointer(list).advanced(by: MemoryLayout<MIDIPacketList>.offset(of: \.packet)!)
      .assumingMemoryBound(to: MIDIPacket.self)
    for _ in 0..<list.pointee.numPackets {
      let bytes = UnsafeRawPointer(packet).advanced(by: MemoryLayout<MIDIPacket>.offset(of: \.data)!)
        .assumingMemoryBound(to: UInt8.self)
      for byte in UnsafeBufferPointer(start: bytes, count: Int(packet.pointee.length)) { receive(byte) }
      packet = UnsafePointer(MIDIPacketNext(packet))
    }
  }

  private func receive(_ byte: UInt8) {
    switch byte {
    case 0xf8...0xff: break
    case 0xf0: partial = [byte]; shortBytesRemaining = 0
    case 0xf7:
      // Core MIDI can insert EOX at a fragment boundary before an interleaved
      // Clock. Keep the bounded partial until the declared reply is complete.
      if partial.count == 10, partial.starts(with: Self.prefix),
         (2...5).contains(partial[5]), partial.suffix(4).elementsEqual(token) {
        acknowledged = partial[5]
      } else if let frame = decode(), frame.count >= 20,
                frame.count == 20 + Int(frame[12]) + 256 * Int(frame[13]),
                frame[4] == 2, expected.count >= 20, frame[5] == expected[5],
                frame[8..<12] == expected[8..<12] {
        response = frame
      } else { return }
      partial.removeAll()
      condition.signal()
    case 0xc0...0xdf, 0xf1, 0xf3: shortBytesRemaining = 1
    case 0x80...0xef, 0xf2: shortBytesRemaining = 2
    case 0xf4...0xf6: shortBytesRemaining = 0
    default:
      if shortBytesRemaining > 0 { shortBytesRemaining -= 1 }
      else if partial.count == 326 { partial.removeAll() }
      else if !partial.isEmpty { partial.append(byte) }
    }
  }
  private func decode() -> Data? {
    guard partial.starts(with: Self.prefix + [1] + token) else { return nil }
    var data = Data(), index = 10
    while index < partial.count {
      let mask = partial[index]
      index += 1
      let count = min(7, partial.count - index)
      guard count > 0, mask >> count == 0 else { return nil }
      for bit in 0..<count { data.append(partial[index + bit] | (((mask >> bit) & 1) << 7)) }
      index += count
    }
    return data.count <= 276 ? data : nil
  }
  private func send(_ op: UInt8, _ data: Data = Data()) throws {
    var bytes = Self.prefix + [op] + token
    for i in stride(from: 0, to: data.count, by: 7) {
      let start = bytes.count
      bytes.append(0)
      for bit in 0..<min(7, data.count-i) {
        bytes[start] |= (data[i+bit] >> 7) << bit
        bytes.append(data[i+bit] & 127)
      }
    }
    bytes.append(0xf7)
    let storage = UnsafeMutableRawPointer.allocate(byteCount: 512, alignment: 8)
    defer { storage.deallocate() }
    let list = storage.bindMemory(to: MIDIPacketList.self, capacity: 1)
    MIDIPacketListAdd(list, 512, MIDIPacketListInit(list), 0, bytes.count, bytes)
    guard MIDISend(output, destination, list) == 0 else { throw usbMidiError("USB MIDI send failed.") }
  }
  func exchange(_ frame: Data) throws -> Data {
    guard (20...276).contains(frame.count) else { throw usbMidiError("Invalid Control frame.") }
    condition.lock()
    partial.removeAll()
    expected = frame
    response = nil
    condition.unlock()
    try send(1, frame)
    let deadline = Date().addingTimeInterval(3)
    condition.lock()
    defer { expected = Data(); condition.unlock() }
    // Opening a Core MIDI port can overlap driver discovery traffic. Repeat
    // only the read-only handshake, using its original ID and session token.
    if frame[5] == 1 && response == nil && !condition.wait(until: Date().addingTimeInterval(0.5)) {
      condition.unlock()
      do { try send(1, frame) } catch { condition.lock(); throw error }
      condition.lock()
    }
    while response == nil {
      if !condition.wait(until: deadline) { throw usbMidiError("USB MIDI request timed out.") }
    }
    lastReplyTime = ProcessInfo.processInfo.systemUptime
    return response!
  }
  private func lifecycle(_ op: UInt8) -> Bool {
    condition.lock()
    acknowledged = nil
    condition.unlock()
    guard (try? send(op)) != nil else { return false }
    let deadline = Date().addingTimeInterval(0.8)
    condition.lock()
    defer { condition.unlock() }
    while acknowledged != op {
      if !condition.wait(until: deadline) { return false }
    }
    return true
  }
  #if os(iOS)
  func setBackground(_ background: Bool) {
    if destination != 0 { _ = lifecycle(background ? 4 : 5) }
  }
  #endif
  func connected() -> Bool {
    guard destination != 0 else { return false }
    return ProcessInfo.processInfo.systemUptime - lastReplyTime < 0.5 || lifecycle(3)
  }
  func close() {
    if destination != 0 { _ = lifecycle(2) }
    if input != 0 { MIDIPortDispose(input); input = 0 }
    destination = 0
    lastReplyTime = -Double.infinity
    condition.lock()
    partial.removeAll()
    shortBytesRemaining = 0
    expected = Data()
    condition.unlock()
  }
}
