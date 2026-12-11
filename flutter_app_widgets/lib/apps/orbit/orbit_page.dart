import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/scheduler.dart';
import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:fmlink_instrument_inputs/fmlink_instrument_inputs.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/guide_prompt.dart';
import '../app_layout.dart';
import 'orbit_display.dart';

class OrbitPage extends StatefulWidget {
  const OrbitPage({
    super.key,
    required this.session,
    required this.canWrite,
    this.motionSamples = InstrumentInputs.orbitSamples,
  });

  final CvStreamSession session;
  final bool canWrite;
  final Stream<OrbitSample> Function() motionSamples;

  @override
  State<OrbitPage> createState() => _OrbitPageState();
}

class _OrbitPageState extends State<OrbitPage>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  late OrbitPlayer _player;
  late final Ticker _ticker;
  final _attitude = OrbitAttitude();
  final _pose = ValueNotifier(OrbitRotation.identity);
  final _gatePointers = <int>{};
  final _guidePreference = GuidePreference('orbit_tutorial_seen');
  late final AnimationController _hitWave;
  StreamSubscription<OrbitSample>? _motion;
  Future<void>? _outputStop;
  Timer? _motionWatch;
  Duration _lastDraw = Duration.zero;
  bool _sampleSinceCheck = false, _guideOpen = false;
  bool _ready = false, _unavailable = false, _leaving = false;

  @override
  void initState() {
    super.initState();
    _player = OrbitPlayer(widget.session);
    _hitWave = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
      animationBehavior: AnimationBehavior.preserve,
      value: 1,
    );
    _ticker = createTicker((elapsed) {
      if (elapsed - _lastDraw < const Duration(milliseconds: 32)) return;
      _lastDraw = elapsed;
      final rotation = _attitude.rotation;
      if (!rotation.samePose(_pose.value)) _pose.value = rotation;
    });
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    if (binding.lifecycleState case null || AppLifecycleState.resumed) {
      _startMotion();
    }
    unawaited(_openFirstGuide());
  }

  Future<void> _openFirstGuide() async {
    if (await _guidePreference.read() || !mounted) return;
    await _openGuide();
  }

  Future<void> _openGuide() async {
    if (_leaving || _guideOpen) return;
    _guideOpen = true;
    _gatePointers.clear();
    _player.setGate(false);
    unawaited(_guidePreference.write(true));
    try {
      await showDialog<void>(
        context: context,
        barrierColor: GuidePrompt.scrim,
        builder: (context) => GuidePrompt(
          title: 'Orbit',
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: const Text(
              'Rotate your phone to control a planet! '
              'CV 1/2 follows the X axis, CV 3/4 follows Y, and CV 5/6 follows Z. '
              'Press and hold to send a Gate on CV 7/8.',
            ),
          ),
          actions: const [],
          onDismiss: () => Navigator.of(context).pop(),
        ),
      );
    } finally {
      _guideOpen = false;
    }
  }

  @override
  void didUpdateWidget(OrbitPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sessionChanged = oldWidget.session != widget.session;
    if (sessionChanged) {
      _gatePointers.clear();
      unawaited(_player.dispose());
      _player = OrbitPlayer(widget.session);
    } else if (oldWidget.canWrite && !widget.canWrite) {
      _gatePointers.clear();
      _outputStop = _player.stop();
    }
    if (oldWidget.motionSamples != widget.motionSamples) {
      _stopMotion();
      if (WidgetsBinding.instance.lifecycleState
          case null || AppLifecycleState.resumed) {
        _startMotion();
      }
    } else if (sessionChanged || !oldWidget.canWrite && widget.canWrite) {
      unawaited(_startOutput());
    }
  }

  Future<void> _startOutput() async {
    final player = _player;
    await _outputStop;
    if (!mounted ||
        _leaving ||
        !_ready ||
        !widget.canWrite ||
        player != _player) {
      return;
    }
    player.motion(_attitude.rotation.voltages);
    await player.start();
  }

  void _startMotion() {
    if (_leaving || _motion != null) return;
    _motion = widget.motionSamples().listen(
      (sample) {
        if (!_attitude.update(sample)) return;
        _sampleSinceCheck = true;
        _player.motion(_attitude.rotation.voltages);
        if (_ready) return;
        setState(() {
          _ready = true;
          _unavailable = false;
        });
        _lastDraw = Duration.zero;
        _ticker.start();
        unawaited(_startOutput());
      },
      onError: (Object _) => _motionInterrupted(),
      onDone: () {
        _motionWatch?.cancel();
        _motionInterrupted();
      },
    );
    _motionWatch = Timer.periodic(const Duration(milliseconds: 250), (timer) {
      if (!_sampleSinceCheck && !_unavailable && (_ready || timer.tick >= 4)) {
        _motionInterrupted();
      }
      _sampleSinceCheck = false;
    });
  }

  void _motionInterrupted() {
    if (_leaving || _unavailable || _motion == null) return;
    _resetMotion();
    setState(() => _unavailable = true);
  }

  void _stopMotion() {
    unawaited(_motion?.cancel());
    _motion = null;
    _motionWatch?.cancel();
    _motionWatch = null;
    _resetMotion();
    _unavailable = false;
  }

  void _resetMotion() {
    _sampleSinceCheck = _ready = false;
    _ticker.stop();
    _attitude.reset();
    _pose.value = OrbitRotation.identity;
    _hitWave.value = 1;
    _gatePointers.clear();
    _outputStop = _player.stop();
  }

  void _press(PointerDownEvent event) {
    if (_guideOpen || event.buttons != kPrimaryButton) return;
    if (widget.canWrite && _gatePointers.add(event.pointer)) {
      _player.setGate(true);
    }
    _hitWave.forward(from: 0);
  }

  void _release(PointerEvent event) {
    if (_gatePointers.remove(event.pointer) && _gatePointers.isEmpty) {
      _player.setGate(false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_leaving) return;
    if (state == AppLifecycleState.resumed) {
      _startMotion();
    } else {
      setState(_stopMotion);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopMotion();
    unawaited(_player.dispose());
    _ticker.dispose();
    _pose.dispose();
    _hitWave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    onPopInvokedWithResult: (popped, _) {
      if (popped) {
        _leaving = true;
        _stopMotion();
      }
    },
    child: AppLayout(
      title: 'Orbit',
      centerTitle: true,
      onTutorial: _openGuide,
      tutorialKey: const ValueKey('orbit-tutorial-help'),
      extendBodyBehindAppBar: true,
      body: Builder(builder: _instrument),
    ),
  );

  void _resetPose() {
    _attitude.recenter();
    _player.motion(orbitZeroVolts);
    _pose.value = OrbitRotation.identity;
  }

  Widget _instrument(BuildContext context) {
    final insets = MediaQuery.paddingOf(context);
    final theme = Theme.of(context);
    final instrumentPadding = EdgeInsets.symmetric(
      horizontal: math.max(insets.left, insets.right) + 8,
      vertical: math.max(insets.top, insets.bottom) + 8,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            key: const ValueKey('orbit-hit-wave'),
            painter: OrbitHitWavePainter(
              _hitWave,
              padding: instrumentPadding,
              color: theme.colorScheme.outline,
              reduceMotion: MediaQuery.disableAnimationsOf(context),
            ),
          ),
        ),
        Listener(
          key: const ValueKey('orbit-gate-surface'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: _press,
          onPointerUp: _release,
          onPointerCancel: _release,
          child: Padding(
            padding: instrumentPadding,
            child: RepaintBoundary(
              child: Semantics(
                label: 'Attitude. Cyan X, orange Y, red Z.',
                hint: 'Hold for Gate on CV 7 and 8. Release to end it.',
                child: CustomPaint(
                  painter: OrbitSpherePainter(_pose, theme.colorScheme),
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          minimum: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.bottomRight,
            child: IconButton(
              tooltip: 'Reset',
              icon: const Icon(Icons.refresh),
              onPressed: _ready ? _resetPose : null,
            ),
          ),
        ),
        Positioned(
          left: insets.left + 12,
          top: insets.top + 8,
          right: insets.right + 12,
          child: IgnorePointer(
            child: ValueListenableBuilder<OrbitOutput>(
              valueListenable: _player.status,
              builder: (context, output, _) {
                final message =
                    output.label ??
                    (_unavailable ? 'Motion unavailable' : null);
                return message == null
                    ? const SizedBox.shrink()
                    : Semantics(
                        liveRegion: true,
                        child: Text(
                          message,
                          style: theme.textTheme.labelMedium,
                        ),
                      );
              },
            ),
          ),
        ),
      ],
    );
  }
}
