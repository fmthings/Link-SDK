import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:fmlink_apps/fmlink_apps.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/track_colors.dart';
import 'life_piano.dart';

class LifeGrid extends StatefulWidget {
  const LifeGrid({
    super.key,
    required this.player,
    required this.brush,
    this.onPaint,
    this.onTune,
  });

  final VoidCallback? onPaint, onTune;

  final LifePlayer player;
  final LifeBrush brush;

  @override
  State<LifeGrid> createState() => _LifeGridState();
}

class _LifeGridState extends State<LifeGrid>
    with SingleTickerProviderStateMixin {
  final _levels = Float32List(lifeSize * lifeSize);
  final _cellRepaint = ValueNotifier<int>(0);
  final _cursor = ValueNotifier<LifeCursor?>(null);
  final _pitches = ValueNotifier<List<int>>(const []);
  final _transform = TransformationController();
  final _visible = <int>{};
  final _transitioning = <int>{};
  LifeBoard? _board;
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  bool _reduceMotion = false;
  final _pointers = <int>{};
  int? _drawingPointer;
  ({Offset local, Offset global})? _strokeStart;
  LifeCell? _lastCell;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _update(1, 1);
    widget.player.addListener(_wake);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _wake();
  }

  void _wake() {
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final ms = (elapsed - _last).inMicroseconds / 1000;
    _last = elapsed;
    final enter = _reduceMotion ? 1.0 : 1 - math.exp(-ms / 32);
    final leave = _reduceMotion ? 1.0 : 1 - math.exp(-ms / 58);
    final moving = _update(enter, leave);
    if (!moving && widget.player.state != LifePlayback.playing) {
      _ticker.stop();
    }
  }

  bool _update(double enter, double leave) {
    final player = widget.player;
    final board = player.board;
    final cursor = player.cursor;
    if (!identical(cursor?.step, _cursor.value?.step)) {
      final pitches = cursor?.step.activePitches ?? const <int>[];
      if (!listEquals(pitches, _pitches.value)) _pitches.value = pitches;
    }
    _cursor.value = cursor;
    if (!identical(_board, board)) {
      for (var row = 0; row < lifeSize; row++) {
        var changes = (_board?[row] ?? 0) ^ board[row];
        while (changes != 0) {
          final bit = changes & -changes;
          // Count the bits below the changed cell, including for column 63.
          _transitioning.add(row * lifeSize + (bit - 1).bitLength);
          changes ^= bit;
        }
      }
      _board = board;
    }
    if (_transitioning.isNotEmpty) {
      _transitioning.removeWhere((index) {
        final alive = lifeCell(board, index ~/ lifeSize, index % lifeSize);
        final target = alive ? 1.0 : 0.0;
        final level = _levels[index];
        final next = level + (target - level) * (alive ? enter : leave);
        final settled = (target - next).abs() <= .012;
        _levels[index] = settled ? target : next;
        if (level == 0 && _levels[index] > 0) _visible.add(index);
        if (!alive && settled) _visible.remove(index);
        return settled;
      });
      _cellRepaint.value++;
    }
    return _transitioning.isNotEmpty;
  }

  @override
  void dispose() {
    widget.player.removeListener(_wake);
    _ticker.dispose();
    _cellRepaint.dispose();
    _cursor.dispose();
    _pitches.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _paintAt(Offset position, Size size) {
    int cellAt(double offset, double extent) =>
        (offset * lifeSize / extent).floor().clamp(0, lifeSize - 1);
    final cell = (
      row: cellAt(position.dy, size.height),
      column: cellAt(position.dx, size.width),
    );
    if (cell == _lastCell) return;
    widget.player.paint(widget.brush, _lastCell ?? cell, cell);
    _lastCell = cell;
    widget.onPaint?.call();
  }

  void _beginStroke(PointerDownEvent event, Size size) {
    if (event.buttons != kPrimaryButton ||
        (event.kind != PointerDeviceKind.mouse &&
            event.kind != PointerDeviceKind.touch &&
            event.kind != PointerDeviceKind.stylus)) {
      return;
    }
    _pointers.add(event.pointer);
    if (_pointers.length > 1) {
      if (_drawingPointer != null) _endStroke();
      return;
    }
    setState(() => _drawingPointer = event.pointer);
    if (event.kind == PointerDeviceKind.mouse) {
      _paintAt(event.localPosition, size);
    } else {
      // Let a second finger join a pinch before committing the first dab.
      _strokeStart = (local: event.localPosition, global: event.position);
    }
  }

  void _moveStroke(PointerMoveEvent event, Size size) {
    if (event.pointer != _drawingPointer) return;
    if (_strokeStart case final start?) {
      if ((event.position - start.global).distance < kTouchSlop) return;
      _strokeStart = null;
      _paintAt(start.local, size);
    }
    _paintAt(event.localPosition, size);
  }

  void _finishStroke(PointerEvent event, Size size) {
    _pointers.remove(event.pointer);
    if (event.pointer != _drawingPointer) return;
    if (event is PointerUpEvent) _paintAt(event.localPosition, size);
    _endStroke();
  }

  void _endStroke() {
    _strokeStart = null;
    _lastCell = null;
    setState(() => _drawingPointer = null);
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final viewport = LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final board = Semantics(
          label: '64 by 64 Life board',
          child: Stack(
            fit: StackFit.expand,
            children: [
              for (final painter in [
                const _GridPainter(),
                _CellPainter(_levels, _visible, _cellRepaint),
                _CursorPainter(_cursor),
              ])
                RepaintBoundary(child: CustomPaint(painter: painter)),
            ],
          ),
        );
        return InteractiveViewer(
          transformationController: _transform,
          maxScale: 8,
          panEnabled: _drawingPointer == null,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) => _beginStroke(event, size),
            onPointerMove: (event) => _moveStroke(event, size),
            onPointerUp: (event) => _finishStroke(event, size),
            onPointerCancel: (event) => _finishStroke(event, size),
            child: board,
          ),
        );
      },
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: viewport),
        const SizedBox(width: 6),
        LifePiano(
          tuning: player.tuning,
          onTuningChanged: (tuning) {
            setState(() => player.tuning = tuning);
            widget.onTune?.call();
          },
          pitches: _pitches,
          transform: _transform,
          voiceColors: trackColors,
        ),
      ],
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cellWidth = size.width / lifeSize;
    final cellHeight = size.height / lifeSize;
    const grid = Color(0xffc1cad3);
    final paint = Paint()..color = const Color(0xffe4e8ec);
    canvas.drawRect(Offset.zero & size, paint);
    paint.strokeWidth = .5;
    final minor = grid.withValues(alpha: .33);
    for (var index = 0; index <= lifeSize; index++) {
      final x = index * cellWidth, y = index * cellHeight;
      paint.color = index % 8 == 0 ? grid : minor;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter oldDelegate) => false;
}

