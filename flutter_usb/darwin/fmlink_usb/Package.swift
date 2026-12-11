// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "fmlink_usb",
  platforms: [.iOS("15.0"), .macOS("12.0")],
  products: [.library(name: "fmlink-usb", targets: ["fmlink_usb"])],
  dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
  targets: [
    .target(
      name: "fmlink_usb",
      dependencies: [.product(name: "FlutterFramework", package: "FlutterFramework")],
      resources: [.process("PrivacyInfo.xcprivacy")]
    ),
  ]
)
