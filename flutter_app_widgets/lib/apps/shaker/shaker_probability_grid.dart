import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../theme/track_colors.dart';
import 'package:fmlink_apps/fmlink_apps.dart';

class ShakerProbabilityGrid extends StatefulWidget {
  const ShakerProbabilityGrid({
    super.key,
    required this.weights,
    required this.flashes,
  });

  final ShakerWeights weights;
  final ValueListenable<(int, int)> flashes;

  @override
  State<ShakerProbabilityGrid> createState() => _ShakerProbabilityGridState();
}

class _ShakerProbabilityGridState extends State<ShakerProbabilityGrid>
    with TickerProviderStateMixin {
  late final _attacks = List.generate(
    ShakerWeights.count,
    (_) => AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 64),
    ),
  );

  @override
  void initState() {
    super.initState();
    widget.flashes.addListener(_hit);
  }

  @override
  void didUpdateWidget(ShakerProbabilityGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.flashes == widget.flashes) return;
    oldWidget.flashes.removeListener(_hit);
    widget.flashes.addListener(_hit);
    _hit();
  }

  void _hit() {
    final (mask, _) = widget.flashes.value;
    for (var output = 0; output < _attacks.length; output++) {
      final attack = _attacks[output];
      if (mask == 0) {
        attack.reset();
      } else if (mask & (1 << output) != 0) {
        attack.reverse(from: 1);
      }
    }
  }

  @override
  void dispose() {
    widget.flashes.removeListener(_hit);
    for (final attack in _attacks) {
      attack.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      return _branch(1, size, across: size.width >= size.height);
    },
  );

  Widget _branch(int branch, Size size, {required bool across}) {
    final extent = across ? size.width : size.height;
    if (extent <= 0) return const SizedBox.shrink();

    final ratio = widget.weights.split(branch);
    final cut = extent * ratio;
    final firstSize = Size(
      across ? cut : size.width,
      across ? size.height : cut,
    );
    final secondSize = Size(
      across ? size.width - cut : size.width,
      across ? size.height : size.height - cut,
    );
    void drag(DragUpdateDetails details) =>
        _resize(branch, details.primaryDelta! / extent);

    Widget child(int index, Size childSize) => index < ShakerWeights.count
        ? _branch(index, childSize, across: !across)
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragUpdate: across ? drag : null,
            onVerticalDragUpdate: across ? null : drag,
            child: _tile(index - ShakerWeights.count),
          );

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: 0,
          left: 0,
          width: firstSize.width,
          height: firstSize.height,
          child: child(branch * 2, firstSize),
        ),
        Positioned(
          right: 0,
          bottom: 0,
          width: secondSize.width,
          height: secondSize.height,
          child: child(branch * 2 + 1, secondSize),
        ),
        Positioned(
          left: across ? cut - 16 : 0,
          top: across ? 0 : cut - 16,
          width: across ? 32 : size.width,
          height: across ? size.height : 32,
          child: _handle(branch, ratio, across, drag),
        ),
      ],
    );
  }

  void _resize(int branch, double delta) {
    if (widget.weights.resize(branch, widget.weights.split(branch) + delta)) {
      setState(() {});
    }
  }

  Widget _handle(
    int branch,
    double ratio,
    bool across,
    GestureDragUpdateCallback drag,
  ) {
    const step = 0.025;
    final colors = Theme.of(context).colorScheme;
    final limits = widget.weights.splitLimits(branch);
    String label(double fraction) =>
        '${(fraction.clamp(limits.min, limits.max) * 100).toStringAsFixed(1)} percent';

    return Semantics(
      slider: true,
      label: across
          ? 'Resize left and right blocks'
          : 'Resize top and bottom blocks',
      value: label(ratio),
      increasedValue: label(ratio + step),
      decreasedValue: label(ratio - step),
      onIncrease: ratio < limits.max ? () => _resize(branch, step) : null,
      onDecrease: ratio > limits.min ? () => _resize(branch, -step) : null,
      child: MouseRegion(
        cursor: across
            ? SystemMouseCursors.resizeColumn
            : SystemMouseCursors.resizeRow,
        child: GestureDetector(
          key: ValueKey('shaker-split-$branch'),
          behavior: HitTestBehavior.translucent,
          onHorizontalDragUpdate: across ? drag : null,
          onVerticalDragUpdate: across ? null : drag,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: across ? 2 : double.infinity,
                height: across ? double.infinity : 2,
                color: colors.surface,
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.onSurface.withValues(alpha: 0.66),
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(color: colors.surface),
                ),
                child: SizedBox(
                  width: across ? 6 : 22,
                  height: across ? 22 : 6,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(int output) {
    final color = trackColors[output % trackColors.length];
    final percent = (widget.weights.probability(output) * 100).toStringAsFixed(
      1,
    );
    final theme = Theme.of(context).textTheme;
    final attack = _attacks[output];
    final intensity = MediaQuery.disableAnimationsOf(context) ? 0.28 : 0.82;
    Widget labels(Color foreground) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'CV ${output + 1}',
              style: theme.labelLarge?.copyWith(color: foreground),
            ),
            Text(
              '$percent%',
              style: theme.headlineMedium?.copyWith(color: foreground),
            ),
          ],
        ),
      ),
    );
    late final darkLabels = labels(Colors.black);
    late final lightLabels = labels(Colors.white);
    final key = ValueKey('shaker-cv-${output + 1}');
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: attack,
        builder: (context, _) {
          final tint = Color.lerp(
            color,
            Colors.white,
            intensity * Curves.easeIn.transform(attack.value),
          )!;
          return ColoredBox(
            key: key,
            color: tint,
            child: tint.computeLuminance() > 0.18 ? darkLabels : lightLabels,
          );
        },
      ),
    );
  }
}
