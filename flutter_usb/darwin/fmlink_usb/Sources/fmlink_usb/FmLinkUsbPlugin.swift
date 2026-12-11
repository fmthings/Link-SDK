#if os(iOS)
import Flutter
import UIKit
#else
import Cocoa
import FlutterMacOS
#endif

public final class FmLinkUsbPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
    let messenger = registrar.messenger()
    #else
    let messenger = registrar.messenger
    #endif
    let plugin = FmLinkUsbPlugin(messenger: messenger)
    registrar.addMethodCallDelegate(plugin, channel: plugin.channel)
  }

  private let midi = MIDIControl()
  private let queue: DispatchQueue
  private var observers: [NSObjectProtocol] = []
  private let channel: FlutterMethodChannel
  init(messenger: FlutterBinaryMessenger) {
    let name = "fm_link/usb_control"
    queue = DispatchQueue(label: name)
    channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    super.init()
    #if os(iOS)
    let endSession = UIApplication.willTerminateNotification
    #else
    let endSession = NSApplication.willTerminateNotification
    #endif
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: endSession, object: nil, queue: nil) { [weak self] _ in
      guard let self else { return }
      self.queue.sync { self.midi.close() }
    })
    #if os(iOS)
    observers.append(center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
      guard let self else { return }
      let app = UIApplication.shared
      var task = UIBackgroundTaskIdentifier.invalid
      func finish() {
        if task != .invalid { app.endBackgroundTask(task); task = .invalid }
      }
      task = app.beginBackgroundTask(withName: "Suspend USB Control", expirationHandler: finish)
      self.queue.async {
        self.midi.setBackground(true)
        DispatchQueue.main.async { finish() }
      }
    })
    observers.append(center.addObserver(forName: UIScene.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
      guard let self else { return }
      self.queue.async { self.midi.setBackground(false) }
    })
    #endif
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    queue.async {
      do {
        let value: Any?
        switch call.method {
        case "devices": value = self.midi.devices()
        case "open":
          guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else { throw usbMidiError("Invalid USB MIDI endpoint.") }
          try self.midi.open(path); value = nil
        case "exchange":
          guard let data = call.arguments as? FlutterStandardTypedData else { throw usbMidiError("Invalid request") }
          let reply = try self.midi.exchange(data.data)
          value = FlutterStandardTypedData(bytes: reply)
        case "connected": value = self.midi.connected()
        case "close": self.midi.close(); value = nil
        default:
          DispatchQueue.main.async { result(FlutterMethodNotImplemented) }; return
        }
        DispatchQueue.main.async { result(value) }
      } catch {
        if call.method == "open" { self.midi.close() }
        DispatchQueue.main.async { result(FlutterError(code: "USB_CONTROL", message: error.localizedDescription, details: nil)) }
      }
    }
  }

  deinit {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }
}
