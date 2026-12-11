import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../theme/track_colors.dart';
import 'package:fmlink_apps/fmlink_apps.dart';

class OrbitSpherePainter extends CustomPainter {
  OrbitSpherePainter(this.pose, this.colors) : super(repaint: pose);

  final ValueListenable<OrbitRotation> pose;
  final ColorScheme colors;
  final _projection = Float64List(16)
    ..[10] = 1
    ..[15] = 1;

  static const _meridianColor = Color(0xff526b80);
  static const _zeroAngle = -math.pi / 2;
  static final _semicircle = Path()
    ..addArc(const Rect.fromLTRB(-1, -1, 1, 1), 0, math.pi);
  static final _camera = const OrbitRotation(-.17, .22, .04, 1).normalized()!;

  static double outerRadius(Size size) => size.shortestSide * .47;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final outer = outerRadius(size);
    final radius = outer * .62;
    final sphere = Rect.fromCircle(center: center, radius: radius);
    final brush = Paint()..color = const Color(0xffd5e6f0);
    canvas.drawCircle(center, radius, brush);

    final rotation = pose.value;
    final (:x, :y, :z) = (_camera * rotation).basis;
    canvas.save();
    canvas.clipPath(Path()..addOval(sphere));
    brush
      ..color = _meridianColor
      ..strokeWidth = math.max(2, radius * .038)
      ..style = PaintingStyle.stroke;
    _drawMeridian(canvas, center, radius, x, z, brush);
    _drawMeridian(canvas, center, radius, x, y, brush);
    if (z.z > 0) {
      canvas.drawCircle(
        center + Offset(z.x, -z.y) * radius,
        radius * .05,
        brush
          ..style = PaintingStyle.fill
          ..color = _meridianColor.withValues(alpha: .9 * z.z),
      );
    }
    canvas.restore();

    final volts = rotation.voltages;
    final values = [volts.x, volts.y, volts.z];
    final width = outer * .090;
    for (var axis = 0; axis < values.length; axis++) {
      final color = trackColors[axis];
      final arcRadius = outer * (.76 + axis * .12);
      final track = Rect.fromCircle(center: center, radius: arcRadius);
      brush
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = width
        ..color = Color.lerp(colors.outlineVariant, color, .22)!;
      canvas.drawCircle(center, arcRadius, brush);

      // Each sign travels half a turn from noon to full scale.
      brush.color = color;
      final sweep = math.pi * values[axis] / 5000;
      if (sweep != 0) canvas.drawArc(track, _zeroAngle, sweep, false, brush);
      canvas.drawCircle(
        center - Offset(0, arcRadius),
        width * .52,
        brush..style = PaintingStyle.fill,
      );
    }
  }

  void _drawMeridian(
    Canvas canvas,
    Offset center,
    double radius,
    OrbitAxes a,
    OrbitAxes b,
    Paint brush,
  ) {
    // Project the visible half of the unit circle before applying the stroke.
    final start = math.atan2(b.z, a.z) - math.pi / 2;
    final cos = math.cos(start), sin = math.sin(start);
    final u = Offset(a.x, -a.y) * radius;
    final v = Offset(b.x, -b.y) * radius;
    final horizontal = u * cos + v * sin;
    final vertical = v * cos - u * sin;
    _projection
      ..[0] = horizontal.dx
      ..[1] = horizontal.dy
      ..[4] = vertical.dx
      ..[5] = vertical.dy
      ..[12] = center.dx
      ..[13] = center.dy;
    canvas.drawPath(_semicircle.transform(_projection), brush);
  }

  @override
  bool shouldRepaint(OrbitSpherePainter oldDelegate) =>
      oldDelegate.pose != pose || oldDelegate.colors != colors;
}

class OrbitHitWavePainter extends CustomPainter {
  OrbitHitWavePainter(
    this.progress, {
    required this.padding,
    required this.color,
    required this.reduceMotion,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final EdgeInsets padding;
  final Color color;
  final bool reduceMotion;
  final _brush = Paint()..style = PaintingStyle.stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    if (t >= 1) return;
    final outer = OrbitSpherePainter.outerRadius(padding.deflateSize(size));
    if (outer <= 0) return;
    final center = size.center(Offset.zero);
    final start = outer * 1.045 + 3;
    final reach = center.distance + 8;
    final phase = reduceMotion ? 0.0 : Curves.easeOutQuad.transform(t);
    canvas.drawCircle(
      center,
      start + (reach - start) * phase,
      _brush
        ..strokeWidth = 1.6 + .6 * phase
        ..color = color.withValues(alpha: .36 * (1 - t)),
    );
  }

  @override
  bool shouldRepaint(OrbitHitWavePainter oldDelegate) =>
      progress != oldDelegate.progress ||
      padding != oldDelegate.padding ||
      color != oldDelegate.color ||
      reduceMotion != oldDelegate.reduceMotion;
}
