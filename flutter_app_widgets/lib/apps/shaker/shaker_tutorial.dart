import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/guide_prompt.dart';

class ShakerTutorial extends StatefulWidget {
  const ShakerTutorial({super.key, required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  State<ShakerTutorial> createState() => _ShakerTutorialState();
}

class _ShakerTutorialState extends State<ShakerTutorial>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 880),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.stop();
      _motion.value = .125;
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): widget.onDismiss,
    },
    child: Focus(
      autofocus: true,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ModalBarrier(
            color: GuidePrompt.scrim,
            onDismiss: widget.onDismiss,
            semanticsLabel: MaterialLocalizations.of(context).closeButtonLabel,
          ),
          SafeArea(
            top: false,
            child: Center(
              child: Listener(
                behavior: HitTestBehavior.opaque,
                child: Semantics(
                  image: true,
                  label: 'Shake the phone from side to side',
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: const Size(224, 144),
                      painter: _ShakingPhone(_motion),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ShakingPhone extends CustomPainter {
  _ShakingPhone(this.motion) : super(repaint: motion);

  static final _shell = RRect.fromLTRBR(
    -64,
    -34,
    64,
    34,
    const Radius.circular(13),
  );
  static final _screen = RRect.fromLTRBR(
    -59,
    -29,
    59,
    29,
    const Radius.circular(9),
  );

  final Animation<double> motion;

  @override
  void paint(Canvas canvas, Size size) {
    final phase = motion.value * math.pi * 2;
    final swing = math.sin(phase);
    final direction = math.cos(phase);
    final scale = math.min(size.width / 224, size.height / 144);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);

    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.5;
    for (final side in [-1, 1]) {
      paint
        ..style = PaintingStyle.stroke
        ..color = const Color(0xfff1f1f1)
            .withValues(alpha: .68 + .24 * side * direction);
      final axis = side == 1 ? 0.0 : math.pi;
      for (final radius in [20.0, 29.0]) {
        canvas.drawArc(
          Rect.fromCircle(center: Offset(side * 75, 0), radius: radius),
          axis - .48,
          .96,
          false,
          paint,
        );
      }
    }

    canvas.translate(swing * 12, 0);
    canvas.rotate(swing * .29);
    canvas.drawRRect(
      _shell,
      paint
        ..style = PaintingStyle.fill
        ..color = const Color(0xff414448),
    );
    canvas.drawRRect(_screen, paint..color = const Color(0xffbabcc0));
    canvas.drawLine(
      const Offset(-54, -5),
      const Offset(-54, 5),
      paint..color = const Color(0xff414448),
    );
    canvas.drawRRect(
      _shell,
      paint
        ..style = PaintingStyle.stroke
        ..color = const Color(0xffdedfe0),
    );
  }

  @override
  bool shouldRepaint(_ShakingPhone oldDelegate) => oldDelegate.motion != motion;
}
