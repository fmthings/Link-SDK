import 'package:material_ui/material_ui.dart';

class TrebleClefIcon extends StatelessWidget {
  const TrebleClefIcon({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(18, 20),
    painter: _TrebleClefPainter(
      color ??
          IconTheme.of(context).color ??
          Theme.of(context).colorScheme.onSurface,
    ),
  );
}

class _TrebleClefPainter extends CustomPainter {
  const _TrebleClefPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 20, size.height / 24);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.55
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final clef = Path()
      ..moveTo(8.9, 22.4)
      ..cubicTo(10.4, 24, 14, 22.3, 13.3, 19.2)
      ..lineTo(10, 5)
      ..cubicTo(9.5, 2.6, 10.6, 1.2, 12.1, 1)
      ..cubicTo(14.1, 4.2, 12.1, 7, 8.4, 10)
      ..cubicTo(3.2, 14.2, 4.6, 19.3, 9.9, 19.6)
      ..cubicTo(15.5, 20.1, 17.3, 14.7, 13.4, 12.8)
      ..cubicTo(10.2, 11.5, 7.6, 14.7, 10, 16.6);
    canvas.drawPath(clef, paint);
    canvas.drawCircle(
      const Offset(8.8, 22),
      1.25,
      paint..style = PaintingStyle.fill,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TrebleClefPainter oldDelegate) =>
      color != oldDelegate.color;
}
