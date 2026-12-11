import 'dart:collection';
import 'dart:math' as math;

import '../pitch.dart';

typedef LifeBoard = List<int>;

const lifeSize = 64;
final lifeGlider = List<int>.unmodifiable(
  List.generate(
    lifeSize,
    (row) => switch (row) {
      28 => 1 << 7,
      29 => 1 << 8,
      30 => 7 << 6,
      _ => 0,
    },
  ),
);
typedef LifeCell = ({int row, int column});

enum LifeScale {
  equalTemperament('12-TET', 12),
  fiveTet('5-TET', 5),
  sevenTet('7-TET', 7),
  minor('Minor', 0, minorDegrees),
  major('Major', 0, majorDegrees),
  dorian('Dorian', 0, dorianDegrees),
  custom('Custom…', 0);

  const LifeScale(this.label, this._divisions, [this._degrees = const []]);

  final String label;
  final int _divisions;
  final List<int> _degrees;
}

typedef LifePitch = ({int mv, String name, bool isBlack, int cents});

class LifeTuning {
  LifeTuning({
    this.scale = LifeScale.equalTemperament,
    this.lower = 0,
    this.upper = 12,
    this.customDegrees = 0xAB5,
  });

  static const _minNote = -60, _maxNote = 60, _minSpan = 6, _maxSpan = 60;

  final LifeScale scale;
  final int lower, upper, customDegrees;
  late final _rows = _mapRows();

  static String nameOf(int note, {bool showOctave = true}) =>
      pitchName(note, showOctave: showOctave);

  LifeTuning withScale(LifeScale value, {int? degrees}) => LifeTuning(
    scale: value,
    lower: lower,
    upper: upper,
    customDegrees: degrees ?? customDegrees,
  );

  LifeTuning withBound({required bool high, required int note}) => LifeTuning(
    scale: scale,
    lower: high
        ? lower
        : note.clamp(math.max(_minNote, upper - _maxSpan), upper - _minSpan),
    upper: high
        ? note.clamp(lower + _minSpan, math.min(_maxNote, lower + _maxSpan))
        : upper,
    customDegrees: customDegrees,
  );

  LifePitch atRow(int row) => _rows[row];

  static int pitchMillivolts(num semitones) => semitonesToMillivolts(semitones);

  static List<num> scaleDegrees(LifeScale scale, {int customDegrees = 0xAB5}) =>
      switch (scale) {
        LifeScale.custom => <int>[
          0,
          for (var degree = 1; degree < 12; degree++)
            if ((customDegrees & (1 << degree)) != 0) degree,
        ],
        _ when scale._divisions != 0 => [
          for (var degree = 0; degree < scale._divisions; degree++)
            degree * 12 / scale._divisions,
        ],
        _ => scale._degrees,
      };
  List<LifePitch> _mapRows() {
    final degrees = scaleDegrees(scale, customDegrees: customDegrees);
    final pitches = <({num offset, LifePitch pitch})>[];
    for (var octave = 0; octave * 12 <= upper - lower; octave++) {
      for (var degree = 0; degree < degrees.length; degree++) {
        final offset = octave * 12 + degrees[degree];
        if (offset > upper - lower) break;
        final note = lower + offset;
        final semitone = note.round();
        pitches.add((
          offset: offset,
          pitch: (
            mv: pitchMillivolts(note),
            name: nameOf(
              semitone,
              showOctave: degree == 0 || semitone % 12 == 0,
            ),
            isBlack: pitchName(semitone, showOctave: false).contains('#'),
            cents: ((note - semitone) * 100).round(),
          ),
        ));
      }
    }
    var key = pitches.length - 1;
    return List.generate(lifeSize, (row) {
      final target = (lifeSize - 1 - row) * (upper - lower) / (lifeSize - 1);
      while (key > 0 &&
          (target - pitches[key - 1].offset).abs() <=
              (target - pitches[key].offset).abs()) {
        key--;
      }
      return pitches[key].pitch;
    });
  }
}

enum LifeBrush {
  cell('Cell', [1]),
  glider('Glider', [2, 4, 7]),
  block('Block', [3, 3]),
  blinker('Blinker', [7]),
  spaceship('Spaceship', [18, 1, 17, 15]),
  eraser('Eraser', [1]);

  const LifeBrush(this.label, this._rows);

  final String label;
  final List<int> _rows;

  void stroke(LifeBoard board, LifeCell from, LifeCell to) {
    final width = _rows.reduce(math.max).bitLength;
    var x = from.column, y = from.row;
    final dx = (to.column - x).abs(), dy = -(to.row - y).abs();
    final sx = x < to.column ? 1 : -1, sy = y < to.row ? 1 : -1;
    var error = dx + dy;
    while (true) {
      final left = x - width ~/ 2;
      final top = y - _rows.length ~/ 2;
      for (var i = 0; i < _rows.length; i++) {
        final row = top + i;
        if (row < 0 || row >= lifeSize) continue;
        final bits = left < 0 ? _rows[i] >>> -left : _rows[i] << left;
        board[row] = this == eraser ? board[row] & ~bits : board[row] | bits;
      }
      if (x == to.column && y == to.row) return;
      final doubled = error * 2;
      if (doubled >= dy) {
        error += dy;
        x += sx;
      }
      if (doubled <= dx) {
        error += dx;
        y += sy;
      }
    }
  }
}

