import AVFoundation
import Flutter
import UIKit

private final class FluteBreathMailbox {
  private let lock = NSLock()
  private var latest: FluteBreathReading?

  func publish(_ reading: FluteBreathReading) {
    lock.lock()
    latest = reading
    lock.unlock()
  }

  func take() -> FluteBreathReading? {
    lock.lock()
    defer { lock.unlock() }
    let result = latest
    latest = nil
    return result
  }
}

final class FluteBreathHost: NSObject, FlutterStreamHandler {
  private enum CaptureError: Error { case unavailable }

  private let session = AVAudioSession.sharedInstance()
  private let channel: FlutterEventChannel
  private var sink: FlutterEventSink?
  private var engine: AVAudioEngine?
  private var timer: Timer?
  private var inputID: String?
  private var generation = 0
  private var interrupted = false
  private var sessionActive = false

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterEventChannel(name: "fm_link/flute_breath", binaryMessenger: messenger)
    super.init()
    channel.setStreamHandler(self)
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(interruption(_:)),
                       name: AVAudioSession.interruptionNotification, object: session)
    center.addObserver(self, selector: #selector(routeChanged),
                       name: AVAudioSession.routeChangeNotification, object: session)
    center.addObserver(self, selector: #selector(mediaReset),
                       name: AVAudioSession.mediaServicesWereResetNotification, object: session)
    center.addObserver(self, selector: #selector(background),
                       name: UIApplication.didEnterBackgroundNotification, object: nil)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    stopCapture()
    generation += 1
    let current = generation
    interrupted = false
    sink = events
    emit("permission")
    let permission: (Bool) -> Void = { [weak self] granted in
      DispatchQueue.main.async {
        guard let self, self.generation == current, self.sink != nil else { return }
        if granted {
          self.startCapture()
        } else {
          self.emit("denied")
        }
      }
    }
    if #available(iOS 17.0, *) {
      AVAudioApplication.requestRecordPermission(completionHandler: permission)
    } else {
      session.requestRecordPermission(permission)
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    generation += 1
    sink = nil
    stopCapture()
    return nil
  }

  private func startCapture() {
    guard sink != nil, engine == nil, !interrupted,
          UIApplication.shared.applicationState != .background else { return }
    emit("calibrating")
    do {
      try session.setCategory(.record, mode: .measurement)
      try session.setPreferredIOBufferDuration(0.010)
      try session.setActive(true)
      sessionActive = true
      let input = session.availableInputs?.first { $0.portType == .builtInMic }
      if let input { try session.setPreferredInput(input) }
      guard input != nil, session.currentRoute.inputs.first?.portType == .builtInMic else {
        throw CaptureError.unavailable
      }
      inputID = currentInputID
      let engine = AVAudioEngine()
      let node = engine.inputNode
      let format = node.outputFormat(forBus: 0)
      guard format.sampleRate >= 8000, format.channelCount > 0,
            format.commonFormat == .pcmFormatFloat32 else {
        throw CaptureError.unavailable
      }
      let mailbox = FluteBreathMailbox()
      var detector = FluteBreathDetector(sampleRate: format.sampleRate)
      node.installTap(onBus: 0, bufferSize: 512, format: format) { pcm, _ in
        guard let samples = pcm.floatChannelData?[0] else { return }
        let step = pcm.stride
        let count = Int(pcm.frameLength) * step
        if let reading = detector.process(
          UnsafeBufferPointer(start: samples, count: count), step: step
        ) {
          mailbox.publish(reading)
        }
      }
      self.engine = engine
      engine.prepare()
      try engine.start()

      var last = ProcessInfo.processInfo.systemUptime
      var lastSent = last
      var delivered: FluteBreathReading?
      let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
        guard let self else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let reading = mailbox.take() {
          last = now
          // Repeated readings only need a heartbeat for Flutter's watchdog.
          if reading != delivered || now - lastSent >= 0.25 {
            delivered = reading
            lastSent = now
            self.sink?([reading.level, reading.state])
          }
        } else if now - last > 0.75 {
          self.stopCapture()
          self.emit("timeout")
        }
      }
      timer.tolerance = 0.002
      self.timer = timer
      RunLoop.main.add(timer, forMode: .common)
    } catch {
      stopCapture()
      emit("unavailable")
    }
  }

  private var currentInputID: String? {
    guard let port = session.currentRoute.inputs.first else { return nil }
    return port.uid + "/" + (port.selectedDataSource?.dataSourceID.stringValue ?? "")
  }

  @objc private func routeChanged() {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.engine != nil, self.currentInputID != self.inputID else { return }
      self.stopCapture(deactivate: false)
      self.startCapture()
    }
  }

  @objc private func mediaReset() {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.engine != nil else { return }
      self.stopCapture(deactivate: false)
      self.sessionActive = false
      self.startCapture()
    }
  }

  @objc private func interruption(_ notification: Notification) {
    guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
    let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
    DispatchQueue.main.async { [weak self] in
      guard let self, self.sink != nil else { return }
      if type == .began {
        self.interrupted = true
        self.stopCapture(deactivate: false)
        self.sessionActive = false
        self.emit("interrupted")
      } else if self.interrupted {
        self.interrupted = false
        if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
          self.startCapture()
        }
      }
    }
  }

  @objc private func background() {
    generation += 1
    stopCapture()
    emit("paused")
  }

  private func emit(_ state: String) {
    sink?([0.0, state])
  }

  private func stopCapture(deactivate: Bool = true) {
    timer?.invalidate()
    timer = nil
    if let engine {
      engine.stop()
      engine.inputNode.removeTap(onBus: 0)
    }
    engine = nil
    inputID = nil
    if deactivate && sessionActive {
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
      sessionActive = false
    }
  }
}
