import 'dart:async';

import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:fmlink_instrument_inputs/fmlink_instrument_inputs.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/guide_prompt.dart';
import '../app_layout.dart';
import 'shaker_probability_grid.dart';
import 'shaker_tutorial.dart';

class ShakerPage extends StatefulWidget {
  const ShakerPage({
    super.key,
    required this.session,
    required this.canWrite,
    this.weights,
    this.motionSamples = InstrumentInputs.shakerStrengths,
  });

  final CvStreamSession session;
  final bool canWrite;
  final ShakerWeights? weights;
  final Stream<double> Function() motionSamples;

  @override
  State<ShakerPage> createState() => _ShakerPageState();
}

class _ShakerPageState extends State<ShakerPage> with WidgetsBindingObserver {
  late ShakerPlayer _player;
  late ShakerWeights _weights;
  final _flashes = ValueNotifier((0, 0));
  final _guidePreference = GuidePreference('shaker_tutorial_seen');
  StreamSubscription<double>? _motion;
  bool _showingTutorial = false;
  bool _leaving = false;
  double _strength = 0;

  @override
  void initState() {
    super.initState();
    _weights = widget.weights ?? ShakerWeights();
    _player = _createPlayer();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    if (binding.lifecycleState case null || AppLifecycleState.resumed) {
      _start();
    }
    unawaited(_openFirstTutorial());
  }

  Future<void> _openFirstTutorial() async {
    if (await _guidePreference.read() || !mounted || _leaving) return;
    _openTutorial();
  }

  void _openTutorial() {
    if (_showingTutorial) return;
    setState(() => _showingTutorial = true);
    unawaited(_guidePreference.write(true));
  }

  @override
  void didUpdateWidget(ShakerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.weights != oldWidget.weights) {
      _weights = widget.weights ?? ShakerWeights();
    }
    if (widget.session != oldWidget.session) {
      _player.dispose();
      _flashes.value = (0, 0);
      _player = _createPlayer();
    } else {
      _player.weights = _weights;
    }
    if (_motion != null && widget.canWrite) {
      _player.start();
      _player.motion(_strength);
    } else {
      unawaited(_player.stop());
    }
  }

  ShakerPlayer _createPlayer() => ShakerPlayer(
    widget.session,
    weights: _weights,
    onFlash: (mask) =>
        _flashes.value = mask == 0 ? (0, 0) : (mask, _flashes.value.$2 + 1),
  );

  void _start() {
    if (_leaving || _motion != null) return;
    if (widget.canWrite) _player.start();
    _motion = widget.motionSamples().listen(
      (strength) {
        _strength = strength;
        _player.motion(_strength);
      },
      onError: (Object _) => unawaited(_player.stop()),
      onDone: () => unawaited(_player.stop()),
    );
  }

  void _stop() {
    unawaited(_motion?.cancel());
    _motion = null;
    _strength = 0;
    unawaited(_player.stop());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _start();
    } else {
      _stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_motion?.cancel());
    _player.dispose();
    _flashes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    onPopInvokedWithResult: (popped, _) {
      if (popped) {
        _leaving = true;
        _stop();
      }
    },
    child: AppLayout(
      title: 'Shaker',
      centerTitle: true,
      onTutorial: _openTutorial,
      tutorialKey: const ValueKey('shaker-tutorial-help'),
      body: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            top: false,
            child: ShakerProbabilityGrid(weights: _weights, flashes: _flashes),
          ),
          guideFade(
            context,
            _showingTutorial
                ? ShakerTutorial(
                    onDismiss: () => setState(() => _showingTutorial = false),
                  )
                : null,
          ),
        ],
      ),
    ),
  );
}
