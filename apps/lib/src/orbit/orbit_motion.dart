import 'dart:math' as math;

enum OrbitLandscape {
  left(1),
  right(-1);

  const OrbitLandscape(this._quarterTurn);
  final int _quarterTurn;

  // Screen +X points right, +Y up, +Z out. On landscapeLeft the
  // portrait +Y (camera end) points right.
  OrbitRotation get screenToDevice =>
      OrbitRotation(0, 0, _quarterTurn * math.sqrt1_2, math.sqrt1_2);
}

typedef OrbitAxes = ({double x, double y, double z});
typedef OrbitVoltages = ({int x, int y, int z});

const orbitZeroVolts = (x: 0, y: 0, z: 0);

class OrbitRotation {
  const OrbitRotation(this.x, this.y, this.z, this.w);

  static const identity = OrbitRotation(0, 0, 0, 1);
  final double x, y, z, w;

  OrbitRotation get inverse => OrbitRotation(-x, -y, -z, w);

  OrbitRotation? normalized() {
    final length = math.sqrt(x * x + y * y + z * z + w * w);
    if (!length.isFinite || length < 1e-9) return null;
    return OrbitRotation(x / length, y / length, z / length, w / length);
  }

  OrbitRotation operator *(OrbitRotation other) => OrbitRotation(
    w * other.x + x * other.w + y * other.z - z * other.y,
    w * other.y - x * other.z + y * other.w + z * other.x,
    w * other.z + x * other.y - y * other.x + z * other.w,
    w * other.w - x * other.x - y * other.y - z * other.z,
  );

  ({OrbitAxes x, OrbitAxes y, OrbitAxes z}) get basis {
    final xx = 2 * x * x, yy = 2 * y * y, zz = 2 * z * z;
    final xy = 2 * x * y, xz = 2 * x * z, yz = 2 * y * z;
    final wx = 2 * w * x, wy = 2 * w * y, wz = 2 * w * z;
    return (
      x: (x: 1 - yy - zz, y: xy + wz, z: xz - wy),
      y: (x: xy - wz, y: 1 - xx - zz, z: yz + wx),
      z: (x: xz + wy, y: yz - wx, z: 1 - xx - yy),
    );
  }

  bool samePose(OrbitRotation other) =>
      (x - other.x).abs() < 1e-9 &&
      (y - other.y).abs() < 1e-9 &&
      (z - other.z).abs() < 1e-9 &&
      (w - other.w).abs() < 1e-9;

  OrbitRotation smoothTo(OrbitRotation next, double fraction) {
    final dot = x * next.x + y * next.y + z * next.z + w * next.w;
    // q and -q encode the same pose. Interpolate on the shorter arc.
    final sign = dot < 0 ? -1 : 1;
    final old = 1 - fraction;
    final target = fraction * sign;
    return OrbitRotation(
      x * old + next.x * target,
      y * old + next.y * target,
      z * old + next.z * target,
      w * old + next.w * target,
    ).normalized()!;
  }

  OrbitVoltages get voltages {
    // The skew part of the rotation matrix is axis * sin(angle).
    // Each axis reaches full scale at 90° in isolation and folds smoothly
    // past it. This stays continuous at Euler wraps and at 180°.
    return (
      x: _millivolts(2 * w * x),
      y: _millivolts(2 * w * y),
      z: _millivolts(2 * w * z),
    );
  }

  static int _millivolts(double value) => (5000 * value.clamp(-1, 1)).round();
}

class OrbitSample {
  const OrbitSample(this.deviceToWorld, this.seconds, this.landscape);

  final OrbitRotation deviceToWorld;
  final double seconds;
  final OrbitLandscape landscape;
}

class OrbitAttitude {
  OrbitRotation? _current, _reference;
  OrbitLandscape? _landscape;
  double? _seconds;
  OrbitRotation rotation = OrbitRotation.identity;

  bool update(OrbitSample sample) {
    final device = sample.deviceToWorld.normalized();
    final time = sample.seconds;
    final previous = _seconds;
    if (device == null ||
        !time.isFinite ||
        (previous != null && time <= previous)) {
      return false;
    }
    final screenToDevice = sample.landscape.screenToDevice;
    _current = device * screenToDevice;
    _seconds = time;
    if (_landscape != sample.landscape || _reference == null) {
      // A UIKit landscape flip changes both screen axes. Start a fresh
      // reference so the 180° interface transition never becomes a CV step.
      _landscape = sample.landscape;
      recenter();
    } else {
      final relative = _reference!.inverse * _current!;
      final alpha = 1 - math.exp(-(time - previous!) / 0.035);
      rotation = rotation.smoothTo(relative, alpha);
    }
    return true;
  }

  void recenter() {
    _reference = _current;
    rotation = OrbitRotation.identity;
  }

  void reset() {
    _seconds = null;
    _current = null;
    recenter();
  }
}
