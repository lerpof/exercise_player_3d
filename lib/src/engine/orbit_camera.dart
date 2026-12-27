import 'dart:math' as math;

import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:vector_math/vector_math_64.dart';

class _CameraView {
  const _CameraView({
    required this.x,
    required this.y,
    required this.z,
    required this.yaw,
    required this.pitch,
    required this.height,
    required this.width,
    this.zoom = 1.0,
  });

  factory _CameraView.fromFraming(ClipFraming f) {
    return _CameraView(
      x: f.center.x,
      y: f.center.y,
      z: f.center.z,
      yaw: math.atan2(f.from.x, f.from.z),
      pitch: math.atan2(
        f.from.y,
        math.sqrt(f.from.x * f.from.x + f.from.z * f.from.z),
      ),
      height: f.height,
      width: f.width,
    );
  }

  final double x;
  final double y;
  final double z;
  final double yaw;
  final double pitch;
  final double height;
  final double width;
  final double zoom;

  _CameraView copyWith({double? yaw, double? pitch, double? zoom}) {
    return _CameraView(
      x: x,
      y: y,
      z: z,
      yaw: yaw ?? this.yaw,
      pitch: pitch ?? this.pitch,
      height: height,
      width: width,
      zoom: zoom ?? this.zoom,
    );
  }

  _CameraView lerp(_CameraView to, double t) {
    final dyaw = math.atan2(math.sin(to.yaw - yaw), math.cos(to.yaw - yaw));
    return _CameraView(
      x: x + (to.x - x) * t,
      y: y + (to.y - y) * t,
      z: z + (to.z - z) * t,
      yaw: yaw + dyaw * t,
      pitch: pitch + (to.pitch - pitch) * t,
      height: height + (to.height - height) * t,
      width: width + (to.width - width) * t,
      zoom: zoom + (to.zoom - zoom) * t,
    );
  }
}

class _CameraMove {
  _CameraMove(this.from, this.to);

  final _CameraView from;
  final _CameraView to;
  double time = 0;
}

/// Orbit/zoom camera with clip framing, slow auto-orbit (which yields on user drag),
/// and smooth mistake-guide focus transitions.
class OrbitCamera {
  /// Half-height tangent at 1 metre distance (6° vertical FOV, telephoto framing).
  static final double slope = math.tan(math.pi / 60.0);

  _CameraView? _view;
  _CameraView? _first;
  _CameraView? _overview;
  ClipBounds? _bounds;
  _CameraMove? _move;
  bool _close = false;
  double _turning = 0;
  bool _manual = false;

  /// Unit vector from [target] toward [eye].
  final Vector3 direction = Vector3(0, 0, 1);

  /// Camera-space right unit vector.
  final Vector3 right = Vector3(1, 0, 0);

  /// Camera-space up unit vector.
  final Vector3 up = Vector3(0, 1, 0);

  /// World-space look-at target.
  final Vector3 target = Vector3.zero();

  /// World-space camera eye position.
  final Vector3 eye = Vector3(0, 0, 1);

  /// Current distance from [target] to [eye] in metres.
  double distance = 1;

  /// Whether a camera transition animation is currently in progress.
  bool get isMoving => _move != null;

  /// Whether the user has manually dragged/zoomed this exercise.
  bool get isManual => _manual;

  /// Initializes the camera from a clip's [framing] and optional [bounds].
  void show(ClipFraming framing, ClipBounds? bounds) {
    final v = _CameraView.fromFraming(framing);
    _view = v;
    _first = v;
    _overview = v;
    _bounds = bounds;
    _move = null;
    _close = false;
    _manual = false;
    _turning = 0.0;
  }

  /// Focuses on a mistake [guide] or returns to the overview framing.
  void look(
    ClipFraming? guide, {
    required bool mistake,
    required bool jump,
  }) {
    final now = _view;
    if (now == null) return;
    if (!_close) _overview = now;
    _close = mistake;
    final to = guide != null ? _CameraView.fromFraming(guide) : _overview;
    if (to == null) return;
    _transition(now, to, jump: jump);
  }

  /// Transitions the camera view to [framing], snapping immediately when [jump]
  /// is `true` while preserving the initial framing for [reset].
  void animateTo(ClipFraming framing, {bool jump = false}) {
    final now = _view;
    if (now == null) {
      show(framing, _bounds);
      return;
    }
    _close = false;
    _turning = 0.0;
    _transition(now, _CameraView.fromFraming(framing), jump: jump);
  }

  /// Resets the camera back to the initial framing of the current clip.
  void reset({bool jump = false}) {
    final first = _first;
    final now = _view;
    if (first == null || now == null) return;
    _manual = false;
    _close = false;
    _turning = 0.0;
    _transition(now, first, jump: jump);
  }

  void _transition(_CameraView from, _CameraView to, {required bool jump}) {
    if (jump) {
      _move = null;
      _view = to;
    } else {
      _move = _CameraMove(from, to);
    }
  }

