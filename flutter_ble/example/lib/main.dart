import 'package:fmlink_ble/fmlink_ble.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:fmlink_usb/fmlink_usb.dart';
import 'package:material_ui/material_ui.dart';

import 'cv_probe.dart';

void main() => runApp(const MaterialApp(home: LinkProbe()));

class LinkProbe extends StatefulWidget {
  const LinkProbe({super.key});

  @override
  State<LinkProbe> createState() => _LinkProbeState();
}

class _LinkProbeState extends State<LinkProbe> {
  final _devices = <String, DiscoveredDevice>{};
  final _usb = const UsbMidiControlBackend();
  String _status = 'Find a Link module over Bluetooth or USB.';
  bool _busy = false;
  bool _usingBluetooth = false;

  void _show(String message) {
    if (mounted) setState(() => _status = message);
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      _show(error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _findUsb() async {
    setState(() {
      _usingBluetooth = false;
      _devices.clear();
    });
    final devices = await _usb.devices();
    if (!mounted) return;
    setState(() => _devices.addEntries(devices.map((d) => MapEntry(d.id, d))));
    _show(devices.isEmpty ? 'No Link USB devices found.' : 'Select a module.');
  }

  Future<void> _scanBluetooth() async {
    final discovery = BleDiscovery();
    setState(() {
      _usingBluetooth = true;
      _devices.clear();
    });
    _show('Scanning…');
    final subscription = discovery.devices.listen((device) {
      if (mounted) setState(() => _devices[device.id] = device);
    }, onError: (Object error) => _show(error.toString()));
    try {
      await discovery.start();
      await Future<void>.delayed(const Duration(seconds: 4));
      _show(_devices.isEmpty ? 'No Link modules found.' : 'Select a module.');
    } finally {
      await subscription.cancel();
      await discovery.stop();
    }
  }

  Future<void> _probe(DiscoveredDevice device) async {
    final bluetooth = _usingBluetooth;
    final session = DeviceSession(
      bluetooth
          ? BleControlTransport(device.id)
          : UsbMidiControlTransport(device.id, backend: _usb),
    );
    _show('Connecting to ${device.name}…');
    try {
      await session.connectAndIdentify(
        waitForApproval: bluetooth,
        onApprovalWait: (waiting) {
          if (waiting)
            _show('Press the button on your Link module to confirm.');
        },
      );
      await sendCv1Probe(session);
      _show('CV 1 probe complete. CV Out released.');
    } finally {
      await session.close();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Link CV probe')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextButton(
          onPressed: _busy ? null : () => _run(_scanBluetooth),
          child: const Text('Scan Bluetooth'),
        ),
        TextButton(
          onPressed: _busy ? null : () => _run(_findUsb),
          child: const Text('Find USB devices'),
        ),
        Text(_status),
        for (final device in _devices.values)
          ListTile(
            title: Text(device.name),
            subtitle: const Text('Run CV 1 probe · 1 V for 50 ms'),
            onTap: _busy ? null : () => _run(() => _probe(device)),
          ),
      ],
    ),
  );
}
