import 'package:material_ui/material_ui.dart';

class PortGlow extends CustomPainter {
  const PortGlow(this.color, {this.radius});

  static const cvBlue = Color(0xff2186bf);

  final Color color;
  final double? radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final edge = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(1.25),
      Radius.circular(radius ?? size.shortestSide / 2),
    );
    canvas.drawRRect(
      edge,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = Colors.lightBlueAccent.withValues(alpha: 0.75)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawRRect(
      edge,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(PortGlow oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}