  /// Stops auto-orbit until the next exercise or [reset].
  void takeControl() {
    _manual = true;
  }

  /// Applies user orbit drag deltas (in radians).
  void drag(double deltaYaw, double deltaPitch) {
    final v = _view;
    if (v == null) return;
    _move = null;
    _view = v.copyWith(
      yaw: v.yaw - deltaYaw,
      pitch: (v.pitch + deltaPitch).clamp(-1.56, 1.56),
    );
  }

  /// Applies multiplicative zoom [factor] (clamped to `[0.4, 4.0]`).
  void zoom(double factor) {
    final v = _view;
    if (v == null) return;
    _move = null;
    _view = v.copyWith(zoom: (v.zoom * factor).clamp(0.4, 4.0));
  }

  /// Advances camera transitions and slow auto-orbit by [dt] seconds.
  void tick(double dt, {required bool autoOrbit}) {
    final move = _move;
    if (move != null) {
      move.time += dt;
      final t = math.min<double>(1, move.time / 0.44);
      _view = move.from.lerp(move.to, _easeInOut(t));
      if (t >= 1.0) _move = null;
    }
    if (_move != null || !autoOrbit || _manual || _close) {
      _turning = 0;
      return;
    }
    final v = _view;
    if (v == null) return;
    // Ramps up smoothly over 0.8s to 1 full revolution per minute.
    final ramp = math.min(1, (_turning + dt * 0.5) / 0.8);
    _view = v.copyWith(yaw: v.yaw + dt * ramp * (2.0 * math.pi / 60.0));
    _turning += dt;
  }

  /// Updates [direction], [right], [up], [target], [eye], and [distance] for a
  /// viewport whose `height / width` ratio is [ratio].
  void place(double ratio) {
    final v = _view;
    if (v == null) return;

    final cosPitch = math.cos(v.pitch);
    direction.setValues(
      math.sin(v.yaw) * cosPitch,
      math.sin(v.pitch),
      math.cos(v.yaw) * cosPitch,
    );
    right.setValues(math.cos(v.yaw), 0, -math.sin(v.yaw));
    up.setFrom(direction.cross(right));
    target.setValues(v.x, v.y, v.z);

    var height = math.max(v.height, v.width * ratio);
    final bounds = _bounds;
    final first = _first;
    if (!_close && bounds != null && first != null) {
      double extent(Vector3 axis) {
        return axis.x.abs() * (bounds.max.x - bounds.min.x) +
            axis.y.abs() * (bounds.max.y - bounds.min.y) +
            axis.z.abs() * (bounds.max.z - bounds.min.z);
      }

      final sYaw = math.sin((v.yaw - first.yaw) * 0.5);
      final sPitch = math.sin((v.pitch - first.pitch) * 0.5);
      final turn = _easeInOut(
        math.min(1, 3.0 * math.sqrt(sYaw * sYaw + sPitch * sPitch)),
      );
      final cx = (bounds.min.x + bounds.max.x) * 0.5;
      final cy = (bounds.min.y + bounds.max.y) * 0.5;
      final cz = (bounds.min.z + bounds.max.z) * 0.5;
      target
        ..x = target.x + (cx - target.x) * turn
        ..y = target.y + (cy - target.y) * turn
        ..z = target.z + (cz - target.z) * turn;
      final needed = math.max(extent(right) * ratio, extent(up)) + 0.18;
      height += math.max(0, needed - height) * turn;
    }

    distance = height / (2.0 * slope * v.zoom);
    eye
      ..setFrom(target)
      ..addScaled(direction, distance);
  }

  /// Computes a world-space pick ray direction from normalized screen coordinates
  /// [ndcX] (`-1..1`, left-to-right) and [ndcY] (`-1..1`, bottom-to-top).
  Vector3 ray(double ndcX, double ndcY, double ratio) {
    return Vector3(
      right.x * ndcX * slope / ratio + up.x * ndcY * slope - direction.x,
      right.y * ndcX * slope / ratio + up.y * ndcY * slope - direction.y,
      right.z * ndcX * slope / ratio + up.z * ndcY * slope - direction.z,
    )..normalize();
  }

  /// Builds the perspective view-projection [Matrix4] for viewport ratio `height / width`.
  Matrix4 viewProjectionMatrix(double ratio) {
    final safeRatio = ratio <= 0 ? 1.0 : ratio;
    place(safeRatio);
    final fovY = 2.0 * math.atan(slope);
    final aspect = 1.0 / safeRatio; // width / height
    final near = math.max(0.1, distance - 8.0);
    final far = distance + 12.0;
    final proj = makePerspectiveMatrix(fovY, aspect, near, far);
    final view = makeViewMatrix(eye, target, up);
    return proj..multiply(view);
  }

  static double _easeInOut(double t) => t * t * (3.0 - 2.0 * t);
}
