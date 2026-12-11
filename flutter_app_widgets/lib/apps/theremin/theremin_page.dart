import 'dart:async';

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:fmlink_instrument_inputs/fmlink_instrument_inputs.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/menu_layout.dart';

import '../../theme/track_colors.dart';
import '../../ui/guide_prompt.dart';
import '../app_layout.dart';
import 'theremin_tutorial.dart';

class ThereminPage extends StatefulWidget {
  const ThereminPage({
    super.key,
    required this.session,
    required this.canWrite,
    this.depthSamples = InstrumentInputs.depthFrames,
  });

  final CvStreamSession session;
  final bool canWrite;
  final Stream<ThereminDepthFrame> Function() depthSamples;

  @override
  State<ThereminPage> createState() => _ThereminPageState();
}

class _ThereminPageState extends State<ThereminPage>
    with WidgetsBindingObserver {
  late ThereminPlayer _player;
  final _tracker = ThereminDepthTracker();
  final _guidePreference = GuidePreference('theremin_tutorial_seen');
  final _touch = ValueNotifier(Offset.zero);
  final _note = ValueNotifier(0);
  final _pitchPosition = ValueNotifier((degree: 0, progress: 0.0));
  final _cameraError = ValueNotifier<String?>(null);
  int? _pointer;
  StreamSubscription<ThereminDepthFrame>? _capture;
  Future<void>? _outputStop;
  var _pitch = ThereminPitch();
  var _smoothing = .35;
  bool _active = false, _leaving = false, _showingTutorial = false;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _createPlayer();
    if (binding.lifecycleState case null || AppLifecycleState.resumed) {
      _activate();
    }
    unawaited(_openFirstTutorial());
  }

  Future<void> _openFirstTutorial() async {
    if (await _guidePreference.read() || !mounted || _leaving) return;
    _openTutorial();
  }

  void _openTutorial() {
    if (_showingTutorial) return;
    _pointer = null;
    setState(() => _showingTutorial = true);
    unawaited(_guidePreference.write(true));
  }

  void _createPlayer() {
    _player = ThereminPlayer(widget.session, () {
      final point = _touch.value;
      final x = (point.dx * 5000).round(), y = (point.dy * 5000).round();
      return [x, x, y, y, ..._pitch.millivolts];
    });
    _player.status.addListener(_onOutputChanged);
  }

  void _onOutputChanged() {
    if (_player.status.value == ThereminOutput.disconnected) _stopCamera();
  }

  @override
  void didUpdateWidget(ThereminPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sessionChanged = oldWidget.session != widget.session;
    final sourceChanged = oldWidget.depthSamples != widget.depthSamples;
    if (sessionChanged || sourceChanged) _stopCamera();
    if (sessionChanged) {
      _player.status.removeListener(_onOutputChanged);
      _outputStop = _player.dispose();
      _createPlayer();
    } else if (oldWidget.canWrite && !widget.canWrite) {
      _outputStop = _player.stop();
    }
    if (_active &&
        (sessionChanged ||
            sourceChanged ||
            (!oldWidget.canWrite && widget.canWrite))) {
      _activate();
    }
  }

  void _activate() {
    if (_leaving) return;
    _active = true;
    _startCamera();
    unawaited(_startOutput());
  }

  void _startCamera() {
    if (_capture != null ||
        _player.status.value == ThereminOutput.disconnected) {
      return;
    }
    _cameraError.value = null;
    _capture = widget.depthSamples().listen(
      (sample) {
        _tracker.update(sample, smoothing: _smoothing);
        _updateNote();
      },
      onError: (Object error) => _stopCamera(switch (error) {
        PlatformException(code: 'permission') =>
          'Allow camera access in Settings',
        PlatformException(code: 'unavailable') ||
        MissingPluginException() => 'Front depth camera unavailable',
        _ => 'Depth capture interrupted',
      }),
      onDone: () => _stopCamera('Depth capture interrupted'),
    );
  }

  void _stopCamera([String? error]) {
    unawaited(_capture?.cancel());
    _capture = null;
    _tracker.reset();
    _cameraError.value = error;
  }

  Future<void> _startOutput() async {
    final player = _player;
    await _outputStop;
    if (_active && !_leaving && widget.canWrite && player == _player) {
      await player.start();
    }
  }

  void _deactivate() {
    _active = false;
    _pointer = null;
    _stopCamera();
    _outputStop = _player.stop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // iOS may become inactive while requesting camera permission.
    switch (state) {
      case AppLifecycleState.resumed:
        _activate();
      case AppLifecycleState.hidden ||
          AppLifecycleState.paused ||
          AppLifecycleState.detached:
        _deactivate();
      case AppLifecycleState.inactive:
        break;
    }
  }

  void _trackTouch(PointerEvent event, Size size) {
    final point = Offset(
      (event.localPosition.dx / size.width).clamp(0.0, 1.0),
      (1 - event.localPosition.dy / size.height).clamp(0.0, 1.0),
    );
    if (_touch.value == point) return;
    _touch.value = point;
    _player.inputChanged();
  }

  void _releaseTouch(PointerEvent event) {
    if (event.pointer == _pointer) _pointer = null;
  }

  void _updateNote({bool tuningChanged = false}) {
    if (_tracker.distance case final distance?) {
      _pitch.update(
        distance,
        ThereminDepthTracker.nearMm,
        ThereminDepthTracker.farMm,
      );
    }
    if (tuningChanged || _note.value != _pitch.note) _player.inputChanged();
    _note.value = _pitch.note;
    _pitchPosition.value = _pitch.position;
  }

  Future<void> _settings() => showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) {
        void tune({int? root, ThereminScale? scale, int? octaves}) {
          refresh(() {
            _pitch = ThereminPitch(
              root: root ?? _pitch.root,
              scale: scale ?? _pitch.scale,
              octaves: octaves ?? _pitch.octaves,
            );
            _updateNote(tuningChanged: true);
          });
        }

        return AlertDialog(
          title: const Text('Theremin Settings'),
          scrollable: true,
          content: SizedBox(
            width: 420,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _settingMenu(
                  'Root Note',
                  ThereminPitch.rootName(_pitch.root),
                  List.generate(
                    12,
                    (root) => (root, ThereminPitch.rootName(root)),
                  ),
                  (root) => tune(root: root),
                ),
                _settingMenu(
                  'Scale',
                  _pitch.scale.label,
                  ThereminScale.values.map((scale) => (scale, scale.label)),
                  (scale) => tune(scale: scale),
                ),
                _settingMenu('Octave Range', '${_pitch.octaves}', [
                  for (var count = 1; count <= 3; count++) (count, '$count'),
                ], (octaves) => tune(octaves: octaves)),
                const SizedBox(height: menuSectionGap),
                Text('Smoothing  ${(_smoothing * 100).round()}%'),
                Slider(
                  value: _smoothing,
                  semanticFormatterCallback: (value) =>
                      '${(value * 100).round()}%',
                  onChanged: (value) => refresh(() => _smoothing = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ],
        );
      },
    ),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _leaving = true;
    _player.status.removeListener(_onOutputChanged);
    _stopCamera();
    unawaited(_player.dispose());
    _cameraError.dispose();
    _note.dispose();
    _pitchPosition.dispose();
    _touch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) return;
        _leaving = true;
        _deactivate();
      },
      child: AppLayout(
        title: 'Theremin',
        onTutorial: _openTutorial,
        tutorialKey: const ValueKey('theremin-tutorial-help'),
        body: Stack(
          fit: StackFit.expand,
          children: [
            SafeArea(
              top: false,
              bottom: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _pitchSurface(theme)),
                  Expanded(child: _xySurface(theme.colorScheme)),
                ],
              ),
            ),
            guideFade(
              context,
              _showingTutorial
                  ? ThereminTutorial(
                      onDismiss: () => setState(() => _showingTutorial = false),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _xySurface(ColorScheme colors) => LayoutBuilder(
    builder: (_, constraints) {
      final size = constraints.biggest;
      return Semantics(
        label: 'XY modulation. X rises to the right. Y rises upward.',
        child: Listener(
          key: const ValueKey('theremin-xy'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            if (_pointer != null || event.buttons != kPrimaryButton) return;
            _pointer = event.pointer;
            _trackTouch(event, size);
          },
          onPointerMove: (event) {
            if (event.pointer == _pointer) _trackTouch(event, size);
          },
          onPointerUp: _releaseTouch,
          onPointerCancel: _releaseTouch,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _XYCrosshair(_touch, colors),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
    },
  );

  Widget _pitchSurface(ThemeData theme) {
    final fills = [
      for (final color in trackColors.take(3))
        Color.lerp(theme.scaffoldBackgroundColor, color, .55)!,
    ];
    return Semantics(
      onTap: _settings,
      hint: 'Open Theremin settings',
      child: GestureDetector(
        key: const ValueKey('theremin-pitch'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onDoubleTap: _settings,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ValueListenableBuilder(
              valueListenable: _pitchPosition,
              builder: (_, position, _) => FractionallySizedBox(
                alignment: Alignment.bottomCenter,
                heightFactor: position.progress,
                child: ColoredBox(
                  key: const ValueKey('theremin-pitch-fill'),
                  color: fills[position.degree % fills.length],
                ),
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ValueListenableBuilder(
                    valueListenable: _note,
                    builder: (_, note, _) => Text(
                      ThereminPitch.noteName(note),
                      key: const ValueKey('theremin-note'),
                      style: theme.textTheme.displaySmall?.copyWith(
                        fontSize: 96,
                        height: .95,
                        fontWeight: FontWeight.w300,
                        color: Color.alphaBlend(
                          theme.colorScheme.onSurface.withValues(alpha: .45),
                          trackColors[2],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: SafeArea(
                top: false,
                child: ListenableBuilder(
                  listenable: Listenable.merge([_cameraError, _player.status]),
                  builder: (_, _) {
                    final message = switch (_player.status.value) {
                      ThereminOutput.disconnected => 'Link disconnected',
                      ThereminOutput.unsupported => 'CV Stream unavailable',
                      ThereminOutput.busy => 'CV outputs in use',
                      ThereminOutput.failed => 'CV output interrupted',
                      _ => _cameraError.value,
                    };
                    return message == null
                        ? const SizedBox.shrink()
                        : Text(
                            message,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall,
                          );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _settingMenu<T>(
    String label,
    String value,
    Iterable<(T, String)> items,
    ValueChanged<T> onSelected,
  ) => MenuSettingRow(
    child: Row(
      children: [
        Expanded(child: Text(label)),
        MenuAnchor(
          builder: (_, controller, _) => TextButton.icon(
            onPressed: () =>
                controller.isOpen ? controller.close() : controller.open(),
            label: Text(value),
            icon: const Icon(Icons.expand_more, size: 18),
            iconAlignment: IconAlignment.end,
          ),
          menuChildren: [
            for (final (item, name) in items)
              MenuItemButton(
                onPressed: () => onSelected(item),
                child: Text(name),
              ),
          ],
        ),
      ],
    ),
  );
}

class _XYCrosshair extends CustomPainter {
  _XYCrosshair(this.touch, this.colors) : super(repaint: touch);

  final ValueNotifier<Offset> touch;
  final ColorScheme colors;
  final _ink = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final position = Offset(
      touch.value.dx * size.width,
      (1 - touch.value.dy) * size.height,
    );
    canvas.save();
    canvas.clipRect(bounds);
    _ink
      ..style = PaintingStyle.fill
      ..color = colors.surfaceContainer;
    canvas.drawRect(bounds, _ink);
    _ink.strokeWidth = 4;
    canvas.drawLine(
      Offset(0, position.dy),
      Offset(size.width, position.dy),
      _ink..color = trackColors[1],
    );
    canvas.drawLine(
      Offset(position.dx, 0),
      Offset(position.dx, size.height),
      _ink..color = trackColors[0],
    );
    canvas.drawCircle(position, 14, _ink..color = colors.surfaceContainer);
    canvas.drawCircle(
      position,
      14,
      _ink
        ..color = colors.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_XYCrosshair oldDelegate) => oldDelegate.colors != colors;
}
