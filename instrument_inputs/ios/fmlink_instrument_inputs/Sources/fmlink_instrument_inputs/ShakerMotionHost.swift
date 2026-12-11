import AVFoundation
import CoreMotion
import Flutter
import os
import simd

final class ShakerMotionHost: NSObject, FlutterStreamHandler {
  private let manager: CMMotionManager
  private let channel: FlutterEventChannel
  private var listeningID: UUID?
  private var audio: ShakerAudio?

  init(messenger: FlutterBinaryMessenger, manager: CMMotionManager) {
    self.manager = manager
    channel = FlutterEventChannel(name: "fm_link/shaker_motion", binaryMessenger: messenger)
    super.init()
    channel.setStreamHandler(self)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    stop()
    guard manager.isGyroAvailable else {
      events(FlutterError(code: "unavailable", message: "Gyroscope is unavailable.", details: nil))
      return nil
    }

    let audio = ShakerAudio()
    self.audio = audio
    do {
      try audio.start()
    } catch {
      audio.stop()
      self.audio = nil
      NSLog("Shaker audio could not start: %@", error.localizedDescription)
    }
    let id = UUID()
    var gesture = ShakerGyroGesture()
    var lastGateLevel = 0
    listeningID = id
    manager.gyroUpdateInterval = 1.0 / 120
    manager.startGyroUpdates(to: .main) { [weak self] data, error in
      guard let self, self.listeningID == id else { return }
      if let error {
        self.stop()
        events(FlutterError(code: "unavailable", message: error.localizedDescription, details: nil))
        return
      }
      guard let rate = data?.rotationRate else { return }
      let result = gesture.update(SIMD3(rate.x, rate.y, rate.z))
      self.audio?.update(level: Float(sqrt(result.level)), accent: result.accent)
      // Send changes in the normalized linear speed. Round active levels up
      // so the zero value remains reserved for the gyro's stop threshold.
      let gateLevel = Int((result.level * 32).rounded(.up))
      if gateLevel != lastGateLevel {
        lastGateLevel = gateLevel
        events(gateLevel)
      }
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stop()
    return nil
  }

  private func stop() {
    listeningID = nil
    manager.stopGyroUpdates()
    audio?.stop()
    audio = nil
  }
}

private struct ShakerGyroGesture {
  private var direction: SIMD3<Double>?

  mutating func update(_ rate: SIMD3<Double>) -> (level: Double, accent: Bool) {
    let speed = simd_length(rate)
    let onset = 0.65
    let stop = 0.28
    guard speed > stop else {
      direction = nil
      return (0, false)
    }
    let axis = rate / speed
    let accent = speed >= onset
      && (direction.map { simd_dot($0, axis) < -0.35 } ?? true)
    if accent { direction = axis }
    guard direction != nil else { return (0, false) }
    return (min(1, (speed - stop) / 7), accent)
  }
}

private final class ShakerAudio {
  private enum AudioError: Error { case noOutputFormat }
  private let engine = AVAudioEngine()
  private let state = ShakerAudioState()
  private var lastLevel: Float = 0
  private var previousSession: (AVAudioSession.Category, AVAudioSession.Mode,
    AVAudioSession.CategoryOptions, TimeInterval)?

  func start() throws {
    let session = AVAudioSession.sharedInstance()
    previousSession = (session.category, session.mode, session.categoryOptions,
      session.preferredIOBufferDuration)
    try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
    try? session.setPreferredIOBufferDuration(0.005)
    try session.setActive(true)

    let sampleRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
    guard sampleRate > 0,
          let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)
    else { throw AudioError.noOutputFormat }
    let state = self.state
    let rateScale = 48000 / Float(format.sampleRate)
    let source = AVAudioSourceNode(format: format) { _, _, frames, list in
      let buffer = UnsafeMutableAudioBufferListPointer(list)[0]
      guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
      state.render(samples, count: Int(frames), rateScale: rateScale)
      return noErr
    }
    engine.attach(source)
    engine.connect(source, to: engine.mainMixerNode, format: format)
    engine.prepare()
    try engine.start()
  }

  func update(level: Float, accent: Bool) {
    guard level != lastLevel || accent else { return }
    lastLevel = level
    state.update(level: level, accent: accent)
  }

  func stop() {
    engine.stop()
    if let (category, mode, options, duration) = previousSession {
      let session = AVAudioSession.sharedInstance()
      try? session.setActive(false, options: [.notifyOthersOnDeactivation])
      try? session.setCategory(category, mode: mode, options: options)
      try? session.setPreferredIOBufferDuration(duration)
      previousSession = nil
    }
  }
}

/// Transfers the latest gyro level to the audio thread. Rendering never waits
/// for a lock and its filter and envelope state are owned by the audio thread.
private final class ShakerAudioState {
  private var lock = os_unfair_lock_s()
  private var level: Float = 0
  private var stroke: UInt = 0

  private var target: Float = 0
  private var lastStroke: UInt = 0
  private var envelope: Float = 0
  private var accent: Float = 0
  private var fast: Float = 0
  private var slow: Float = 0
  private var grain: Float = 0
  private var random: UInt32 = 0x71a3482b

  func update(level: Float, accent: Bool) {
    os_unfair_lock_lock(&lock)
    self.level = level
    if accent { stroke &+= 1 }
    os_unfair_lock_unlock(&lock)
  }

  func render(_ samples: UnsafeMutablePointer<Float>, count: Int, rateScale: Float) {
    if os_unfair_lock_trylock(&lock) {
      target = level
      if lastStroke != stroke {
        lastStroke = stroke
        accent = level > 0 ? 1 : 0
      }
      os_unfair_lock_unlock(&lock)
    }
    if target == 0 && envelope < 0.0001 {
      envelope = 0
      accent = 0
      grain = 0
      samples.update(repeating: 0, count: count)
      return
    }
    if target == 0 { accent = 0 }
    for index in 0..<count {
      envelope += (target - envelope) * 0.012 * rateScale
      accent *= 1 - 0.0022 * rateScale
      random = 1664525 &* random &+ 1013904223
      let noise = Float(Int32(bitPattern: random)) / 2147483648
      fast += (noise - fast) * 0.44 * rateScale
      slow += (noise - slow) * 0.07 * rateScale
      if envelope > 0.0001 && noise > 1 - envelope * 0.025 {
        grain = 1
      }
      grain *= 1 - 0.014 * rateScale
      let rattle = envelope * (0.18 + 0.56 * grain + 0.37 * accent)
      samples[index] = (fast - slow) * rattle
    }
  }
}
