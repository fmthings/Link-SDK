import 'dart:async';

import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:fmlink_instrument_inputs/fmlink_instrument_inputs.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/guide_prompt.dart';
import '../../ui/treble_clef_icon.dart';
import '../app_layout.dart';
import 'flute_surface.dart';
import 'flute_tutorial.dart';

class FlutePage extends StatefulWidget {
  const FlutePage({
    super.key,
    required this.session,
    required this.canWrite,
    this.breathSamples = InstrumentInputs.breathSamples,
  });

  final CvStreamSession session;
  final bool canWrite;
  final Stream<FluteBreath> Function() breathSamples;

  @override
  State<FlutePage> createState() => _FlutePageState();
}

class _FlutePageState extends State<FlutePage> with WidgetsBindingObserver {
  final _voice = FluteVoice();
  final _guidePreference = GuidePreference('flute_tutorial_seen');
  final _clock = Stopwatch()..start();
  late FlutePlayer _player;
  StreamSubscription<FluteBreath>? _breath;
  Future<void> _cleanup = Future.value();
  Timer? _watchdog;
  int? _lastSample;
  int _generation = 0;
  bool _foreground = true, _leaving = false;
  bool _guidePending = true, _tutorialOpen = false;
  String _microphone = 'off';

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _foreground = switch (binding.lifecycleState) {
      AppLifecycleState.paused ||
      AppLifecycleState.hidden ||
      AppLifecycleState.detached => false,
      _ => true,
    };
    _attachPlayer();
    unawaited(_openFirstTutorial());
  }

  Future<void> _openFirstTutorial() async {
    final seen = await _guidePreference.read();
    if (!mounted || _leaving) return;
    _guidePending = false;
    if (seen) {
      unawaited(_start());
    } else {
      _openTutorial();
    }
  }

  void _openTutorial() {
    if (_tutorialOpen) return;
    setState(() => _tutorialOpen = true);
    if (_breath != null) _stop();
    unawaited(_guidePreference.write(true));
  }

  void _dismissTutorial() {
    setState(() => _tutorialOpen = false);
    unawaited(_start());
  }

  void _attachPlayer() {
    _player = FlutePlayer(widget.session, _voice);
    _player.status.addListener(_outputChanged);
  }

  @override
  void didUpdateWidget(FlutePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final replacement = oldWidget.session != widget.session;
    if (replacement || oldWidget.canWrite && !widget.canWrite) _stop();
    if (replacement) {
      final previous = _player;
      previous.status.removeListener(_outputChanged);
      _cleanup = _cleanup.then((_) => previous.dispose());
      _attachPlayer();
    }
    if (widget.canWrite && (replacement || !oldWidget.canWrite)) {
      unawaited(_start());
    }
  }

  void _outputChanged() {
    switch (_player.status.value) {
      case FluteOutput.disconnected:
      case FluteOutput.unsupported:
      case FluteOutput.failed:
      case FluteOutput.busy:
        _stop(stopOutput: false);
      default:
        break;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The microphone permission sheet makes the app inactive temporarily.
    if (state == AppLifecycleState.inactive) return;
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (!foreground) {
      _stop();
    } else if (widget.canWrite) {
      unawaited(_start());
    }
  }

  Future<void> _start() async {
    if (_breath != null || _leaving) return;
    final generation = ++_generation;
    await _cleanup;
    if (!mounted ||
        generation != _generation ||
        !_foreground ||
        _guidePending ||
        _tutorialOpen ||
        !widget.canWrite ||
        _player.status.value == FluteOutput.disconnected) {
      return;
    }
    setState(() => _microphone = 'permission');
    _breath = widget.breathSamples().listen(
      (sample) {
        if (generation != _generation) return;
        _lastSample = _clock.elapsedMilliseconds;
        _acceptBreath(sample.state, sample.level);
      },
      onError: (Object _) {
        if (generation == _generation) _acceptBreath('unavailable');
      },
      onDone: () {
        if (generation == _generation) _acceptBreath('unavailable');
      },
    );
    _watchdog = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final last = _lastSample;
      if (last != null &&
          _clock.elapsedMilliseconds - last > 1100 &&
          (_microphone == 'ready' || _microphone == 'calibrating')) {
        _acceptBreath('timeout');
      }
    });
    await _player.start();
  }

  void _acceptBreath(String state, [double level = 0]) {
    if (_microphone != state) setState(() => _microphone = state);
    _voice.updateBreath(state == 'ready' ? level : 0);
  }

  void _stop({bool stopOutput = true, bool notify = true}) {
    _generation++;
    _watchdog?.cancel();
    final breath = _breath;
    _breath = null;
    _lastSample = null;
    _voice.updateBreath(0);
    _voice.mask = 0;
    _microphone = 'off';
    if (notify) setState(() {});
    _cleanup = Future.wait<void>([
      _cleanup,
      if (stopOutput) _player.stop(),
      if (breath != null) breath.cancel(),
    ]);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _player.status.removeListener(_outputChanged);
    _stop(notify: false);
    final player = _player;
    unawaited(_cleanup.then((_) => player.dispose()));
    _voice.dispose();
    super.dispose();
  }

  String? _status(FluteOutput output) {
    if (_tutorialOpen) return null;
    if (!widget.canWrite) return 'Read-only connection';
    if (output != FluteOutput.live) return output.label;
    return switch (_microphone) {
      'permission' => 'Waiting for microphone…',
      'calibrating' => 'Calibrating microphone · keep quiet',
      'denied' => 'Microphone permission denied · enable in Settings',
      'interrupted' => 'Audio interrupted',
      'timeout' => 'Microphone timed out',
      'unavailable' => 'Built-in microphone unavailable',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) return;
        _leaving = true;
        _stop();
      },
      child: AppLayout(
        title: 'Flute',
        onTutorial: _openTutorial,
        tutorialKey: const ValueKey('flute-tutorial-help'),
        body: Stack(
          fit: StackFit.expand,
          children: [
            _performanceSurface(theme),
            guideFade(
              context,
              _tutorialOpen ? FluteTutorial(onDismiss: _dismissTutorial) : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _performanceSurface(ThemeData theme) => SafeArea(
    top: false,
    minimum: const EdgeInsets.fromLTRB(8, 0, 8, 8),
    child: Stack(
      fit: StackFit.expand,
      children: [
        FluteSurface(
          breath: _voice.level,
          onFingering: (mask) {
            _voice.mask = mask;
            _player.inputChanged();
          },
          reset: _generation,
        ),
        Positioned(
          top: 10,
          left: 12,
          right: 12,
          child: IgnorePointer(
            child: ValueListenableBuilder(
              valueListenable: _player.status,
              builder: (context, output, _) {
                final status = _status(output);
                if (status == null) return const SizedBox.shrink();
                return Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surface,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Text(
                        status,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Positioned(
          right: 12,
          bottom: 12,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              IconButton.filledTonal(
                tooltip: 'Scale',
                onPressed: _scale,
                icon: const TrebleClefIcon(),
              ),
              IconButton.filledTonal(
                tooltip: 'Fingering',
                onPressed: _chart,
                icon: const Icon(Icons.grid_view_rounded),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  void _chart() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('Fingering')),
          IconButton(
            tooltip: 'Close fingering',
            icon: const Icon(Icons.close),
            onPressed: Navigator.of(context).pop,
          ),
        ],
      ),
      content: SizedBox(
        width: 580,
        child: LayoutBuilder(
          builder: (context, constraints) => GridView.builder(
            shrinkWrap: true,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: constraints.maxWidth >= 440
                  ? 4
                  : constraints.maxWidth >= 200
                  ? 2
                  : 1,
              mainAxisExtent: 64,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
            ),
            itemCount: fluteFingering.length,
            itemBuilder: (context, index) {
              final mask = fluteFingering[index];
              return FluteFingeringTile(
                mask: mask,
                note: fluteNoteName(_voice.noteFor(mask)),
              );
            },
          ),
        ),
      ),
    ),
  );

  void _scale() => showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, updateDialog) {
        void change(VoidCallback update) {
          updateDialog(update);
          _player.inputChanged();
        }

        return AlertDialog(
          title: const Text('Scale'),
          content: Wrap(
            spacing: 20,
            runSpacing: 8,
            children: [
              _choice('Root Note', _voice.root, {
                for (var i = 0; i < 12; i++) i: fluteNoteNames[i],
              }, (root) => change(() => _voice.root = root)),
              _choice('Scale', _voice.scale, {
                for (final scale in FluteScale.values) scale: scale.label,
              }, (scale) => change(() => _voice.scale = scale)),
              _choice('Octave', _voice.octave, {
                for (var i = 0; i <= 5; i++) i: '$i',
              }, (octave) => change(() => _voice.octave = octave)),
            ],
          ),
          actions: [
            TextButton(
              onPressed: Navigator.of(context).pop,
              child: const Text('Done'),
            ),
          ],
        );
      },
    ),
  );

  Widget _choice<T>(
    String label,
    T current,
    Map<T, String> options,
    ValueChanged<T> onChanged,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelMedium),
      DropdownButton<T>(
        value: current,
        items: [
          for (final option in options.entries)
            DropdownMenuItem(value: option.key, child: Text(option.value)),
        ],
        onChanged: (value) {
          if (value != null) onChanged(value);
        },
      ),
    ],
  );
}