bool lifeCell(LifeBoard board, int row, int column) =>
    (board[row] & (1 << column)) != 0;

int _left(int row) => (row << 1) | (row >>> 63);
int _right(int row) => (row >>> 1) | (row << 63);

LifeBoard evolveLife(LifeBoard board) {
  var changed = false;
  final next = List.generate(lifeSize, (row) {
    final above = board[(row - 1) % lifeSize];
    final current = board[row];
    final below = board[(row + 1) % lifeSize];
    var ones = 0, twos = 0, fours = 0;
    // Count neighbors for all 64 columns in parallel using three bit planes.
    for (final neighbors in [
      _left(above),
      above,
      _right(above),
      _left(current),
      _right(current),
      _left(below),
      below,
      _right(below),
    ]) {
      final carry = ones & neighbors;
      fours ^= twos & carry;
      twos ^= carry;
      ones ^= neighbors;
    }
    final result = ~fours & twos & (ones | current);
    changed |= result != current;
    return result;
  });
  return changed ? next : board;
}

class LifeEvolution {
  LifeEvolution(this._latest, int start)
    : _visible = _latest,
      _generationAt = start,
      _through = start - 1;

  LifeBoard _latest;
  bool _stable = false;
  LifeBoard _visible;
  int _generationAt, _through;
  int? _interval;
  final _pending = Queue<({int at, LifeBoard board})>();

  void _evolveAt(int at) {
    if (!_stable) {
      final next = evolveLife(_latest);
      _stable = identical(next, _latest);
      _latest = next;
    }
    _pending.add((at: at, board: _latest));
  }

  LifeBoard advance(int until, int interval) {
    if (until <= _through) {
      var board = _visible;
      for (final entry in _pending) {
        if (entry.at > until) break;
        board = entry.board;
      }
      return board;
    }
    if (_interval == 0) _generationAt = _through;
    _interval = interval;
    if (interval != 0) {
      var next = math.max(_generationAt + interval, _through + 1);
      while (next <= until) {
        _generationAt = next;
        next += interval;
        _evolveAt(_generationAt);
      }
    }
    _through = until;
    return _latest;
  }

  bool editAt(int now, LifeBoard Function(LifeBoard) edit) {
    final visible = visibleAt(now);
    final replacement = edit(visible);
    if (identical(replacement, visible)) return false;
    _stable = false;
    _visible = _latest = replacement;
    // Keep the generation times and rebuild their boards from the visible edit.
    for (var remaining = _pending.length; remaining > 0; remaining--) {
      _evolveAt(_pending.removeFirst().at);
    }
    return true;
  }

  LifeBoard visibleAt(int now) {
    final interval = _interval;
    if (interval != null && now > _through) advance(now, interval);
    while (_pending.isNotEmpty && _pending.first.at <= now) {
      _visible = _pending.removeFirst().board;
    }
    return _visible;
  }
}

class LifeStep {
  LifeStep(
    this.column,
    LifeBoard board,
    LifeStep? previous,
    LifeTuning tuning,
    math.Random random,
  ) : rows = _chooseRows(board, column, tuning, random),
      _pitch = List<int>.of(previous?._pitch ?? const [0, 0, 0, 0]) {
    for (var voice = 0; voice < rows.length; voice++) {
      _pitch[voice] = tuning.atRow(rows[voice]).mv;
    }
  }

  static List<int> _chooseRows(
    LifeBoard board,
    int column,
    LifeTuning tuning,
    math.Random random,
  ) {
    final rows = [
      for (var row = 0; row < lifeSize; row++)
        if (lifeCell(board, row, column)) row,
    ];
    if (rows.length <= 4) return rows;

    final pitches = <int, List<int>>{};
    for (final row in rows) {
      (pitches[tuning.atRow(row).mv] ??= []).add(row);
    }
    final groups = pitches.length >= 4 ? pitches.values.toList() : null;
    final size = groups?.length ?? rows.length;
    // Draw once in each pitch band while keeping CV order high to low.
    return List.generate(4, (voice) {
      final start = voice * size ~/ 4;
      final end = (voice + 1) * size ~/ 4;
      final picked = start + random.nextInt(end - start);
      if (groups == null) return rows[picked];
      final matching = groups[picked];
      return matching[random.nextInt(matching.length)];
    });
  }

  final int column;
  final List<int> rows;
  final List<int> _pitch;

  List<int> get activePitches => _pitch.sublist(0, rows.length);

  List<int> frame({required bool gate}) => [
    for (var voice = 0; voice < 4; voice++) ...[
      _pitch[voice],
      gate && voice < rows.length ? 5000 : 0,
    ],
  ];
}
