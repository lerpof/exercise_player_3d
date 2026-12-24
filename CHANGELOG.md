## 0.1.0

* Initial release of `exercise_player_3d`:
  * Pure Dart `TTF1` binary clip, rig (with SHA-256 `rigHash` verification), equipment, and catalog parsers.
  * Pluggable `ExerciseDataSource` (`Memory`, `File`, `Asset`, and header-driven lazy `Remote` with atomic disk cache).
  * Pure Dart dual-quaternion + linear-blend skinning engine, pose interpolation, playback clock, and orbit camera.
  * Pure Flutter `Canvas.drawVertices` 3D renderer with skin texture mapping, lighting, muscle isolation, mistake highlights, and tap-to-pick muscle hit testing.
  * `ExercisePlayer3D` widget and `ExercisePlayerController`.
