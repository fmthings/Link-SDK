# Changelog

## v1.0.0 (2026-12-11)

- The standalone SDK provides the Dart device API, Flutter BLE and USB
  transports, CV app players and pages, and mobile instrument inputs.
- The SDK implements Control v1. Clients check device capabilities and CV
  Stream status before enabling CV playback on older firmware.
- The platform matrix in the [README](README.md#transport-support) records
  build coverage separately from device handshake and CV/Gate measurements.
- The standalone CI workflow checks out SHA-256 repositories and tests the
  committed source archive.
