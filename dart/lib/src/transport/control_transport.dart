import 'dart:typed_data';

/// One owned connection for exchanging complete Control frames.
///
/// The device session serializes requests. An implementation bounds [exchange],
/// fails a pending exchange on link loss, and broadcasts [disconnected] when
/// the connection ends. [close] is idempotent and must also handle partial
/// opens. A successful [connect] means the transport is ready to exchange
/// frames. Device identification is a separate Control request.
abstract interface class ControlTransport {
  Stream<void> get disconnected;
  Future<void> connect();
  Future<Uint8List> exchange(Uint8List request);
  Future<void> close();
}

abstract interface class WifiCredentialSecurity {
  Future<bool> secureWifiCredentials();
}

class DiscoveredDevice {
  const DiscoveredDevice(this.id, this.name, this.rssi);
  final String id, name;
  final int? rssi;
}

abstract interface class UsbMidiTransport implements ControlTransport {}
