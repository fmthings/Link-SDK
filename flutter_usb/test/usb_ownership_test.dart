import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmlink_usb/fmlink_usb.dart';

class FakeUsb extends UsbMidiControlBackend {
  String? current;
  Completer<void>? opening;
  Completer<Uint8List>? reply;
  bool refuseOpen = false;

  @override
  Future<void> open(String path) async {
    if (refuseOpen) throw StateError('open failed');
    await opening?.future;
    current = path;
  }

  @override
  Future<bool> get connected async => current != null;

  @override
  Future<Uint8List> exchange(Uint8List bytes) async => reply!.future;

  @override
  Future<void> close() async => current = null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('USB reserves its one port during open and close', () async {
    final backend = FakeUsb()..opening = Completer<void>();
    final first = UsbMidiControlTransport('one', backend: backend);
    final second = UsbMidiControlTransport('two', backend: backend);
    addTearDown(first.close);
    addTearDown(second.close);
    final connected = expectLater(first.connect(), throwsStateError);
    await expectLater(second.connect(), throwsStateError);
    final closing = first.close();
    await expectLater(second.connect(), throwsStateError);
    backend.opening!.complete();
    await Future.wait([connected, closing]);
    expect(backend.current, isNull);

    await second.connect();
    await first.close();
    expect(backend.current, 'two');
  });

  test('USB open failure frees the port for a later owner', () async {
    final backend = FakeUsb()..refuseOpen = true;
    final first = UsbMidiControlTransport('one', backend: backend);
    final second = UsbMidiControlTransport('two', backend: backend);
    addTearDown(first.close);
    addTearDown(second.close);
    await expectLater(first.connect(), throwsStateError);
    backend.refuseOpen = false;
    await second.connect();
    await first.close();
    expect(backend.current, 'two');
  });

  for (final fail in [false, true]) {
    test(
      'late USB exchange completion preserves the new owner (failure=$fail)',
      () async {
        final reply = Completer<Uint8List>();
        final backend = FakeUsb()..reply = reply;
        final first = UsbMidiControlTransport('one', backend: backend);
        final second = UsbMidiControlTransport('two', backend: backend);
        addTearDown(first.close);
        addTearDown(second.close);
        await first.connect();
        final exchange = expectLater(
          first.exchange(Uint8List(0)),
          throwsA(fail ? isA<TimeoutException>() : isA<StateError>()),
        );
        await first.close();
        await second.connect();

        if (fail) {
          reply.completeError(TimeoutException('late failure'));
        } else {
          reply.complete(Uint8List(0));
        }
        await exchange;
        expect(backend.current, 'two');
      },
    );
  }
}
