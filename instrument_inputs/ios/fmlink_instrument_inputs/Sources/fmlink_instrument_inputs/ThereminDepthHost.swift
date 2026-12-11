import AVFoundation
import Flutter
import UIKit

final class ThereminDepthHost: NSObject, FlutterStreamHandler {
  private let channel: FlutterEventChannel
  private let sessionQueue = DispatchQueue(label: "fm_link.theremin.session")
  private var capture: ThereminDepthCapture?
  private var poll: Timer?
  private var sink: FlutterEventSink?
  private var generation = 0

  private static var frontTrueDepth: AVCaptureDevice? {
    AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front)
  }

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterEventChannel(name: "fm_link/theremin_depth", binaryMessenger: messenger)
    super.init()
    channel.setStreamHandler(self)
    FlutterMethodChannel(name: "fm_link/theremin_capabilities", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        if call.method == "hasTrueDepth" {
          result(Self.frontTrueDepth != nil)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    NotificationCenter.default.addObserver(
      self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification,
      object: nil)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    stop()
    sink = events
    let generation = self.generation
    guard let camera = Self.frontTrueDepth else {
      fail("unavailable")
      return nil
    }
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      start(camera)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
        DispatchQueue.main.async {
          guard let self, self.generation == generation else { return }
          if allowed { self.start(camera) } else { self.fail("permission") }
        }
      }
    default:
      fail("permission")
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stop()
    return nil
  }

  private func start(_ camera: AVCaptureDevice) {
    let capture = ThereminDepthCapture()
    self.capture = capture
    sessionQueue.async { [weak self] in
      guard !capture.start(camera) else { return }
      DispatchQueue.main.async { [weak self] in
        guard self?.capture === capture else { return }
        self?.fail("capture")
      }
    }
    var emptyPolls = 0, receivedFrame = false
    let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self, weak capture] _ in
      guard let self, let capture else { return }
      guard let orientation = Self.landscapeOrientation(), let pixels = capture.takePixels() else {
        emptyPolls += 1
        if emptyPolls >= (receivedFrame ? 60 : 90) { self.fail("capture") }
        return
      }
      emptyPolls = 0
      receivedFrame = true
      let rotated = orientation == .landscapeLeft
      self.sink?([rotated, Self.screenPixels(pixels, rotated: rotated)] as [Any])
    }
    timer.tolerance = 0.003
    poll = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  private static func landscapeOrientation() -> UIInterfaceOrientation? {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive && $0.windows.contains(where: \.isKeyWindow) }
    guard let scene else { return nil }
    let orientation: UIInterfaceOrientation
    if #available(iOS 26.0, *) {
      orientation = scene.effectiveGeometry.interfaceOrientation
    } else {
      orientation = scene.interfaceOrientation
    }
    return orientation.isLandscape ? orientation : nil
  }

  private static func screenPixels(_ pixels: [UInt16], rotated: Bool) -> FlutterStandardTypedData {
    let width = ThereminDepthCapture.width, height = ThereminDepthCapture.height
    let scanWidth = width / 2
    var bytes = Data(count: scanWidth * height * MemoryLayout<UInt16>.size)
    bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
      let target = buffer.bindMemory(to: UInt16.self)
      for y in 0..<height {
        let sourceRow = (rotated ? height - 1 - y : y) * width
        // Send only the left half after applying the screen rotation and mirror.
        for x in 0..<scanWidth {
          let sourceX = rotated ? x : width - 1 - x
          target[y * scanWidth + x] = pixels[sourceRow + sourceX].littleEndian
        }
      }
    }
    return FlutterStandardTypedData(bytes: bytes)
  }

  private func fail(_ code: String) {
    sink?(FlutterError(code: code, message: nil, details: nil))
    sink?(FlutterEndOfEventStream)
    stop()
  }

  @objc private func didEnterBackground(_ notification: Notification) {
    stop()
  }

  private func stop() {
    generation += 1
    sink = nil
    poll?.invalidate()
    poll = nil
    if let capture {
      sessionQueue.async { capture.stop() }
      self.capture = nil
    }
  }
}

private final class ThereminDepthCapture: NSObject, AVCaptureDepthDataOutputDelegate {
  static let width = 48, height = 36
  private let session = AVCaptureSession()
  private let output = AVCaptureDepthDataOutput()
  private let samples = DispatchQueue(label: "fm_link.theremin.depth")
  private let lock = NSLock()
  private var latest: [UInt16]?

  func start(_ camera: AVCaptureDevice) -> Bool {
    session.beginConfiguration()
    let configured = configure(camera)
    session.commitConfiguration()
    guard configured else { return false }
    session.startRunning()
    return session.isRunning
  }

  private func configure(_ camera: AVCaptureDevice) -> Bool {
    guard let input = try? AVCaptureDeviceInput(device: camera),
          session.canAddInput(input) else { return false }
    session.sessionPreset = .inputPriority
    session.addInput(input)

    // VGA is sufficient for a 48 × 36 map. Prefer a metric depth format.
    let formats = camera.formats.filter { !$0.supportedDepthDataFormats.isEmpty }
    guard let format = formats.first(where: {
      CMVideoFormatDescriptionGetDimensions($0.formatDescription).width == 640
    }) ?? formats.first,
      let depthFormat = format.supportedDepthDataFormats.first(where: {
        CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat16
      }) ?? format.supportedDepthDataFormats.first
    else { return false }
    do {
      try camera.lockForConfiguration()
      camera.activeFormat = format
      camera.activeDepthDataFormat = depthFormat
      camera.unlockForConfiguration()
    } catch {
      return false
    }

    guard session.canAddOutput(output) else { return false }
    output.isFilteringEnabled = false
    output.setDelegate(self, callbackQueue: samples)
    session.addOutput(output)
    guard let connection = output.connection(with: .depthData) else { return false }
    // Configure a fixed UIKit orientation so the camera's sensor mounting
    // (including landscape-mounted iPad cameras) is handled by AVFoundation.
    guard connection.isVideoOrientationSupported else { return false }
    connection.videoOrientation = .landscapeRight
    if connection.isVideoMirroringSupported {
      connection.automaticallyAdjustsVideoMirroring = false
      connection.isVideoMirrored = false
    }
    return true
  }

  func stop() {
    output.setDelegate(nil, callbackQueue: nil)
    if session.isRunning { session.stopRunning() }
  }

  func takePixels() -> [UInt16]? {
    lock.lock()
    defer { lock.unlock() }
    let pixels = latest
    latest = nil
    return pixels
  }

  func depthDataOutput(
    _ output: AVCaptureDepthDataOutput, didOutput depthData: AVDepthData,
    timestamp: CMTime, connection: AVCaptureConnection
  ) {
    let map = depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32).depthDataMap
    guard CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { return }
    defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(map) else { return }
    let width = CVPixelBufferGetWidth(map), height = CVPixelBufferGetHeight(map)
    let stride = CVPixelBufferGetBytesPerRow(map)
    let columns = Self.width, rows = Self.height
    var pixels = [UInt16](repeating: 0, count: columns * rows)
    for y in 0..<rows {
      let row = base.advanced(by: ((2 * y + 1) * height / (2 * rows)) * stride)
        .assumingMemoryBound(to: Float32.self)
      for x in 0..<columns {
        let meters = row[(2 * x + 1) * width / (2 * columns)]
        if meters.isFinite && meters >= 0.10 && meters <= 2 {
          pixels[y * columns + x] = UInt16((meters * 1000).rounded())
        }
      }
    }
    lock.lock()
    latest = pixels
    lock.unlock()
  }
}
