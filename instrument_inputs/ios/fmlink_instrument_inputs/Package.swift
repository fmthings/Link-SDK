// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "fmlink_instrument_inputs",
  platforms: [.iOS("15.0")],
  products: [.library(name: "fmlink-instrument-inputs", targets: ["fmlink_instrument_inputs"])],
  dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
  targets: [
    .target(
      name: "fmlink_instrument_inputs",
      dependencies: [.product(name: "FlutterFramework", package: "FlutterFramework")],
      resources: [.process("PrivacyInfo.xcprivacy")]
    ),
  ]
)
