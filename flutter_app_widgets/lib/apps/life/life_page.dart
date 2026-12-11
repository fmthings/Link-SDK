import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/track_colors.dart';
import '../../ui/delete_feedback.dart';
import '../../ui/guide_prompt.dart';
import '../../ui/treble_clef_icon.dart';
import '../app_layout.dart';
import '../pattern_speed.dart';
import 'life_grid.dart';
import 'life_tutorial.dart';

class LifePage extends StatefulWidget {
  const LifePage({super.key, required this.session, required this.canWrite});

  final CvStreamSession session;
  final bool canWrite;

  @override
  State<LifePage> createState() => _LifePageState();
}

class _LifePageState extends State<LifePage> {
  late var _player = LifePlayer(widget.session);
  Future<void>? _playerStop;
  var _brush = LifeBrush.cell;

  final _guidePreference = GuidePreference('life_tutorial_seen');
  LifeLesson? _lesson;
  bool _tried = false;

  @override
  void initState() {
    super.initState();
    unawaited(_openFirstGuide());
  }

  Future<void> _openFirstGuide() async {
    if (await _guidePreference.read() || !mounted) return;
    _openGuide();
  }

  void _openGuide() {
    _showLesson(LifeLesson.intro);
    unawaited(_guidePreference.write(true));
  }

  void _showLesson(LifeLesson? lesson) => setState(() {
    _lesson = lesson;
    _tried = false;
  });

  void _triedLesson(LifeLesson lesson) {
    if (_lesson == lesson && !_tried) setState(() => _tried = true);
  }

  Widget _guide(LifeLesson lesson) => TutorialPrompt(
    key: ValueKey(lesson),
    inline: lesson != LifeLesson.intro,
    title: lesson.title,
    description: lesson.description,
    tried: _tried,
    finish: lesson == LifeLesson.play,
    onNext: () => _showLesson(
      lesson == LifeLesson.play ? null : LifeLesson.values[lesson.index + 1],
    ),
    onBack: lesson == LifeLesson.intro
        ? null
        : () => _showLesson(LifeLesson.values[lesson.index - 1]),
    onSkip: () => _showLesson(null),
  );

  Widget _highlight(LifeLesson lesson, Widget child) =>
      tutorialHighlight(_lesson == lesson, child);

