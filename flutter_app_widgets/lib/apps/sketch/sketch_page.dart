import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/track_colors.dart';
import '../../ui/delete_feedback.dart';
import '../../ui/guide_prompt.dart';
import '../../ui/overlay_style.dart';
import '../app_layout.dart';
import '../pattern_speed.dart';
import 'sketch_tutorial.dart';

class SketchPage extends StatefulWidget {
  const SketchPage({
    super.key,
    required this.session,
    required this.pattern,
    required this.canWrite,
  });

  final CvStreamSession session;
  final SketchPattern pattern;
  final bool canWrite;

  @override
  State<SketchPage> createState() => _SketchPageState();
}

class _SketchPageState extends State<SketchPage>
    with SingleTickerProviderStateMixin {
  late final SketchPlayer _player = SketchPlayer(
    widget.session,
    widget.pattern,
    canWrite: widget.canWrite,
  );
  final _playhead = ValueNotifier<double>(0);
  late final Ticker _playheadTicker;
  final _guidePreference = GuidePreference('sketch_tutorial_seen');
  SketchLesson? _lesson;
  int? _startingLength;
  bool _played = false, _guidePlayback = false;

  @override
  void initState() {
    super.initState();
    _playheadTicker = createTicker((_) => _playhead.value = _player.progress);
    _player.addListener(_updatePlayhead);
    WidgetsBinding.instance.addPostFrameCallback((_) => _offerTutorial());
  }

  Future<void> _offerTutorial() async {
    if (!await _guidePreference.read() &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true) {
      _showTutorial();
    }
  }

  void _showTutorial() {
    _startingLength ??= widget.pattern.length;
    _showLesson(SketchLesson.intro);
    unawaited(_guidePreference.write(true));
  }

  void _showLesson(SketchLesson? lesson) => setState(() => _lesson = lesson);

  void _play() {
    _guidePlayback = _lesson != null;
    _player.play();
  }

  Future<void> _stopPlayback() async {
    final played =
        _lesson == SketchLesson.play && _player.state == SketchPlayback.playing;
    _guidePlayback = false;
    await _player.stop();
    if (mounted && _lesson == SketchLesson.play && played) {
      setState(() => _played = true);
    }
  }

  void _toggleFollowSync() {
    _guidePlayback = false;
    _player.setFollowSync(!_player.followSync);
  }

  void _nextLesson() {
    switch (_lesson) {
      case SketchLesson.track:
        _showLesson(SketchLesson.length);
      case SketchLesson.length:
        _showLesson(SketchLesson.play);
      case SketchLesson.play:
        _showLesson(SketchLesson.done);
      case SketchLesson.done:
        _finishTutorial();
      default:
        break;
    }
  }

  void _previousLesson() {
    switch (_lesson) {
      case SketchLesson.track:
        _showLesson(SketchLesson.intro);
      case SketchLesson.length:
        _showLesson(SketchLesson.track);
      case SketchLesson.play:
        _stopGuidePlayback();
        _showLesson(SketchLesson.length);
      case SketchLesson.done:
        _showLesson(SketchLesson.play);
      default:
        break;
    }
  }

  void _stopGuidePlayback() {
    if (!_guidePlayback) return;
    _guidePlayback = false;
    unawaited(_player.stop());
  }

  void _finishTutorial() {
    _stopGuidePlayback();
    _startingLength = null;
    _played = false;
    _showLesson(null);
  }

  void _updatePlayhead() {
    if (_player.state == SketchPlayback.playing) {
      if (!_playheadTicker.isActive) _playheadTicker.start();
    } else {
      _playheadTicker.stop();
      _playhead.value = 0;
    }
  }

  @override
  void dispose() {
    _playheadTicker.dispose();
    _playhead.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _edit(int track) async {
    final teaching = _lesson == SketchLesson.track;
    final continued = await showGeneralDialog<bool>(
      context: context,
      barrierLabel: 'Return to Sketch tracks',
      barrierDismissible: true,
      barrierColor: overlayScrim(context),
      transitionDuration: overlayFadeDuration(context),
      pageBuilder: (context, _, _) => _TrackEditor(
        pattern: widget.pattern,
        track: track,
        teaching: teaching,
      ),
      transitionBuilder: (context, animation, _, child) => FadeTransition(
        opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
        child: child,
      ),
    );
    if (mounted && continued == true && _lesson == SketchLesson.track) {
      _nextLesson();
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) _stopGuidePlayback();
    },
    child: _buildPage(context),
  );

  Widget _buildPage(BuildContext context) => AppLayout(
    title: 'Sketch',
    onTutorial: _showTutorial,
    body: CallbackShortcuts(
      bindings: {
        if (_lesson != null)
          const SingleActivator(LogicalKeyboardKey.escape): _finishTutorial,
      },
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            _workspace(constraints.maxHeight),
            guideIntro(
              context,
              _lesson == SketchLesson.intro
                  ? SketchTutorialHint(
                      lesson: SketchLesson.intro,
                      onSkip: _finishTutorial,
                      onNext: () => _showLesson(SketchLesson.track),
                      tried: false,
                      canPlay: widget.canWrite,
                    )
                  : null,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _workspace(double height) => SafeArea(
    top: false,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: ListenableBuilder(
          listenable: Listenable.merge([widget.pattern, _player]),
          builder: (context, _) {
            final pattern = widget.pattern;
            final canPlay = widget.canWrite && _player.connected;
            final active =
                _player.state != SketchPlayback.stopped &&
                _player.state != SketchPlayback.waitingForTransport;
            final status = !_player.connected
                ? 'Control disconnected'
                : !widget.canWrite
                ? 'Connect via USB or Bluetooth to play'
                : _player.error ??
                      switch (_player.state) {
                        SketchPlayback.stopped => null,
                        SketchPlayback.starting => 'Connecting to CV Out…',
                        SketchPlayback.waitingForSync => 'Waiting for Sync…',
                        SketchPlayback.waitingForTransport =>
                          'Waiting for Sync Start…',
                        SketchPlayback.playing => 'Following Sync',
                        SketchPlayback.stopping => 'Stopping…',
                      };
            final lesson =
                _lesson == SketchLesson.play &&
                    !_player.followSync &&
                    _player.state == SketchPlayback.playing
                ? SketchLesson.stop
                : _lesson;
            final tried = switch (lesson) {
              SketchLesson.track => pattern.hasCurves,
              SketchLesson.length => pattern.length != _startingLength,
              SketchLesson.play => _played && !active,
              SketchLesson.done => true,
              _ => false,
            };
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CompactAppControls(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          tutorialHighlight(
                            _lesson == SketchLesson.play && !_player.followSync,
                            TextButton.icon(
                              key: const ValueKey('sketch-play'),
                              onPressed:
                                  !canPlay ||
                                      _player.followSync ||
                                      _player.state == SketchPlayback.stopping
                                  ? null
                                  : active
                                  ? _stopPlayback
                                  : _play,
                              icon: Icon(
                                active ? Icons.stop : Icons.play_arrow,
                              ),
                              label: Text(active ? 'Stop' : 'Play'),
                            ),
                          ),
                          tutorialHighlight(
                            _lesson == SketchLesson.play && _player.followSync,
                            Semantics(
                              checked: _player.followSync,
                              child: TextButton.icon(
                                key: const ValueKey('sketch-follow-sync'),
                                onPressed: canPlay ? _toggleFollowSync : null,
                                icon: Icon(
                                  _player.followSync
                                      ? Icons.check_box
                                      : Icons.check_box_outline_blank,
                                  size: 18,
                                ),
                                label: const Text('Follow Sync Start/Stop'),
                              ),
                            ),
                          ),
                        ],
                      ),
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          _SpeedControl(pattern: pattern),
                          if (_lesson == SketchLesson.length)
                            _tutorialOutline(left: -8),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DeleteIconButton(
                            tooltip: 'Clear All',
                            onPressed: pattern.hasCurves ? pattern.clear : null,
                          ),
                          if (status != null)
                            Flexible(
                              child: Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 6,
                                ),
                                child: Semantics(
                                  liveRegion:
                                      _player.state != SketchPlayback.playing,
                                  child: Text(
                                    status,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final height = math.max(
                        44.0,
                        (constraints.maxHeight - 12) / SketchPattern.trackCount,
                      );
                      return Stack(
                        children: [
                          ListView.builder(
                            padding: const EdgeInsets.fromLTRB(
                              _trackInset,
                              0,
                              _trackInset,
                              12,
                            ),
                            itemCount: SketchPattern.trackCount,
                            itemExtent: height,
                            itemBuilder: (context, track) => _TrackRow(
                              track: track,
                              curve: pattern.curve(track),
                              divisions: math.min(pattern.length, 16),
                              onTap: () => _edit(track),
                            ),
                          ),
                          Positioned(
                            left: _trackInset + _trackLabelWidth,
                            right: _trackInset + _trackTrailingWidth,
                            top: 0,
                            height: math.min(
                              constraints.maxHeight,
                              height * SketchPattern.trackCount,
                            ),
                            child: IgnorePointer(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  key: const ValueKey('sketch-playhead'),
                                  painter: _Playhead(
                                    _playhead,
                                    Theme.of(context).colorScheme.primary
                                        .withValues(alpha: active ? 1 : .48),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (_lesson == SketchLesson.track)
                            _tutorialOutline(left: 12, right: 12),
                        ],
                      );
                    },
                  ),
                ),
                if (lesson != null && lesson != SketchLesson.intro)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: height * .36),
                      child: SketchTutorialHint(
                        key: ValueKey(lesson),
                        lesson: lesson,
                        onSkip: _finishTutorial,
                        onBack: _previousLesson,
                        onNext:
                            tried || (lesson == SketchLesson.play && !canPlay)
                            ? _nextLesson
                            : null,
                        tried: tried,
                        canPlay: canPlay,
                        followSync: _player.followSync,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

const _trackInset = 16.0;
const _trackLabelWidth = 68.0;
const _trackTrailingWidth = 26.0;

Widget _tutorialOutline({required double left, double right = 0}) =>
    Positioned.fill(
      left: left,
      right: right,
      child: IgnorePointer(
        child: tutorialHighlight(true, const SizedBox.expand()),
      ),
    );

class _Playhead extends CustomPainter {
  _Playhead(this.progress, this.color) : super(repaint: progress);

  final ValueNotifier<double> progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width * progress.value;
    // The cap marks the timeline edge even when stopped at the first sample.
    final cap = x.clamp(0.0, math.max(0.0, size.width - 4)).toDouble();
    final paint = Paint()..color = color;
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      paint..strokeWidth = 1.5,
    );
    canvas.drawRect(Rect.fromLTWH(cap, 0, 4, 4), paint);
  }

  @override
  bool shouldRepaint(_Playhead oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

class _SpeedControl extends StatefulWidget {
  const _SpeedControl({required this.pattern});

  final SketchPattern pattern;

  @override
  State<_SpeedControl> createState() => _SpeedControlState();
}

class _SpeedControlState extends State<_SpeedControl> {
  final _menu = MenuController();
  final _text = TextEditingController();
  bool _editing = false, _invalid = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _edit() {
    _menu.close();
    final text = patternSpeedValue(
      widget.pattern.length,
      SketchPattern.normalLength,
    );
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    setState(() {
      _invalid = false;
      _editing = true;
    });
  }

  void _finish({bool leaving = false}) {
    if (!_editing) return;
    final value = patternLengthAtSpeed(_text.text, SketchPattern.normalLength);
    if (value != null) {
      widget.pattern.setLength(value);
    } else if (!leaving) {
      setState(() => _invalid = true);
      return;
    }
    setState(() => _editing = false);
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      const Text('Speed'),
      if (_editing)
        SizedBox(
          width: 64,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  setState(() => _editing = false),
            },
            child: TextField(
              key: const ValueKey('sketch-speed-input'),
              controller: _text,
              autofocus: true,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                isDense: true,
                errorText: _invalid ? 'Invalid speed' : null,
              ),
              onEditingComplete: _finish,
              onTapOutside: (_) => _finish(leaving: true),
            ),
          ),
        )
      else
        MenuAnchor(
          controller: _menu,
          menuChildren: [
            for (final length in patternSpeedLengths)
              MenuItemButton(
                onPressed: () => widget.pattern.setLength(length),
                child: Text(
                  '×${patternSpeedValue(length, SketchPattern.normalLength)}',
                ),
              ),
          ],
          builder: (context, controller, _) => InkWell(
            key: const ValueKey('sketch-speed'),
            onTap: () =>
                controller.isOpen ? controller.close() : controller.open(),
            onDoubleTap: _edit,
            child: Container(
              constraints: const BoxConstraints(
                minHeight: CompactAppControls.controlHeight,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '×${patternSpeedValue(widget.pattern.length, SketchPattern.normalLength)}',
                  ),
                  const Icon(Icons.arrow_drop_down, size: 18),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({
    required this.track,
    required this.curve,
    required this.divisions,
    required this.onTap,
  });
  final int track, divisions;
  final Int16List? curve;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    return Column(
      children: [
        const Divider(height: 1),
        Expanded(
          child: Semantics(
            label: 'Edit CV ${track + 1}',
            button: true,
            excludeSemantics: true,
            onTap: onTap,
            child: InkWell(
              key: ValueKey('sketch-track-${track + 1}'),
              onTap: onTap,
              child: Row(
                children: [
                  SizedBox(
                    width: _trackLabelWidth,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _TrackLabel(track: track),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: _Graph(
                        track: track,
                        curve: curve,
                        divisions: divisions,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: color.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TrackLabel extends StatelessWidget {
  const _TrackLabel({required this.track});

  final int track;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: trackColors[track ~/ 2],
      borderRadius: BorderRadius.circular(4),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        'CV ${track + 1}',
        maxLines: 1,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: track >= 6 ? Colors.white : const Color(0xff181e25),
        ),
      ),
    ),
  );
}

class _TrackEditor extends StatefulWidget {
  const _TrackEditor({
    required this.pattern,
    required this.track,
    required this.teaching,
  });
  final SketchPattern pattern;
  final int track;
  final bool teaching;

  @override
  State<_TrackEditor> createState() => _TrackEditorState();
}

class _TrackEditorState extends State<_TrackEditor> {
  (int, int)? _last;

  void _draw(Offset point, Size size) {
    final x =
        ((point.dx / size.width).clamp(0.0, 1.0) *
                (SketchPattern.sampleCount - 1))
            .round();
    final mv = (5000 - (point.dy / size.height).clamp(0.0, 1.0) * 10000)
        .round();
    final sample = (x, mv);
    if (_last == sample) return;
    final previous = _last ?? sample;
    widget.pattern.draw(widget.track, previous.$1, previous.$2, x, mv);
    _last = sample;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 34),
      child: SizedBox(
        width: math.min(media.width - 36, 980),
        height: math.min(media.height * .73, 580),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _TrackLabel(track: widget.track),
                    ),
                  ),
                  ListenableBuilder(
                    listenable: widget.pattern,
                    builder: (context, _) => DeleteIconButton(
                      key: const ValueKey('sketch-clear-track'),
                      tooltip: 'Clear CV ${widget.track + 1}',
                      onPressed: widget.pattern.curve(widget.track) == null
                          ? null
                          : () {
                              _last = null;
                              widget.pattern.clearTrack(widget.track);
                            },
                    ),
                  ),
                  IconButton(
                    tooltip: 'Return to Sketch tracks',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Expanded(
                child: Row(
                  children: [
                    SizedBox(
                      width: 48,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (final label in ['+5 V', '0 V', '−5 V'])
                            Text(label, style: theme.textTheme.labelSmall),
                        ],
                      ),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (_, constraints) {
                          final size = constraints.biggest;
                          return Semantics(
                            label: 'Draw voltage for CV ${widget.track + 1}',
                            child: tutorialHighlight(
                              widget.teaching,
                              GestureDetector(
                                key: const ValueKey('sketch-canvas'),
                                behavior: HitTestBehavior.opaque,
                                dragStartBehavior: DragStartBehavior.down,
                                onTapUp: (event) {
                                  _last = null;
                                  _draw(event.localPosition, size);
                                },
                                onPanStart: (event) {
                                  _last = null;
                                  _draw(event.localPosition, size);
                                },
                                onPanUpdate: (event) =>
                                    _draw(event.localPosition, size),
                                child: ListenableBuilder(
                                  listenable: widget.pattern,
                                  builder: (context, _) => _Graph(
                                    track: widget.track,
                                    curve: widget.pattern.curve(widget.track),
                                    divisions: math.min(
                                      widget.pattern.length,
                                      16,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.teaching)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: media.height * .29),
                    child: ListenableBuilder(
                      listenable: widget.pattern,
                      builder: (context, _) {
                        void close() => Navigator.of(context).pop();
                        return GuidePrompt(
                          inline: true,
                          title: 'Draw a curve',
                          content: const Text(
                            'Drag across the canvas. Height sets the voltage.',
                          ),
                          onDismiss: close,
                          actions: [
                            TextButton(
                              onPressed: close,
                              child: const Text('Back'),
                            ),
                            TutorialActionButton(
                              label: 'Continue',
                              onPressed:
                                  widget.pattern.curve(widget.track) == null
                                  ? null
                                  : () => Navigator.of(context).pop(true),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Graph extends StatelessWidget {
  const _Graph({
    required this.track,
    required this.curve,
    required this.divisions,
  });
  final Int16List? curve;
  final int track, divisions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRect(
      child: ColoredBox(
        color: scheme.surfaceContainerLow,
        child: CustomPaint(
          painter: _GraphPainter(
            curve,
            divisions,
            scheme.outlineVariant,
            trackColors[track ~/ 2],
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _GraphPainter extends CustomPainter {
  _GraphPainter(this.curve, this.divisions, this.grid, this.ink);
  final Int16List? curve;
  final int divisions;
  final Color grid, ink;

  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()..color = grid.withValues(alpha: .55);
    final dy = size.height / 2;
    canvas.drawLine(Offset(0, dy), Offset(size.width, dy), brush);
    for (var i = 1; i < divisions; i++) {
      final dx = size.width * i / divisions;
      canvas.drawLine(Offset(dx, 0), Offset(dx, size.height), brush);
    }
    final samples = curve;
    if (samples == null) return;
    final path = Path();
    final height = math.max(0.0, size.height - 2);
    for (var i = 0; i < samples.length; i++) {
      final x = size.width * i / (samples.length - 1);
      final y = 1 + height * (5000 - samples[i]) / 10000;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      brush
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(_GraphPainter oldDelegate) => true;
}
