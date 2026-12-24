import 'package:exercise_player_3d/src/models/exercise.dart';
import 'package:flutter/foundation.dart';

/// Imperative controller for an `ExercisePlayer3D` widget.
///
/// Allows external playback controls, scrubbing, mistake comparison toggles,
/// muscle isolation, and camera reset.
class ExercisePlayerController extends ChangeNotifier {
  /// Creates an [ExercisePlayerController].
  ExercisePlayerController({
    bool playing = true,
    double speed = 1,
    int selectedMuscle = 0,
    ExerciseMistake? mistake,
    bool wrong = false,
  })  : _isPlaying = playing,
        _speed = speed,
        _selectedMuscle = selectedMuscle,
        _mistake = mistake,
        _wrong = wrong;

  bool _isPlaying;
  double _speed;
  int _frame = 0;
  int _frameCount = 0;
  List<List<int>> _steps = const [];
  bool _isReady = false;
  int _selectedMuscle;
  ExerciseMistake? _mistake;
  bool _wrong;
  int? _pendingSeekFrame;
  int _cameraResetVersion = 0;

  /// Whether playback is currently running.
  bool get isPlaying => _isPlaying;

  /// Current playback speed multiplier (`1.0` = nominal clip FPS).
  double get speed => _speed;

  /// Current frame index (`0 .. frameCount - 1`).
  int get frame => _frame;

  /// Total number of frames in the loaded clip, or `0` before ready.
  int get frameCount => _frameCount;

  /// Movement phase start frames from `ClipHeader.steps`.
  List<List<int>> get steps => _steps;

  /// Whether a clip scene has finished loading and is ready to render.
  bool get isReady => _isReady;

  /// Selected muscle group index (`0` = all muscles, `1..N` = isolated muscle).
  int get selectedMuscle => _selectedMuscle;

  /// Active coaching mistake, if any.
  ExerciseMistake? get mistake => _mistake;

  /// Whether the mistake's wrong form is shown (`false` shows good form at the mistake guide).
  bool get wrong => _wrong;

  /// Internal pending seek request consumed by the mounted player widget.
  @internal
  int? consumePendingSeek() {
    final target = _pendingSeekFrame;
    _pendingSeekFrame = null;
    return target;
  }

  /// Internal monotonic counter incremented whenever [resetCamera] is called.
  @internal
  int get cameraResetVersion => _cameraResetVersion;

  /// Internal state sync invoked by `ExercisePlayer3D`.
  @internal
  void syncFromPlayer({
    required bool isReady,
    required int frame,
    required int frameCount,
    required List<List<int>> steps,
  }) {
    final changed = _isReady != isReady ||
        _frame != frame ||
        _frameCount != frameCount ||
        !identical(_steps, steps);
    _isReady = isReady;
    _frame = frame;
    _frameCount = frameCount;
    _steps = steps;
    if (changed) notifyListeners();
  }

  /// Starts or resumes playback.
  void play() {
    if (_isPlaying) return;
    _isPlaying = true;
    notifyListeners();
  }

  /// Pauses playback at the current frame.
  void pause() {
    if (!_isPlaying) return;
    _isPlaying = false;
    notifyListeners();
  }

  /// Toggles between playing and paused.
  void togglePlay() => _isPlaying ? pause() : play();

  /// Seeks immediately to [targetFrame].
  void seek(int targetFrame) {
    _pendingSeekFrame = targetFrame;
    _frame = targetFrame;
    notifyListeners();
  }

  /// Sets the playback speed multiplier.
  void setSpeed(double newSpeed) {
    if (_speed == newSpeed) return;
    _speed = newSpeed;
    notifyListeners();
  }

  /// Selects a [mistake] for comparison and whether to display the [wrong] form.
  void setMistake(ExerciseMistake? mistake, {bool wrong = true}) {
    final effectiveWrong = mistake != null && wrong;
    if (_mistake == mistake && _wrong == effectiveWrong) return;
    _mistake = mistake;
    _wrong = effectiveWrong;
    notifyListeners();
  }

  /// Isolates a muscle group (`1..N`) or shows all muscles (`0`).
  void selectMuscle(int muscleIndex) {
    if (_selectedMuscle == muscleIndex) return;
    _selectedMuscle = muscleIndex;
    notifyListeners();
  }

  /// Smoothly resets the orbit camera back to the exercise's default framing.
  void resetCamera() {
    _cameraResetVersion++;
    notifyListeners();
  }
}
