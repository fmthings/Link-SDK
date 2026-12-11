import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:material_ui/material_ui.dart';

import '../../theme/track_colors.dart';
import 'flute_ripples.dart';

class FluteSurface extends StatefulWidget {
  const FluteSurface({
    super.key,
    required this.breath,
    required this.onFingering,
    required this.reset,
  });

  final ValueListenable<double> breath;
  final ValueChanged<int> onFingering;
  final int reset;

  @override
  State<FluteSurface> createState() => _FluteSurfaceState();
}

class _FluteSurfaceState extends State<FluteSurface> {
  static const _radius = Radius.circular(14);
  final _pointers = <int, Offset>{};
  int _mask = 0;

  @override
  void didUpdateWidget(FluteSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reset != oldWidget.reset) {
      _pointers.clear();
      _mask = 0;
    }
  }

  void _update(List<RRect> pads) {
    var mask = 0;
    for (final position in _pointers.values) {
      final hole = pads.indexWhere((pad) => pad.contains(position));
      if (hole >= 0) mask |= 1 << hole;
    }
    if (mask == _mask) return;
    setState(() => _mask = mask);
    widget.onFingering(mask);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 6.0;
        final size = constraints.biggest;
        final width = math.max(0.0, (size.width - 3 * gap) / 4);
        final pads = [
          for (var hole = 0; hole < 4; hole++)
            RRect.fromRectAndRadius(
              Rect.fromLTWH(hole * (width + gap), 0, width, size.height),
              _radius,
            ),
        ];

        void pointer(PointerEvent event, {bool remove = false}) {
          if (remove) {
            _pointers.remove(event.pointer);
          } else {
            _pointers[event.pointer] = event.localPosition;
          }
          _update(pads);
        }

        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            if (event.buttons & kPrimaryButton != 0) pointer(event);
          },
          onPointerMove: (event) {
            if (_pointers.containsKey(event.pointer)) pointer(event);
          },
          onPointerUp: (event) => pointer(event, remove: true),
          onPointerCancel: (event) => pointer(event, remove: true),
          child: Stack(
            fit: StackFit.expand,
            children: [
              for (var hole = 0; hole < 4; hole++)
                Positioned.fromRect(
                  rect: pads[hole].outerRect,
                  child: Semantics(
                    label: 'Hole ${hole + 1}',
                    selected: _mask & (1 << hole) != 0,
                    child: _FluteHole(
                      key: ValueKey('flute-hole-$hole'),
                      index: hole,
                      closed: _mask & (1 << hole) != 0,
                      radius: _radius,
                    ),
                  ),
                ),
              IgnorePointer(
                child: RepaintBoundary(
                  child: FluteRipples(
                    breath: widget.breath,
                    reset: widget.reset,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _FluteHole extends StatelessWidget {
  const _FluteHole({
    super.key,
    required this.index,
    required this.closed,
    this.radius,
  });

  final int index;
  final bool closed;
  final Radius? radius;

  @override
  Widget build(BuildContext context) {
    final color = trackColors[index];
    final base = Theme.of(context).colorScheme.surface;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: radius == null ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: radius == null ? null : BorderRadius.all(radius!),
        color: closed
            ? color
            : Color.alphaBlend(color.withValues(alpha: .16), base),
        border: Border.all(color: color, width: 2),
      ),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '${index + 1}',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: closed && index >= 2 ? Colors.white : trackColors.last,
              fontWeight: FontWeight.w600,
              fontSize: radius == null ? 13 : 28,
              height: 1,
            ),
          ),
        ),
      ),
    );
  }
}

class FluteFingeringTile extends StatelessWidget {
  const FluteFingeringTile({super.key, required this.mask, required this.note});
  final int mask;
  final String note;

  @override
  Widget build(BuildContext context) => Semantics(
    label:
        '$note, closed holes ${[for (var bit = 0; bit < 4; bit++)
          if (mask & (1 << bit) != 0) bit + 1].join(", ")}',
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 6,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                for (var hole = 0; hole < 4; hole++)
                  SizedBox.square(
                    dimension: 20,
                    child: _FluteHole(
                      key: ValueKey('flute-fingering-hole-$hole'),
                      index: hole,
                      closed: mask & (1 << hole) != 0,
                    ),
                  ),
              ],
            ),
          ),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(note, style: Theme.of(context).textTheme.labelLarge),
            ),
          ),
        ],
      ),
    ),
  );
}
