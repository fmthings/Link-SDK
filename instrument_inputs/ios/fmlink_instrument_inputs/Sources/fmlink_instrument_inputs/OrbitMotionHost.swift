import CoreMotion
import Flutter
import UIKit

final class OrbitMotionHost: NSObject, FlutterStreamHandler {
  private let manager: CMMotionManager
  private let channel: FlutterEventChannel
  private var poll: Timer?

  init(messenger: FlutterBinaryMessenger, manager: CMMotionManager) {
    self.manager = manager
    channel = FlutterEventChannel(name: "fm_link/orbit_motion", binaryMessenger: messenger)
    super.init()
    channel.setStreamHandler(self)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    stop()
    guard manager.isDeviceMotionAvailable else {
      events(FlutterError(code: "unavailable", message: "Device motion is unavailable.", details: nil))
      events(FlutterEndOfEventStream)
      return nil
    }
    let frames = CMMotionManager.availableAttitudeReferenceFrames()
    let frame: CMAttitudeReferenceFrame = frames.contains(.xArbitraryCorrectedZVertical)
      ? .xArbitraryCorrectedZVertical : .xArbitraryZVertical
    manager.deviceMotionUpdateInterval = 1.0 / 100
    manager.startDeviceMotionUpdates(using: frame)

    // Read the latest fused sample instead of queuing delivery for every update.
    var lastTimestamp = -Double.infinity
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
      guard let sample = self?.manager.deviceMotion, sample.timestamp > lastTimestamp,
            let scene = UIApplication.shared.connectedScenes
              .first(where: { $0 is UIWindowScene && $0.activationState == .foregroundActive })
              as? UIWindowScene
      else { return }
      let orientation: UIInterfaceOrientation
      if #available(iOS 26.0, *) {
        orientation = scene.effectiveGeometry.interfaceOrientation
      } else {
        orientation = scene.interfaceOrientation
      }
      guard orientation.isLandscape else { return }

      lastTimestamp = sample.timestamp
      let q = sample.attitude.quaternion
      // Core Motion describes the reference-to-device change of basis.
      // Conjugate it to send an active device-to-world rotation.
      events([-q.x, -q.y, -q.z, q.w, sample.timestamp, orientation == .landscapeLeft] as [Any])
    }
    timer.tolerance = 0.002
    poll = timer
    RunLoop.main.add(timer, forMode: .common)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stop()
    return nil
  }

  private func stop() {
    poll?.invalidate()
    poll = nil
    manager.stopDeviceMotionUpdates()
  }
}
