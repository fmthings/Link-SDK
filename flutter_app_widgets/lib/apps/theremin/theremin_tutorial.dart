import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/track_colors.dart';
import '../../ui/guide_prompt.dart';

class ThereminTutorial extends StatefulWidget {
  const ThereminTutorial({super.key, required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  State<ThereminTutorial> createState() => _ThereminTutorialState();
}

class _ThereminTutorialState extends State<ThereminTutorial>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  var _step = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  void _updateMotion() {
    if (_step == 0 || MediaQuery.disableAnimationsOf(context)) {
      _motion.stop();
      _motion.value = .28;
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  void _show(int step) {
    if (step == 3) {
      widget.onDismiss();
      return;
    }
    setState(() => _step = step);
    _updateMotion();
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => instrumentTutorial(
    context,
    step: _step,
    onStep: _show,
    onDismiss: widget.onDismiss,
    title: 'Theremin',
    introduction:
        'Play the theremin by raising or lowering your left hand.\n\n'
        'X controls CV 1/2. Y controls CV 3/4.\n'
        'CV 5–8 output four consecutive notes in the selected scale.\n\n'
        'Double-tap the left side to open settings.',
    artworkLabel: _step == 1
        ? 'Hold the phone horizontally with the front camera on the left.'
        : 'Raise or lower your left hand above the camera. '
              'Move your right index finger on the screen to control X and Y.',
    artwork: RepaintBoundary(
      child: CustomPaint(
        key: ValueKey('theremin-tutorial-art-$_step'),
        size: const Size(300, 170),
        painter: _ThereminArtwork(_motion, hands: _step == 2),
      ),
    ),
  );
}

class _ThereminArtwork extends CustomPainter {
  _ThereminArtwork(this.motion, {required this.hands}) : super(repaint: motion);

  final Animation<double> motion;
  final bool hands;

  static const _phone = Color(0xff414448);
  static const _glass = Color(0xffbabcc0);
  static const _outline = Color(0xffdedfe0);
  static const _signal = Color(0xfff1f1f1);
  static const _lens = Offset(-76, 0);
  static final _camera = RRect.fromRectAndRadius(
    Rect.fromCenter(center: _lens, width: 7, height: 20),
    const Radius.circular(3.5),
  );
  static final _shell = RRect.fromRectAndRadius(
    const Rect.fromLTWH(-87, -46, 174, 92),
    const Radius.circular(14),
  );
  static final _screen = RRect.fromRectAndRadius(
    const Rect.fromLTWH(-82, -41, 164, 82),
    const Radius.circular(10),
  );

  // Overhead silhouettes. The thumbs point inward on both hands.
  static final _leftHand = Path()
    ..moveTo(-11, 28)
    ..lineTo(-13, 14)
    ..quadraticBezierTo(-18, 6, -17, -4)
    ..lineTo(-16, -19)
    ..quadraticBezierTo(-15, -24, -11, -21)
    ..lineTo(-9, -10)
    ..lineTo(-8, -29)
    ..quadraticBezierTo(-6, -35, -2, -30)
    ..lineTo(-1, -13)
    ..lineTo(1, -33)
    ..quadraticBezierTo(4, -39, 8, -33)
    ..lineTo(7, -13)
    ..lineTo(10, -28)
    ..quadraticBezierTo(14, -32, 16, -25)
    ..lineTo(14, -7)
    ..lineTo(14, 0)
    ..lineTo(23, -7)
    ..quadraticBezierTo(29, -8, 28, -2)
    ..lineTo(18, 12)
    ..quadraticBezierTo(13, 19, 12, 28)
    ..close();
  static final _rightHand = Path()
    ..moveTo(-10, 26)
    ..quadraticBezierTo(-11, 14, -20, 7)
    ..quadraticBezierTo(-26, 0, -21, -3)
    ..quadraticBezierTo(-18, -5, -13, 0)
    ..lineTo(-5, 6)
    ..lineTo(-5, -27)
    ..quadraticBezierTo(-5, -33, 0, -33)
    ..quadraticBezierTo(5, -33, 5, -27)
    ..lineTo(5, -8)
    ..quadraticBezierTo(10, -13, 14, -7)
    ..quadraticBezierTo(20, -10, 22, -2)
    ..quadraticBezierTo(27, -1, 26, 8)
    ..quadraticBezierTo(26, 15, 15, 26)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final phase = motion.value * 2 * math.pi;
    final lift = .5 - .5 * math.cos(phase);
    final scale = math.min(size.width / 300, size.height / 170);
    canvas.translate(size.width / 2, size.height / 2 - (hands ? 12 : 0));
    canvas.scale(scale);

    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.5;
    canvas.drawRRect(_shell, paint..color = _phone);
    canvas.drawRRect(_screen, paint..color = _glass);

    if (hands) {
      final touch = Offset(
        40 + 19 * math.sin(phase),
        -5 + 15 * math.cos(phase),
      );
      canvas.save();
      canvas.clipRRect(_screen);
      canvas.drawRect(
        Rect.fromLTRB(-82, 36 - 66 * lift, 0, 41),
        paint..color = trackColors[0],
      );
      canvas.drawLine(
        Offset(0, touch.dy),
        Offset(82, touch.dy),
        paint..color = trackColors[1],
      );
      canvas.drawLine(
        Offset(touch.dx, -41),
        Offset(touch.dx, 41),
        paint..color = trackColors[0],
      );
      canvas.drawCircle(touch, 4, paint..color = _phone);
      canvas.restore();

      final hover = const Offset(-47, 5);
      paint
        ..style = PaintingStyle.stroke
        ..color = _signal;
      canvas.drawOval(
        Rect.fromCenter(
          center: hover,
          width: 48 + 15 * lift,
          height: 32 + 11 * lift,
        ),
        paint,
      );
      _drawHand(canvas, _leftHand, hover, .69 + .30 * lift, paint);
      _drawHand(canvas, _rightHand, touch + const Offset(0, 33), 1, paint);
    } else {
      final tip = Offset(-119 - 4 * lift, 0);
      final arrow = Path()
        ..moveTo(-94, 0)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(tip.dx + 9, -7)
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(tip.dx + 9, 7);
      canvas.drawPath(
        arrow,
        paint
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..color = _signal,
      );
    }

    canvas.drawRRect(
      _camera,
      paint
        ..style = PaintingStyle.fill
        ..color = _phone,
    );
    canvas.drawCircle(_lens.translate(0, -4), 1.6, paint..color = _glass);
    canvas.drawRRect(
      _shell,
      paint
        ..style = PaintingStyle.stroke
        ..color = _outline,
    );
  }

  static void _drawHand(
    Canvas canvas,
    Path path,
    Offset center,
    double scale,
    Paint paint,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(scale);
    canvas.drawPath(
      path,
      paint
        ..style = PaintingStyle.fill
        ..color = _signal,
    );
    canvas.drawPath(
      path,
      paint
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..color = _phone,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ThereminArtwork oldDelegate) =>
      oldDelegate.motion != motion || oldDelegate.hands != hands;
}