  @override
  void didUpdateWidget(LifePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      final previous = _player;
      final stopping = _playerStop = previous.stop();
      unawaited(
        stopping.then((_) {
          if (!mounted || !identical(stopping, _playerStop)) return;
          final next = LifePlayer(widget.session)
            ..setSeed(previous.board)
            ..patternLength = previous.patternLength
            ..evolutionRate = previous.evolutionRate
            ..tuning = previous.tuning;
          setState(() {
            _player = next;
            _playerStop = null;
          });
          previous.dispose();
        }),
      );
    } else if (oldWidget.canWrite && !widget.canWrite) {
      unawaited(_player.stop());
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  void _randomize() {
    final random = Random();
    int bits() => (random.nextInt(1 << 32) << 32) | random.nextInt(1 << 32);
    _player.setSeed(List.generate(lifeSize, (_) => bits() & bits()));
    _triedLesson(LifeLesson.draw);
  }

  Future<void> _selectScale(LifeScale scale) async {
    if (scale != LifeScale.custom) {
      setState(() => _player.tuning = _player.tuning.withScale(scale));
      _triedLesson(LifeLesson.tuning);
      return;
    }

    var degrees = _player.tuning.customDegrees;
    final selected = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: const Text('Custom scale'),
          scrollable: true,
          content: SizedBox(
            width: 310,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Semitones above the root'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    const Chip(label: Text('0 · Root')),
                    for (var degree = 1; degree < 12; degree++)
                      FilterChip(
                        label: Text('+$degree'),
                        selected: (degrees & (1 << degree)) != 0,
                        onSelected: (_) =>
                            refresh(() => degrees ^= 1 << degree),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, degrees),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (selected != null && mounted) {
      setState(
        () =>
            _player.tuning = _player.tuning.withScale(scale, degrees: selected),
      );
      _triedLesson(LifeLesson.tuning);
    }
  }

  @override
  Widget build(BuildContext context) => AppLayout(
    title: 'Life',
    onTutorial: _openGuide,
    tutorialKey: const ValueKey('life-tutorial-help'),
    body: CallbackShortcuts(
      bindings: {
        if (_lesson != null)
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _showLesson(null),
      },
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            _workspace(constraints.maxHeight),
            guideIntro(
              context,
              _lesson == LifeLesson.intro ? _guide(LifeLesson.intro) : null,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _workspace(double height) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height * .54),
            child: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: _player,
                builder: (context, _) {
                  final state = _player.state;
                  final active = state != LifePlayback.stopped;
                  final status = !_player.connected
                      ? 'Control disconnected'
                      : !widget.canWrite
                      ? 'Connect via USB or Bluetooth to play'
                      : _player.error ??
                            switch (state) {
                              LifePlayback.waiting => 'Waiting for Sync…',
                              LifePlayback.stopping => 'Stopping…',
                              _ => null,
                            };
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CompactAppControls(
                        child: OverflowBar(
                          spacing: 12,
                          alignment: MainAxisAlignment.spaceBetween,
                          overflowAlignment: OverflowBarAlignment.end,
                          children: [
                            Wrap(
                              spacing: 14,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _highlight(
                                  LifeLesson.play,
                                  TextButton.icon(
                                    onPressed:
                                        !widget.canWrite ||
                                            _playerStop != null ||
                                            !_player.connected ||
                                            state == LifePlayback.stopping
                                        ? null
                                        : active
                                        ? () {
                                            unawaited(_player.stop());
                                            _triedLesson(LifeLesson.play);
                                          }
                                        : () {
                                            _player.play();
                                            _triedLesson(LifeLesson.play);
                                          },
                                    icon: Icon(
                                      active ? Icons.stop : Icons.play_arrow,
                                    ),
                                    label: Text(active ? 'Stop' : 'Play'),
                                  ),
                                ),
                                _highlight(
                                  LifeLesson.timing,
                                  _SpeedControl(
                                    value: _player.patternLength,
                                    onChanged: (value) {
                                      setState(
                                        () => _player.patternLength = value,
                                      );
                                      _triedLesson(LifeLesson.timing);
                                    },
                                  ),
                                ),
                                _highlight(
                                  LifeLesson.timing,
                                  _timingMenu(
                                    'Evolution  ${_evolutionLabel(_player.evolutionRate)}',
                                    [
                                      for (final rate in [
                                        0,
                                        1,
                                        2,
                                        4,
                                        8,
                                        16,
                                        32,
                                      ])
                                        MenuItemButton(
                                          onPressed: () {
                                            setState(
                                              () =>
                                                  _player.evolutionRate = rate,
                                            );
                                            _triedLesson(LifeLesson.timing);
                                          },
                                          child: Text(_evolutionLabel(rate)),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            Wrap(
                              spacing: 6,
                              alignment: WrapAlignment.end,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _highlight(
                                  LifeLesson.draw,
                                  PopupMenuButton<LifeBrush>(
                                    tooltip: 'Brush',
                                    padding: EdgeInsets.zero,
                                    position: PopupMenuPosition.under,
                                    icon: const Icon(Icons.brush_outlined),
                                    itemBuilder: (_) => [
                                      for (final brush in LifeBrush.values)
                                        CheckedPopupMenuItem(
                                          value: brush,
                                          checked: _brush == brush,
                                          child: Text(brush.label),
                                        ),
                                    ],
                                    onSelected: (brush) {
                                      setState(() => _brush = brush);
                                      _triedLesson(LifeLesson.draw);
                                    },
                                  ),
                                ),
                                _highlight(
                                  LifeLesson.draw,
                                  PopupMenuButton<void>(
                                    tooltip: 'Random',
                                    padding: EdgeInsets.zero,
                                    position: PopupMenuPosition.under,
                                    icon: const Icon(Icons.casino_outlined),
                                    itemBuilder: (_) => [
                                      PopupMenuItem(
                                        onTap: _randomize,
                                        child: const Text('Randomize'),
                                      ),
                                    ],
                                  ),
                                ),
                                _highlight(
                                  LifeLesson.tuning,
                                  PopupMenuButton<LifeScale>(
                                    tooltip: 'Scale',
                                    padding: EdgeInsets.zero,
                                    position: PopupMenuPosition.under,
                                    icon: TrebleClefIcon(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurface,
                                    ),
                                    itemBuilder: (_) => [
                                      for (final scale in LifeScale.values)
                                        CheckedPopupMenuItem(
                                          value: scale,
                                          checked:
                                              _player.tuning.scale == scale,
                                          child: Text(scale.label),
                                        ),
                                    ],
                                    onSelected: _selectScale,
                                  ),
                                ),
                                DeleteIconButton(
                                  tooltip: 'Clear All',
                                  onPressed: () =>
                                      _player.setSeed(List.filled(lifeSize, 0)),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (status != null)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            status,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _CvStrip(),
                const SizedBox(width: 12),
                Expanded(
                  child: _highlight(
                    LifeLesson.draw,
                    LifeGrid(
                      key: ObjectKey(_player),
                      player: _player,
                      brush: _brush,
                      onPaint: () => _triedLesson(LifeLesson.draw),
                      onTune: () => _triedLesson(LifeLesson.tuning),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_lesson case final lesson? when lesson != LifeLesson.intro)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: height * .36),
              child: _guide(lesson),
            ),
        ],
      ),
    ),
  );
}

class _CvStrip extends StatelessWidget {
  const _CvStrip();

  @override
  Widget build(BuildContext context) {
    final label = Theme.of(context).textTheme.labelSmall;
    return SizedBox(
      width: 66,
      child: Column(
        children: [
          for (var index = 0; index < 8; index++)
            Expanded(
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: trackColors[index ~/ 2],
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '${index + 1}',
                        semanticsLabel: 'CV ${index + 1}',
                        style: label?.copyWith(
                          color: index >= 6
                              ? Colors.white
                              : const Color(0xff181e25),
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(index.isEven ? 'Pitch' : 'Gate', style: label),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String _evolutionLabel(int rate) => rate == 0 ? 'Freeze' : '×$rate';

Widget _timingMenu(String label, List<Widget> items) => MenuAnchor(
  menuChildren: items,
  builder: (context, controller, _) => TextButton.icon(
    onPressed: () => controller.isOpen ? controller.close() : controller.open(),
    iconAlignment: IconAlignment.end,
    icon: const Icon(Icons.arrow_drop_down, size: 18),
    label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
  ),
);

class _SpeedControl extends StatelessWidget {
  const _SpeedControl({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  Future<void> _edit(BuildContext context) async {
    final form = GlobalKey<FormState>();
    var beats = value;
    void submit(BuildContext context) {
      if (form.currentState!.validate()) Navigator.pop(context, beats);
    }

    final length = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Speed'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: patternSpeedValue(value, LifePlayer.normalLength),
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Multiplier'),
            validator: (value) {
              final length = patternLengthAtSpeed(
                value ?? '',
                LifePlayer.normalLength,
              );
              if (length == null) {
                return 'Enter a speed that gives a 1–64 beat loop';
              }
              beats = length;
              return null;
            },
            onFieldSubmitted: (_) => submit(context),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => submit(context),
            child: const Text('Set'),
          ),
        ],
      ),
    );
    if (length != null && context.mounted) onChanged(length);
  }

  @override
  Widget build(BuildContext context) => _timingMenu(
    'Speed  ×${patternSpeedValue(value, LifePlayer.normalLength)}',
    [
      for (final beats in [...patternSpeedLengths, null])
        MenuItemButton(
          onPressed: () => beats == null ? _edit(context) : onChanged(beats),
          child: Text(
            beats == null
                ? 'Custom…'
                : '×${patternSpeedValue(beats, LifePlayer.normalLength)}',
          ),
        ),
    ],
  );
}
