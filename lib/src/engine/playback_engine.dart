import 'dart:math' as math;

import 'package:exercise_player_3d/src/engine/orbit_camera.dart';
import 'package:exercise_player_3d/src/engine/skinning_engine.dart';
import 'package:exercise_player_3d/src/models/exercise.dart';
import 'package:exercise_player_3d/src/models/exercise_clip.dart';
import 'package:exercise_player_3d/src/rendering/scene_pose_helper.dart';

class _FormTransition {
  _FormTransition(this.from, this.to);

  final Map<String, double> from;
  final String to;
  double time = 0;
}

/// Pure Dart playback clock, form cross-blending state, and camera coordinator.
class PlaybackEngine {
  /// Default weights showing only `'good'` form.
  static const Map<String, double> goodWeights = <String, double>{'good': 1.0};

  /// Camera managed alongside playback.
  final OrbitCamera camera = OrbitCamera();

  SkinningEngine? _skin;

  /// Whether playback advances automatically on [tick].
  bool playing = true;

  /// Playback speed multiplier (`1.0` = nominal clip FPS).
  double speed = 1;

  /// When `true` (e.g. reduced motion), disables auto-orbit and form cross-fades.
  bool still = false;

  Map<String, double> _weights = goodWeights;
  ExerciseMistake? _mistake;
  bool _wrong = false;
  double _clock = 0;
  _FormTransition? _transition;

  /// Active skinning engine, or `null` before [show] is called.
  SkinningEngine? get skin => _skin;

  /// Current form blend weights summing to `1.0`.
  Map<String, double> get weights => _weights;

  /// Currently selected coaching mistake, if any.
  ExerciseMistake? get mistake => _mistake;

  /// Whether the mistake's wrong form is currently shown (`false` shows good form
  /// while keeping the camera focused on the mistake guide).
  bool get wrong => _wrong;

  /// Current integer frame index in `[0, frameCount - 1]`.
  int get frame => _clock.floor();

  /// Total frame count of the loaded clip, or `0` if none.
  int get frameCount => _skin?.frames ?? 0;

  /// Movement phase start frames from `ClipHeader.steps`.
  List<List<int>> get steps => _skin?.clip.header.steps ?? const [];

  /// Whether the next frame requires redrawing (playing, blending, or camera moving).
  bool get isActive =>
      _skin != null && (playing || _transition != null || camera.isMoving);

  String get _targetForm => (_wrong ? _mistake?.id : null) ?? 'good';

  /// Binds a new [skin] clip and resets the playback clock and camera framing.
  void show(SkinningEngine skin) {
    _skin = skin;
    _clock = 0.0;
    _transition = null;
    _weights = <String, double>{_targetForm: 1.0};
    ScenePoseHelper.applyClipFraming(camera, skin.clip);
    if (_mistake != null) {
      camera.look(guide(), mistake: true, jump: true);
    }
  }

  /// Jumps immediately to [targetFrame].
  void seek(int targetFrame) {
    final maxFrame = math.max(0, (_skin?.frames ?? 1) - 1);
    _clock = targetFrame.clamp(0, maxFrame).toDouble();
  }

  /// Switches the active [mistake] and whether to show the [wrong] form.
  ///
  /// When [wrong] is `false` and [mistake] is non-null, the camera stays focused
  /// on the mistake guide while the body cross-blends smoothly back to `'good'`.
  void compare(ExerciseMistake? mistake, {required bool wrong}) {
    final moved = mistake?.id != _mistake?.id;
    _mistake = mistake;
    _wrong = mistake != null && wrong;
    if (_skin == null) return;

    final target = _targetForm;
    if (still) {
      _weights = <String, double>{target: 1.0};
      _transition = null;
    } else if (_weights[target] == 1.0 && _weights.length == 1) {
      _transition = null;
    } else {
      _transition = _FormTransition(Map<String, double>.from(_weights), target);
    }

    if (moved) {
      camera.look(guide(), mistake: mistake != null, jump: still);
    }
  }

  /// Returns the [ClipFraming] guide for the active [mistake], if available.
  ClipFraming? guide() {
    final id = _mistake?.id;
    if (id == null) return null;
    return _skin?.clip.header.guides[id];
  }

  /// Advances playback, form transitions, and camera by [dt] seconds.
  ///
  /// Returns `true` if the body pose changed and [SkinningEngine.pose] must run.
  bool tick(double dt) {
    final skin = _skin;
    if (skin == null || skin.frames <= 0) return false;

    final beforeFrame = frame;
    final transition = _transition;
    if (transition != null) {
      transition.time += dt;
      final t = _easeInOut(math.min(1, transition.time / 0.6));
      if (t >= 1.0) {
        _weights = <String, double>{transition.to: 1.0};
        _transition = null;
      } else {
        final next = <String, double>{};
        for (final entry in transition.from.entries) {
          final v = entry.value * (1.0 - t);
          if (v > 0) next[entry.key] = v;
        }
        next[transition.to] = (next[transition.to] ?? 0.0) + t;
        _weights = next;
      }
    }

    camera.tick(dt, autoOrbit: playing && !still);

    if (playing) {
      final rush = skin.rushes ? (_weights['tempo'] ?? 0.0) : 0.0;
      _clock = (_clock + dt * skin.clip.header.fps * speed * (1.0 + rush)) %
          skin.frames;
      if (_clock < 0) _clock += skin.frames;
    }

    return transition != null || beforeFrame != frame;
  }

  static double _easeInOut(double t) => t * t * (3.0 - 2.0 * t);
}
