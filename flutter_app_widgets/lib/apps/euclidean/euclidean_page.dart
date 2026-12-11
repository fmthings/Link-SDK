import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/action_button_style.dart';
import '../../theme/track_colors.dart';
import '../../ui/guide_prompt.dart';
import '../app_layout.dart';
import 'euclidean_tutorial.dart';

const _trackArcHalfWidth = 19.0;
const _trackOrbitInset = 31.0;
const _minimumRingGap = 6.0;

typedef _TrackArc = ({Path path, Offset label});

Color _trackColor(int output) => trackColors[output % trackColors.length];

class EuclideanPage extends StatefulWidget {
  const EuclideanPage({
    super.key,
    required this.session,
    required this.pattern,
    required this.canWrite,
  });

  final CvStreamSession session;
  final EuclideanPattern pattern;
  final bool canWrite;

  @override
  State<EuclideanPage> createState() => _EuclideanPageState();
}

enum _Parameter { steps, pulses, rotation }

class _EuclideanPageState extends State<EuclideanPage>
    with SingleTickerProviderStateMixin {
  late final _player = EuclideanPlayer(widget.session, widget.pattern);
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..addListener(_updatePosition);
  final _position = ValueNotifier<EuclideanPosition?>(null);
  final _edits = ValueNotifier(0);
  final _readout = ValueNotifier<({String label, int value})?>(null);
  final _guidePreference = GuidePreference('euclidean_tutorial_seen');
  EuclideanLesson? _lesson;
  bool _tried = false;
  bool _guideStartedPlayback = false;
  Timer? _readoutTimer;
  int _selected = -1;
  _Parameter? _dragMode;
  var _down = Offset.zero;
  var _previous = Offset.zero;
  var _draggingTrack = false;
  var _travel = 0.0;
  var _applied = 0;

  @override
  void initState() {
    super.initState();
    _player.addListener(_updateAnimation);
    unawaited(_openFirstGuide());
  }

  Future<void> _openFirstGuide() async {
    if (await _guidePreference.read() || !mounted) return;
    _openGuide();
  }

  void _openGuide() {
    _showLesson(EuclideanLesson.intro);
    unawaited(_guidePreference.write(true));
  }

  void _showLesson(EuclideanLesson? lesson) {
    if (lesson != EuclideanLesson.play && _guideStartedPlayback) {
      _guideStartedPlayback = false;
      unawaited(_player.stop());
    }
    setState(() {
      _lesson = lesson;
      _tried = false;
    });
  }

  void _triedLesson(EuclideanLesson lesson) {
    if (_lesson == lesson && !_tried) setState(() => _tried = true);
  }

  Widget _guide(EuclideanLesson lesson) => TutorialPrompt(
    key: ValueKey(lesson),
    nextLabel: lesson == EuclideanLesson.intro ? 'Start' : null,
    title: lesson.title,
    description: lesson == EuclideanLesson.play && !widget.canWrite
        ? 'Connect via USB or Bluetooth to play all eight Gate patterns in sync.'
        : lesson.description,
    tried: _tried,
    finish: lesson == EuclideanLesson.play,
    onNext: () => _showLesson(
      lesson == EuclideanLesson.play
          ? null
          : EuclideanLesson.values[lesson.index + 1],
    ),
    onBack: lesson == EuclideanLesson.intro
        ? null
        : () => _showLesson(EuclideanLesson.values[lesson.index - 1]),
    onSkip: () => _showLesson(null),
  );

  void _updatePosition() => _position.value = _player.position;

  void _updateAnimation() {
    _updatePosition();
    if (_player.connected && _player.state == EuclideanPlayback.playing) {
      if (!_animation.isAnimating) _animation.repeat();
    } else {
      _animation.stop();
    }
    final message = _player.message;
    if (_player.state == EuclideanPlayback.stopped && message != null) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  void dispose() {
    _player.removeListener(_updateAnimation);
    _player.dispose();
    _animation.dispose();
    _readoutTimer?.cancel();
    _position.dispose();
    _readout.dispose();
    _edits.dispose();
    super.dispose();
  }

  void _select(int output) {
    if (output >= 0) _triedLesson(EuclideanLesson.track);
    if (_selected == output) return;
    _readoutTimer?.cancel();
    _readout.value = null;
    setState(() => _selected = output);
  }

  bool get _canToggle =>
      widget.canWrite &&
      _player.connected &&
      _player.state != EuclideanPlayback.stopping;

  void _togglePlayback() {
    if (_player.state == EuclideanPlayback.stopped) {
      _guideStartedPlayback = _lesson == EuclideanLesson.play;
      _player.play();
    } else {
      unawaited(_player.stop());
    }
  }

  void _change(_Parameter parameter, int delta) {
    if (_selected < 0) return;
    final track = widget.pattern[_selected];
    final next = switch (parameter) {
      _Parameter.steps => track.withSteps(
        (track.steps + delta).clamp(1, EuclideanTrack.maxSteps),
      ),
      _Parameter.pulses => EuclideanTrack(
        track.steps,
        (track.pulses + delta).clamp(0, track.steps),
        track.rotation,
      ),
      _Parameter.rotation => EuclideanTrack(
        track.steps,
        track.pulses,
        (track.rotation + delta) % track.steps,
      ),
    };
    if (next == track) return;
    widget.pattern[_selected] = next;
    _triedLesson(switch (parameter) {
      _Parameter.steps => EuclideanLesson.steps,
      _Parameter.pulses => EuclideanLesson.pulses,
      _Parameter.rotation => EuclideanLesson.rotation,
    });
    _edits.value++;
    _readout.value = switch (parameter) {
      _Parameter.steps => (label: 'Steps', value: next.steps),
      _Parameter.pulses => (label: 'Pulses', value: next.pulses),
      _Parameter.rotation => (label: 'Rotation', value: next.rotation),
    };
    _readoutTimer?.cancel();
    _readoutTimer = Timer(const Duration(seconds: 1), () {
      _readout.value = null;
    });
  }

  void _startDrag(Offset point, List<_TrackArc> arcs) {
    _dragMode = null;
    _down = _previous = point;
    _travel = 0;
    _applied = 0;
    _draggingTrack = false;
    for (var output = 0; output < EuclideanPattern.outputCount; output++) {
      if (arcs[output].path.contains(point)) {
        _select(output);
        _draggingTrack = true;
        break;
      }
    }
  }

  void _drag(Offset point, Size board) {
    if (_selected < 0) return;
    final center = board.center(Offset.zero);
    final motion = point - _down;
    if (_dragMode == null) {
      if (motion.distance < 6) return;
      final radial = _down - center;
      final ring = _RhythmGeometry.radiusAt(board, _selected);
      final nearRing = (radial.distance - ring).abs() < 13;
      final tangent = (radial.dx * motion.dy - radial.dy * motion.dx).abs();
      final outward = (radial.dx * motion.dx + radial.dy * motion.dy).abs();
      _dragMode = !_draggingTrack && nearRing && tangent > 1.4 * outward
          ? _Parameter.rotation
          : motion.dx.abs() >= motion.dy.abs()
          ? _Parameter.steps
          : _Parameter.pulses;
    }

    final parameter = _dragMode!;
    if (parameter == _Parameter.rotation) {
      final angle = (point - center).direction - (_previous - center).direction;
      final turn = (angle + math.pi) % (2 * math.pi) - math.pi;
      _travel += turn * widget.pattern[_selected].steps / (2 * math.pi);
    } else {
      final movement = point - _previous;
      _travel +=
          (parameter == _Parameter.steps ? movement.dx : -movement.dy) / 12;
    }
    _previous = point;
    final increments = _travel.truncate();
    if (increments != _applied) {
      _change(parameter, increments - _applied);
      // Consume each increment even at a limit so reversing responds promptly.
      _applied = increments;
    }
  }

  _TrackArc _trackArc(Size board, int output) {
    final center = board.center(Offset.zero);
    final orbit = _RhythmGeometry._trackOrbit(board);
    final verticalRoom = board.height / 2 - _trackArcHalfWidth - 2;
    final spread = math.min(
      2 * math.pi / 5,
      math.asin((verticalRoom / math.max(1.0, orbit)).clamp(0.0, 1.0)),
    );
    final slot = spread / 2;
    final side = output < 4 ? 0.0 : math.pi;
    final angle = side + (output % 4 - 1.5) * slot;
    final clearance = (_trackArcHalfWidth + 3) / math.max(1.0, orbit);
    final sweep = math.max(.01, slot - 2 * clearance);
    final start = angle - sweep / 2;
    final end = angle + sweep / 2;
    final startCap = center + Offset.fromDirection(start, orbit);
    final endCap = center + Offset.fromDirection(end, orbit);
    final path = Path()
      ..arcTo(
        Rect.fromCircle(center: center, radius: orbit + _trackArcHalfWidth),
        start,
        sweep,
        true,
      )
      ..arcTo(
        Rect.fromCircle(center: endCap, radius: _trackArcHalfWidth),
        end,
        math.pi,
        false,
      )
      ..arcTo(
        Rect.fromCircle(
          center: center,
          radius: math.max(0, orbit - _trackArcHalfWidth),
        ),
        end,
        -sweep,
        false,
      )
      ..arcTo(
        Rect.fromCircle(center: startCap, radius: _trackArcHalfWidth),
        start + math.pi,
        math.pi,
        false,
      )
      ..close();
    return (path: path, label: center + Offset.fromDirection(angle, orbit));
  }

  @override
  Widget build(BuildContext context) => AppLayout(
    title: 'Euclidean',
    centerTitle: true,
    onTutorial: _openGuide,
    tutorialKey: const ValueKey('euclidean-tutorial-help'),
    extendBodyBehindAppBar: true,
    floatingActionButton: _lesson == EuclideanLesson.intro
        ? null
        : tutorialHighlight(
            _lesson == EuclideanLesson.play,
            _transportButton(),
          ),
    subtitle: ListenableBuilder(
      listenable: _player,
      builder: (context, _) {
        final message = _player.message;
        if (!_player.connected ||
            message == null ||
            _player.state == EuclideanPlayback.stopped) {
          return const SizedBox.shrink();
        }
        return Text(
          message,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(height: 1),
        );
      },
    ),
    body: LayoutBuilder(
      builder: (context, constraints) {
        final padding = MediaQuery.paddingOf(context);
        final safe = padding.deflateRect(Offset.zero & constraints.biggest);
        final lesson = _lesson;
        final intro = lesson == EuclideanLesson.intro;
        final sideGuide =
            safe.width >= 720 || (safe.width >= 540 && safe.height < 400);
        final guideWidth = math.min(300.0, safe.width * .44);
        final guideHeight = math.min(
          MediaQuery.textScalerOf(context).scale(160),
          safe.height * .54,
        );
        final inset = lesson == null
            ? EdgeInsets.zero
            : sideGuide
            ? EdgeInsets.only(left: guideWidth, right: 24)
            : EdgeInsets.only(
                top: guideHeight,
                bottom: safe.width < 480 ? 32 : 0,
              );
        final viewport = inset.deflateRect(safe);
        final board = Size(
          (viewport.width - 16).clamp(0.0, 900.0),
          (viewport.height - 16).clamp(0.0, 700.0),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  key: const ValueKey('euclidean-playback-wave'),
                  painter: _PlaybackWave(
                    _position,
                    center: viewport.center,
                    outer: _RhythmGeometry._outer(board),
                    color: Theme.of(context).colorScheme.outline,
                    reduceMotion: MediaQuery.disableAnimationsOf(context),
                  ),
                ),
              ),
            ),
            ExcludeFocus(
              excluding: intro,
              child: SafeArea(
                child: Padding(
                  padding: inset,
                  child: _controls(context, board),
                ),
              ),
            ),
            if (intro) const ModalBarrier(dismissible: false),
            if (lesson != null)
              Positioned(
                top: safe.top + 8,
                left: safe.left + 12,
                right: sideGuide
                    ? null
                    : constraints.maxWidth - safe.right + 12,
                width: sideGuide ? guideWidth - 20 : null,
                height: math.max(
                  0,
                  (sideGuide ? safe.height : guideHeight) - 12,
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: CallbackShortcuts(
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.escape): () =>
                            _showLesson(null),
                      },
                      child: Focus(autofocus: intro, child: _guide(lesson)),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _transportButton() => ListenableBuilder(
    listenable: _player,
    builder: (context, _) {
      final playing = _player.state != EuclideanPlayback.stopped;
      final action = playing ? 'Stop Euclidean' : 'Play Euclidean';
      return Tooltip(
        message: !_player.connected
            ? 'Control disconnected'
            : !widget.canWrite
            ? 'Connect via USB or Bluetooth to play'
            : action,
        excludeFromSemantics: true,
        child: FilledButton(
          key: const ValueKey('euclidean-transport'),
          style: actionButtonStyle.copyWith(
            minimumSize: const WidgetStatePropertyAll(Size.square(48)),
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          ),
          onPressed: _canToggle ? _togglePlayback : null,
          child: Icon(
            playing ? Icons.stop : Icons.play_arrow,
            semanticLabel: action,
          ),
        ),
      );
    },
  );

  Widget _controls(BuildContext context, Size board) {
    final clear = _selected >= 0 ? () => _select(-1) : null;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: clear == null ? null : 'Clear track selection',
      onTap: clear,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: clear,
        child: Center(child: _board(context, board)),
      ),
    );
  }

  Widget _board(BuildContext context, Size board) {
    final colors = Theme.of(context).colorScheme;
    final arcs = List.generate(
      EuclideanPattern.outputCount,
      (output) => _trackArc(board, output),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_lesson == null) {
            _select(-1);
          } else {
            _showLesson(null);
          }
        },
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _change(_Parameter.steps, -1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _change(_Parameter.steps, 1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _change(_Parameter.pulses, -1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _change(_Parameter.pulses, 1),
        const SingleActivator(LogicalKeyboardKey.bracketLeft): () =>
            _change(_Parameter.rotation, -1),
        const SingleActivator(LogicalKeyboardKey.bracketRight): () =>
            _change(_Parameter.rotation, 1),
      },
      child: GestureDetector(
        key: const ValueKey('euclidean-geometry'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: (details) => _startDrag(details.localPosition, arcs),
        onPanUpdate: (details) => _drag(details.localPosition, board),
        child: SizedBox(
          width: board.width,
          height: board.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  painter: _RhythmGeometry(
                    widget.pattern,
                    _selected,
                    colors.outlineVariant,
                  ),
                ),
              ),
              if (_selected >= 0)
                RepaintBoundary(
                  child: ValueListenableBuilder(
                    valueListenable: _edits,
                    builder: (context, _, _) => CustomPaint(
                      painter: _RhythmGeometry(
                        widget.pattern,
                        _selected,
                        colors.outlineVariant,
                        activeTrack: widget.pattern[_selected],
                      ),
                    ),
                  ),
                ),
              RepaintBoundary(
                child: CustomPaint(
                  painter: _RhythmPlayhead(
                    _selected,
                    _position,
                    surface: colors.surface,
                    reduceMotion: MediaQuery.disableAnimationsOf(context),
                  ),
                ),
              ),
              for (var i = 0; i < arcs.length; i++)
                _outputButton(i, arcs[i], colors),
              Center(child: _centerReadout()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _outputButton(int output, _TrackArc arc, ColorScheme colors) {
    final bounds = arc.path.getBounds();
    final localLabel = arc.label - bounds.topLeft;
    final color = _trackColor(output);
    final selected = output == _selected;
    final muted = _selected >= 0 && !selected;
    final fill = muted
        ? Color.alphaBlend(color.withValues(alpha: .20), colors.surface)
        : color;
    final ink = fill.computeLuminance() > .179 ? Colors.black : Colors.white;
    return Positioned.fromRect(
      rect: bounds,
      child: ClipPath(
        clipper: _TrackArcClipper(arc.path.shift(-bounds.topLeft)),
        child: Semantics(
          label: 'CV Out ${output + 1}',
          selected: selected,
          hint: 'Drag sideways for steps, up or down for pulses, or along this ring for rotation',
          child: Tooltip(
            message: 'CV Out ${output + 1}',
            excludeFromSemantics: true,
            child: OutlinedButton(
              key: ValueKey('euclidean-output-${output + 1}'),
              onPressed: () => _select(output),
              style: OutlinedButton.styleFrom(
                backgroundColor: fill,
                foregroundColor: ink,
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: const RoundedRectangleBorder(),
                side: BorderSide.none,
              ),
              child: Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  Positioned.fromRect(
                    rect: Rect.fromCenter(
                      center: localLabel,
                      width: 32,
                      height: 36,
                    ),
                    child: tutorialHighlight(
                      switch (_lesson) {
                        EuclideanLesson.track => output == 0,
                        EuclideanLesson.steps || EuclideanLesson.pulses =>
                          output == (_selected < 0 ? 0 : _selected),
                        _ => false,
                      },
                      Center(
                        child: ExcludeSemantics(
                          child: Text(
                            '${output + 1}',
                            style: TextStyle(
                              color: ink,
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _centerReadout() => ValueListenableBuilder(
    valueListenable: _readout,
    builder: (context, readout, _) {
      if (readout == null) return const SizedBox.shrink();
      final theme = Theme.of(context);
      final color = Color.alphaBlend(
        theme.colorScheme.onSurface.withValues(alpha: .45),
        _trackColor(_selected),
      );
      return IgnorePointer(
        child: Semantics(
          liveRegion: true,
          label: '${readout.label} ${readout.value}',
          excludeSemantics: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              shape: BoxShape.circle,
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${readout.value}',
                    key: const ValueKey('euclidean-readout'),
                    style: theme.textTheme.displaySmall?.copyWith(
                      height: .95,
                      fontWeight: FontWeight.w300,
                      color: color,
                    ),
                  ),
                  Text(
                    readout.label,
                    style: theme.textTheme.labelSmall?.copyWith(fontSize: 10),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _TrackArcClipper extends CustomClipper<Path> {
  const _TrackArcClipper(this.path);

  final Path path;

  @override
  Path getClip(Size size) => path;

  @override
  bool shouldReclip(_TrackArcClipper oldClipper) => path != oldClipper.path;
}

class _RhythmGeometry extends CustomPainter {
  _RhythmGeometry(this.pattern, this.selected, this.grid, {this.activeTrack});

  final EuclideanPattern pattern;
  final EuclideanTrack? activeTrack;
  final int selected;
  final Color grid;

  static double _outer(Size size) => math.max(
    0,
    math.min(
      size.width / 2 - _trackOrbitInset - _trackArcHalfWidth - _minimumRingGap,
      size.height / 2 - 12,
    ),
  );

  static double _trackOrbit(Size size) => math.min(
    _outer(size) + 38,
    math.max(0.0, size.width / 2 - _trackOrbitInset),
  );

  static double _inner(double outer) =>
      math.min(outer, math.max(55, outer * .22));
  static double _spacing(double outer) =>
      (outer - _inner(outer)) / (EuclideanPattern.outputCount - 1);

  static double radiusAt(Size size, int output) {
    final outer = _outer(size);
    return _inner(outer) + output * _spacing(outer);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final outer = _outer(size);
    if (outer <= 0) return;
    final active = activeTrack != null;
    final inner = _inner(outer);
    final spacing = _spacing(outer);
    final paint = Paint();
    for (var output = EuclideanPattern.outputCount - 1; output >= 0; output--) {
      if (active != (output == selected)) continue;
      final track = activeTrack ?? pattern[output];
      final radius = inner + output * spacing;
      final color = _trackColor(output);
      canvas.drawCircle(
        center,
        radius,
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = active ? 1.8 : 1.4
          ..color = active
              ? color.withValues(alpha: .66)
              : grid.withValues(alpha: selected < 0 ? 1 : .44),
      );
      final points = [
        for (var i = 0; i < track.steps; i++)
          center +
              Offset.fromDirection(
                2 * math.pi * i / track.steps - math.pi / 2,
                radius,
              ),
      ];
      if (track.pulses >= 2) {
        final hits = [
          for (var i = 0; i < track.steps; i++)
            if (track.hits(i)) points[i],
        ];
        canvas.drawPath(
          Path()..addPolygon(hits, hits.length >= 3),
          paint
            ..color = color.withValues(
              alpha: active ? 1 : (selected < 0 ? .65 : .30),
            )
            ..strokeWidth = active ? 4.4 : 1.8
            ..strokeJoin = StrokeJoin.round,
        );
      }
      final gap = 2 * math.pi * radius / track.steps;
      final hitRadius = (gap * .25).clamp(1.5, active ? 5.2 : 3.25);
      final restRadius = math.min(hitRadius, active ? 1.9 : 1.45);
      final hitColor = color.withValues(alpha: active ? 1 : .53);
      final restColor = color.withValues(alpha: active ? .70 : .27);
      paint.style = PaintingStyle.fill;
      for (var i = 0; i < track.steps; i++) {
        final hit = track.hits(i);
        canvas.drawCircle(
          points[i],
          hit ? hitRadius : restRadius,
          paint..color = hit ? hitColor : restColor,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_RhythmGeometry oldDelegate) =>
      pattern != oldDelegate.pattern ||
      activeTrack != oldDelegate.activeTrack ||
      grid != oldDelegate.grid ||
      selected != oldDelegate.selected;
}

class _PlaybackWave extends CustomPainter {
  _PlaybackWave(
    this.playhead, {
    required this.center,
    required this.outer,
    required this.color,
    required this.reduceMotion,
  }) : super(repaint: playhead);

  final ValueListenable<EuclideanPosition?> playhead;
  final Offset center;
  final double outer;
  final Color color;
  final bool reduceMotion;
  final _paint = Paint()..style = PaintingStyle.stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final position = playhead.value;
    if (position == null || outer <= 0) return;
    // Start one wave per sequencer step and let three waves overlap.
    final waveCount = reduceMotion ? 1 : 3;
    final reach = Offset(
      math.max(center.dx, size.width - center.dx),
      math.max(center.dy, size.height - center.dy),
    ).distance;
    final start = outer + 2;
    for (var wave = 0; wave < waveCount; wave++) {
      final phase = reduceMotion
          ? 0.0
          : ((position.step + wave) % waveCount) / waveCount;
      final radius =
          start + (reach + 8 - start) * Curves.easeOutQuad.transform(phase);
      canvas.drawCircle(
        center,
        radius,
        _paint
          ..strokeWidth = 1.6 + phase * .6
          ..color = color.withValues(
            alpha: reduceMotion ? .30 : .36 * (1 - .8 * phase),
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_PlaybackWave oldDelegate) =>
      center != oldDelegate.center ||
      outer != oldDelegate.outer ||
      color != oldDelegate.color ||
      reduceMotion != oldDelegate.reduceMotion ||
      playhead != oldDelegate.playhead;
}

class _RhythmPlayhead extends CustomPainter {
  _RhythmPlayhead(
    this.selected,
    this.playhead, {
    required this.surface,
    required this.reduceMotion,
  }) : super(repaint: playhead);

  final int selected;
  final ValueListenable<EuclideanPosition?> playhead;
  final Color surface;
  final bool reduceMotion;
  final _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final position = playhead.value;
    final outer = _RhythmGeometry._outer(size);
    if (position == null || outer <= 0) return;
    final step = reduceMotion ? position.step.floorToDouble() : position.step;
    final center = size.center(Offset.zero);
    final inner = _RhythmGeometry._inner(outer);
    final spacing = _RhythmGeometry._spacing(outer);
    final hitStep = position.step.floor();
    final decay = (1 - position.elapsedUs / 110000).clamp(0.0, 1.0);
    final strike = decay * decay;
    for (var i = 0; i < position.cycles.length; i++) {
      final active = i == selected;
      final cycle = position.cycles[i];
      final length = cycle.track.steps;
      final ring = inner + i * spacing;
      final color = _trackColor(i);
      final angle = 2 * math.pi * ((step - cycle.start) % length) / length;
      final point = center + Offset.fromDirection(angle - math.pi / 2, ring);
      final radius = math.min(active ? 7.0 : 4.0, spacing * .41);
      final phase = (hitStep - cycle.start) % length;
      if (strike > 0 && cycle.track.hits(phase)) {
        final vertex =
            center +
            Offset.fromDirection(
              2 * math.pi * phase / length - math.pi / 2,
              ring,
            );
        final energy = strike * (selected < 0 || active ? 1 : .65);
        final expansion = reduceMotion ? 0.0 : 1 - decay;
        canvas.drawCircle(
          vertex,
          radius + 2 + 7 * expansion,
          _paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = color.withValues(alpha: energy * .70),
        );
        canvas.drawCircle(
          vertex,
          radius * .65 + (reduceMotion ? 0 : 2 * strike),
          _paint
            ..style = PaintingStyle.fill
            ..color = color.withValues(alpha: energy),
        );
      }
      canvas.drawCircle(
        point,
        radius,
        _paint
          ..style = PaintingStyle.stroke
          ..color = surface
          ..strokeWidth = 3,
      );
      canvas.drawCircle(
        point,
        radius,
        _paint
          ..color = color.withValues(alpha: active ? 1 : .54)
          ..strokeWidth = active ? 2.3 : 1.4,
      );
    }
  }

  @override
  bool shouldRepaint(_RhythmPlayhead oldDelegate) =>
      surface != oldDelegate.surface ||
      selected != oldDelegate.selected ||
      reduceMotion != oldDelegate.reduceMotion ||
      playhead != oldDelegate.playhead;
}
