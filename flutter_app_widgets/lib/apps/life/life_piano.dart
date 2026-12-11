import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fmlink_apps/fmlink_apps.dart';

class LifePiano extends StatelessWidget {
  const LifePiano({
    super.key,
    required this.tuning,
    required this.onTuningChanged,
    required this.pitches,
    required this.transform,
    required this.voiceColors,
  });

  final LifeTuning tuning;
  final ValueChanged<LifeTuning> onTuningChanged;
  final ValueListenable<List<int>> pitches;
  final TransformationController transform;
  final List<Color> voiceColors;

  @override
  Widget build(BuildContext context) {
    final bands = <({LifePitch pitch, int top, int bottom})>[];
    var top = 0;
    var pitch = tuning.atRow(0);
    for (var row = 1; row < lifeSize; row++) {
      final next = tuning.atRow(row);
      if (next == pitch) continue;
      bands.add((pitch: pitch, top: top, bottom: row));
      top = row;
      pitch = next;
    }
    bands.add((pitch: pitch, top: top, bottom: lifeSize));

    final label = Theme.of(context).textTheme.labelSmall;
    final measure = TextPainter(
      text: TextSpan(text: 'C', style: label),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final labelHeight = measure.height;
    measure.dispose();
    return RepaintBoundary(
      child: SizedBox(
        width: 53,
        child: Semantics(
          label: 'Piano',
          container: true,
          explicitChildNodes: true,
          child: LayoutBuilder(
            builder: (context, constraints) => Stack(
              fit: StackFit.expand,
              children: [
                ListenableBuilder(
                  listenable: Listenable.merge([pitches, transform]),
                  builder: (context, _) {
                    final active = pitches.value;
                    final unit =
                        constraints.maxHeight *
                        transform.value.getMaxScaleOnAxis() /
                        lifeSize;
                    final y = transform.value.getTranslation().y;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        const ColoredBox(color: Color(0xfff7f8fa)),
                        for (final band in bands)
                          if (y + band.bottom * unit > 0 &&
                              y + band.top * unit < constraints.maxHeight)
                            Positioned(
                              top: y + band.top * unit,
                              height: (band.bottom - band.top) * unit,
                              right: 0,
                              left: band.pitch.isBlack ? 10 : 0,
                              child: _key(
                                band.pitch,
                                (band.bottom - band.top) * unit >= labelHeight
                                    ? label
                                    : null,
                                [
                                  for (
                                    var voice = 0;
                                    voice < active.length;
                                    voice++
                                  )
                                    if (active[voice] == band.pitch.mv)
                                      voiceColors[voice],
                                ],
                              ),
                            ),
                      ],
                    );
                  },
                ),
                for (final high in [true, false])
                  Positioned(
                    top: high ? 0 : null,
                    bottom: high ? null : 0,
                    left: 0,
                    right: 0,
                    height: math.min(26, constraints.maxHeight / 2),
                    child: _PitchGrip(
                      high: high,
                      tuning: tuning,
                      onChanged: onTuningChanged,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _key(LifePitch pitch, TextStyle? label, List<Color> voices) {
    final background = pitch.isBlack ? const Color(0xff27313c) : Colors.white;
    final ink =
        (voices.isEmpty ? background : voices.first).computeLuminance() > .29
        ? const Color(0xff18222e)
        : Colors.white;
    final name = pitch.name.replaceAll('#', ' sharp');
    final cents = pitch.cents;
    final offset = cents == 0 ? '' : ' ${cents > 0 ? '+' : ''}$cents cents';
    final key = Semantics(
      label: 'Piano key $name$offset',
      selected: voices.isNotEmpty,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          border: Border.all(color: const Color(0xffaeb9c6), width: .5),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (voices.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(.5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final color in voices)
                      Expanded(child: ColoredBox(color: color)),
                  ],
                ),
              ),
            if (label != null)
              ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      pitch.name,
                      maxLines: 1,
                      style: label.copyWith(color: ink),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return cents == 0 && label != null
        ? key
        : Tooltip(
            message: '${pitch.name}$offset',
            excludeFromSemantics: true,
            child: key,
          );
  }
}

class _PitchGrip extends StatefulWidget {
  const _PitchGrip({
    required this.high,
    required this.tuning,
    required this.onChanged,
  });

  final bool high;
  final LifeTuning tuning;
  final ValueChanged<LifeTuning> onChanged;

  @override
  State<_PitchGrip> createState() => _PitchGripState();
}

class _PitchGripState extends State<_PitchGrip> {
  var _distance = 0.0;
  late int _requested;

  int _bound(LifeTuning tuning) => widget.high ? tuning.upper : tuning.lower;
  LifeTuning _change(int note) =>
      widget.tuning.withBound(high: widget.high, note: note);

  void _drag(DragUpdateDetails details) {
    const pixelsPerSemitone = 8;
    _distance -= details.primaryDelta!;
    final steps = (_distance / pixelsPerSemitone).truncate();
    if (steps == 0) return;
    _distance -= steps * pixelsPerSemitone;
    final next = _change(_requested + steps);
    if (_requested == _bound(next)) return;
    _requested = _bound(next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final bound = _bound(widget.tuning);
    final label = widget.high ? 'Upper pitch bound' : 'Lower pitch bound';
    final increased = _change(bound + 1);
    final decreased = _change(bound - 1);
    final canRaise = _bound(increased) != bound;
    final canLower = _bound(decreased) != bound;
    return Semantics(
      label: label,
      value: LifeTuning.nameOf(bound),
      increasedValue: canRaise ? LifeTuning.nameOf(_bound(increased)) : null,
      decreasedValue: canLower ? LifeTuning.nameOf(_bound(decreased)) : null,
      onIncrease: canRaise ? () => widget.onChanged(increased) : null,
      onDecrease: canLower ? () => widget.onChanged(decreased) : null,
      child: Tooltip(
        excludeFromSemantics: true,
        message: '$label · ${LifeTuning.nameOf(bound)}',
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeUpDown,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) {
              _requested = bound;
              _distance = 0;
            },
            onVerticalDragUpdate: _drag,
            child: Align(
              alignment: widget.high
                  ? Alignment.topCenter
                  : Alignment.bottomCenter,
              child: Container(
                width: 30,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xff183353),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
