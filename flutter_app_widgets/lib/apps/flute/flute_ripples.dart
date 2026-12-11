import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

class FluteRippleTrain extends ChangeNotifier {
  static const lifetime = 2.7;
  final _ripples = <({double time, double strength})>[];
  double _time = 0, _strength = 0, _pulse = 0;

  bool get active => _strength > 0 || _ripples.isNotEmpty;
  Iterable<({double progress, double strength})> get rings => _ripples.map(
    (ripple) =>
        (progress: (_time - ripple.time) / lifetime, strength: ripple.strength),
  );

  void breathe(double strength) {
    final starting = _strength == 0 && strength > 0;
    _strength = strength;
    if (starting) {
      _ripples.add((time: _time, strength: strength));
      _pulse = 0;
      notifyListeners();
    }
  }

  void advance(double seconds) {
    _time += seconds;
    _ripples.removeWhere((ripple) => _time - ripple.time >= lifetime);
    if (_strength > 0) {
      _pulse += seconds / lerpDouble(.44, .12, _strength)!;
      if (_pulse >= 1) {
        _ripples.add((time: _time, strength: _strength));
        _pulse %= 1;
      }
    }
    notifyListeners();
  }

  void clear() {
    _ripples.clear();
    _time = _strength = _pulse = 0;
    notifyListeners();
  }
}

class FluteRipples extends StatefulWidget {
  const FluteRipples({super.key, required this.breath, required this.reset});

  final ValueListenable<double> breath;
  final int reset;

  @override
  State<FluteRipples> createState() => _FluteRipplesState();
}

class _FluteRipplesState extends State<FluteRipples>
    with SingleTickerProviderStateMixin {
  final _train = FluteRippleTrain();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  bool _reduceAnimations = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      _train.advance((elapsed - _lastTick).inMicroseconds / 1000000);
      _lastTick = elapsed;
      if (!_train.active) _ticker.stop();
    });
    widget.breath.addListener(_readBreath);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduceAnimations != reduced) {
      _reduceAnimations = reduced;
      _ticker.stop();
      _train.clear();
    }
    _readBreath();
  }

  @override
  void didUpdateWidget(FluteRipples oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.breath != oldWidget.breath) {
      oldWidget.breath.removeListener(_readBreath);
      widget.breath.addListener(_readBreath);
    }
    if (widget.reset != oldWidget.reset) {
      _ticker.stop();
      _train.clear();
    }
    _readBreath();
  }

  void _readBreath() {
    if (_reduceAnimations) return;
    _train.breathe(widget.breath.value);
    if (_train.active && !_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    }
  }

  @override
  void dispose() {
    widget.breath.removeListener(_readBreath);
    _ticker.dispose();
    _train.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _RipplePainter(_train, _reduceAnimations ? widget.breath : null),
  );
}

class _RipplePainter extends CustomPainter {
  _RipplePainter(this.train, this.staticBreath)
    : super(repaint: staticBreath ?? train);

  final FluteRippleTrain train;
  final ValueListenable<double>? staticBreath;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = Offset(0, size.height / 2);
    final reach = (size.topRight(Offset.zero) - center).distance;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5;

    void draw(double radius, double strength, double opacity) {
      final gray = (lerpDouble(171, 98, strength)!).round();
      paint.color = Color.fromRGBO(gray, gray, gray, opacity);
      canvas.drawCircle(center, radius, paint);
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final level = staticBreath?.value;
    if (level != null) {
      if (level > 0) {
        for (var i = 1; i <= 1 + (level * 3).floor(); i++) {
          draw(i * 20, level, .84);
        }
      }
    } else {
      for (final ring in train.rings) {
        final opacity = ((1 - ring.progress) / .3).clamp(0.0, 1.0) * .84;
        draw(ring.progress * reach, ring.strength, opacity);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RipplePainter oldDelegate) =>
      train != oldDelegate.train || staticBreath != oldDelegate.staticBreath;
}
