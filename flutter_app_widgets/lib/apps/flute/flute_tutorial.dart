import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../ui/guide_prompt.dart';

class FluteTutorial extends StatefulWidget {
  const FluteTutorial({super.key, required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  State<FluteTutorial> createState() => _FluteTutorialState();
}

class _FluteTutorialState extends State<FluteTutorial>
    with SingleTickerProviderStateMixin {
  late final _air = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  int _step = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateAirflow();
  }

  void _updateAirflow() {
    if (_step == 2 && !MediaQuery.disableAnimationsOf(context)) {
      if (!_air.isAnimating) _air.repeat();
    } else {
      _air.stop();
      _air.value = .25;
    }
  }

  void _show(int step) {
    if (step == 3) {
      widget.onDismiss();
      return;
    }
    setState(() => _step = step);
    _updateAirflow();
  }

  @override
  void dispose() {
    _air.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => instrumentTutorial(
    context,
    step: _step,
    onStep: _show,
    onDismiss: widget.onDismiss,
    title: 'Flute',
    introduction:
        'Blow into the microphone to play the flute.\n\n'
        'CV 1/2 output pitch.\n'
        'CV 3/4 output breath.\n'
        'CV 5–8 each output a gate while the corresponding finger hole is held.',
    artworkLabel: _step == 1
        ? 'Hold the phone horizontally with the front camera on the right.'
        : 'Blow toward the microphone on the left edge of the phone.',
    artwork: FittedBox(
      fit: BoxFit.scaleDown,
      child: RepaintBoundary(
        child: CustomPaint(
          key: ValueKey('flute-tutorial-art-$_step'),
          size: const Size(320, 156),
          painter: _FluteArtwork(_air, blowing: _step == 2),
        ),
      ),
    ),
  );
}

class _FluteArtwork extends CustomPainter {
  _FluteArtwork(this.air, {required this.blowing})
    : super(repaint: blowing ? air : null);

  final Animation<double> air;
  final bool blowing;

  static const _caseColor = Color(0xff414448);
  static const _screenColor = Color(0xffbabcc0);
  static const _rimColor = Color(0xffdedfe0);
  static const _signal = Color(0xfff1f1f1);
  static final _shell = RRect.fromLTRBR(
    -87,
    -44,
    87,
    44,
    const Radius.circular(14),
  );
  static final _screen = RRect.fromLTRBR(
    -82,
    -39,
    82,
    39,
    const Radius.circular(10),
  );
  static final _camera = RRect.fromLTRBR(
    66,
    -15,
    77,
    15,
    const Radius.circular(5.5),
  );
  static final _profile = Path()
    ..moveTo(-137, -44)
    ..quadraticBezierTo(-119, -47, -117, -25)
    ..quadraticBezierTo(-117, -19, -108, -11)
    ..quadraticBezierTo(-104, -6, -115, -5)
    ..lineTo(-114, 0)
    ..quadraticBezierTo(-109, 2, -116, 5)
    ..quadraticBezierTo(-112, 7, -116, 11)
    ..quadraticBezierTo(-113, 23, -125, 23)
    ..quadraticBezierTo(-133, 25, -131, 40);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2.5;

    canvas.save();
    canvas.translate(blowing ? 51 : -19, 0);
    canvas.drawRRect(_shell, paint..color = _caseColor);
    canvas.drawRRect(_screen, paint..color = _screenColor);
    canvas.drawRRect(_camera, paint..color = _caseColor);
    canvas.drawCircle(const Offset(71.5, -6), 2.7, paint..color = _rimColor);
    canvas.drawRRect(
      _shell,
      paint
        ..style = PaintingStyle.stroke
        ..color = _rimColor,
    );
    if (blowing) {
      paint
        ..style = PaintingStyle.fill
        ..color = _signal;
      for (var i = -1; i <= 1; i++) {
        canvas.drawCircle(Offset(-87, i * 5), 1.75, paint);
      }
    } else {
      paint.color = _signal;
      canvas.drawRRect(_camera.inflate(4), paint);
      canvas.drawPath(
        Path()
          ..moveTo(90, 0)
          ..lineTo(121, 0)
          ..moveTo(112, -8)
          ..lineTo(121, 0)
          ..lineTo(112, 8),
        paint,
      );
    }
    canvas.restore();

    if (!blowing) return;
    paint
      ..style = PaintingStyle.stroke
      ..color = _signal;
    canvas.drawPath(_profile, paint);
    for (var i = -1; i <= 1; i++) {
      final phase = (air.value + (i + 1) / 3) % 1;
      final x = -102 + phase * 39;
      final y = i * 9.0 + 2;
      paint.color = _signal.withValues(alpha: math.sin(phase * math.pi));
      canvas.drawLine(Offset(x, y), Offset(x + 20, y - i * 2), paint);
    }
  }

  @override
  bool shouldRepaint(_FluteArtwork oldDelegate) =>
      oldDelegate.air != air || oldDelegate.blowing != blowing;
}
