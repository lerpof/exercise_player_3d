import 'package:flutter/foundation.dart';

/// Canonical camera framing presets for a `MuscleMap3D` viewer.
enum MuscleMapView {
  /// Front anatomical view facing the `+Z` axis.
  front,

  /// Rear anatomical view facing the `-Z` axis.
  back,
}

/// Imperative controller for a `MuscleMap3D` widget.
///
/// Allows external muscle selection, inspecting available canonical muscles
/// from the loaded `BodyAnatomy`, and triggering front/back/reset camera
/// transitions.
class MuscleMapController extends ChangeNotifier {
  /// Creates a [MuscleMapController].
  MuscleMapController({String? selectedMuscle})
      : _selectedMuscle = selectedMuscle;

  String? _selectedMuscle;
  bool _isReady = false;
  List<String> _availableMuscles = const [];
  int _cameraCommandVersion = 0;
  MuscleMapView? _pendingView;
  int _cameraResetVersion = 0;

  /// Currently selected canonical muscle name, or `null` when none is selected.
  String? get selectedMuscle => _selectedMuscle;

  /// Whether the anatomy scene has finished loading and is ready to render.
  bool get isReady => _isReady;

  /// Unmodifiable list of canonical muscle names from the loaded `BodyAnatomy`,
  /// or empty before ready.
  List<String> get availableMuscles => _availableMuscles;

  /// Internal monotonic counter incremented whenever [showFront] or [showBack]
  /// is called.
  @internal
  int get cameraCommandVersion => _cameraCommandVersion;

  /// Internal target camera preset for the latest [cameraCommandVersion].
  @internal
  MuscleMapView? get pendingView => _pendingView;

  /// Internal monotonic counter incremented whenever [resetCamera] is called.
  @internal
  int get cameraResetVersion => _cameraResetVersion;

  /// Internal state sync invoked by `MuscleMap3D`.
  @internal
  void syncFromViewer({
    required bool isReady,
    required List<String> availableMuscles,
  }) {
    final changed =
        _isReady != isReady || !listEquals(_availableMuscles, availableMuscles);
    if (!changed) return;
    _isReady = isReady;
    _availableMuscles = List<String>.unmodifiable(availableMuscles);
    notifyListeners();
  }

  /// Selects [muscleName] (or clears selection when `null`).
  ///
  /// Does nothing if [muscleName] already matches [selectedMuscle].
  void selectMuscle(String? muscleName) {
    if (_selectedMuscle == muscleName) return;
    _selectedMuscle = muscleName;
    notifyListeners();
  }

  /// Animates (or jumps under reduced motion) the camera to [MuscleMapView.front].
  void showFront() {
    _pendingView = MuscleMapView.front;
    _cameraCommandVersion++;
    notifyListeners();
  }

  /// Animates (or jumps under reduced motion) the camera to [MuscleMapView.back].
  void showBack() {
    _pendingView = MuscleMapView.back;
    _cameraCommandVersion++;
    notifyListeners();
  }

  /// Resets the orbit camera back to the default front framing.
  void resetCamera() {
    _cameraResetVersion++;
    notifyListeners();
  }
}
