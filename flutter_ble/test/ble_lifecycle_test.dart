import 'dart:async';

import 'package:fmlink_ble/fmlink_ble.dart';
import 'package:fmlink_sdk/fmlink_protocol.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_ble/universal_ble.dart';

class FakeRadio extends UniversalBlePlatform {
  Completer<void>? opening;
  int disconnects = 0;
  int unsubscribes = 0;

  @override
  Future<void> connect(
    String deviceId, {
    bool autoConnect = false,
    Duration? connectionTimeout,
    ConnectionPlatformConfig? platformConfig,
  }) async {
    await opening?.future;
    updateConnection(deviceId, true);
  }

  @override
  Future<void> disconnect(String deviceId) async {
    disconnects++;
    updateConnection(deviceId, false);
  }

  @override
  Future<List<BleService>> discoverServices(
    String deviceId,
    bool withDescriptors, {
    DiscoverServicesPlatformConfig? platformConfig,
  }) async => [
    BleService(controlServiceUuid, [
      BleCharacteristic.withMetaData(
        deviceId: deviceId,
        serviceId: controlServiceUuid,
        uuid: controlRxUuid,
        properties: [CharacteristicProperty.write],
        descriptors: [],
      ),
      BleCharacteristic.withMetaData(
        deviceId: deviceId,
        serviceId: controlServiceUuid,
        uuid: controlTxUuid,
        properties: [CharacteristicProperty.indicate],
        descriptors: [],
      ),
    ]),
  ];

  @override
  Future<int> requestMtu(String deviceId, int expectedMtu) async => expectedMtu;

  @override
  Future<void> setNotifiable(
    String deviceId,
    String service,
    String characteristic,
    BleInputProperty property,
  ) async {
    if (property == BleInputProperty.disabled) unsubscribes++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'closed BLE transports are terminal and new instances clean up',
    () async {
      final radio = FakeRadio();
      UniversalBle.setInstance(radio);
      await BleControlTransport('AA:BB:CC:DD:EE:FF').close();
      expect(radio.disconnects, 0);
      final first = BleControlTransport('AA:BB:CC:DD:EE:FF');
      await first.connect();
      await expectLater(first.connect(), throwsStateError);
      await first.close();
      await first.close();
      await expectLater(first.connect(), throwsStateError);
      expect(radio.disconnects, 1);
      expect(radio.unsubscribes, 1);

      final second = BleControlTransport('AA:BB:CC:DD:EE:FF');
      await second.connect();
      await second.close();
      expect(radio.disconnects, 2);
      expect(radio.unsubscribes, 2);
    },
  );

  test(
    'close during discovery waits for a partial open and cleans up',
    () async {
      final radio = FakeRadio()..opening = Completer<void>();
      UniversalBle.setInstance(radio);
      final transport = BleControlTransport('AA:BB:CC:DD:EE:FF');
      final connected = expectLater(transport.connect(), throwsStateError);
      final closing = transport.close();
      await expectLater(transport.connect(), throwsStateError);
      radio.opening!.complete();
      await closing;
      await connected;
      expect(radio.disconnects, 1);
      expect(radio.unsubscribes, 1);
    },
  );
}
