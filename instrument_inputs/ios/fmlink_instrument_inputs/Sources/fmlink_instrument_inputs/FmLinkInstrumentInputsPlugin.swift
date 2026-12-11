import CoreMotion
import Flutter

public final class FmLinkInstrumentInputsPlugin: NSObject, FlutterPlugin {
  private let flute: FluteBreathHost
  private let theremin: ThereminDepthHost
  private let orbit: OrbitMotionHost
  private let shaker: ShakerMotionHost

  private init(messenger: FlutterBinaryMessenger) {
    let motion = CMMotionManager()
    flute = FluteBreathHost(messenger: messenger)
    theremin = ThereminDepthHost(messenger: messenger)
    orbit = OrbitMotionHost(messenger: messenger, manager: motion)
    shaker = ShakerMotionHost(messenger: messenger, manager: motion)
    super.init()
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    registrar.publish(FmLinkInstrumentInputsPlugin(messenger: registrar.messenger()))
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    _ = flute.onCancel(withArguments: nil)
    _ = theremin.onCancel(withArguments: nil)
    _ = orbit.onCancel(withArguments: nil)
    _ = shaker.onCancel(withArguments: nil)
  }
}