class _CellPainter extends CustomPainter {
  _CellPainter(this.levels, this.visible, Listenable repaint)
    : super(repaint: repaint);

  final Float32List levels;
  final Set<int> visible;

  @override
  void paint(Canvas canvas, Size size) {
    final cellWidth = size.width / lifeSize;
    final cellHeight = size.height / lifeSize;
    final paint = Paint();
    const live = Color(0xff929ba5);
    for (final index in visible) {
      final level = levels[index];
      final scale = .28 + .63 * level;
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(
            (index % lifeSize + .5) * cellWidth,
            (index ~/ lifeSize + .5) * cellHeight,
          ),
          width: scale * cellWidth,
          height: scale * cellHeight,
        ),
        paint..color = live.withValues(alpha: level),
      );
    }
  }

  @override
  bool shouldRepaint(_CellPainter oldDelegate) => false;
}

class _CursorPainter extends CustomPainter {
  _CursorPainter(this.cursor) : super(repaint: cursor);

  final ValueListenable<LifeCursor?> cursor;

  @override
  void paint(Canvas canvas, Size size) {
    final current = cursor.value;
    if (current == null) return;
    final cellWidth = size.width / lifeSize;
    final cellHeight = size.height / lifeSize;
    final x = current.column * cellWidth;
    final paint = Paint()..color = const Color(0x4d38628d);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Rect.fromLTWH(x, 0, cellWidth, size.height), paint);
    if (x + cellWidth > size.width) {
      canvas.drawRect(
        Rect.fromLTWH(x - size.width, 0, cellWidth, size.height),
        paint,
      );
    }
    final step = current.step;
    for (var voice = 0; voice < step.rows.length; voice++) {
      canvas.drawRect(
        Rect.fromLTWH(
          step.column * cellWidth,
          step.rows[voice] * cellHeight,
          cellWidth,
          cellHeight,
        ),
        paint..color = trackColors[voice],
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CursorPainter oldDelegate) => false;
}
