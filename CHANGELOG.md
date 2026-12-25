## 0.2.0

* Headless `ExerciseThumbnailRenderer` for offscreen static pose PNG thumbnail generation with bounded concurrency (`maxConcurrent`), in-flight deduplication, and safe `dispose()`.
* Shared `SkinImageCache` bounded LRU decoded skin texture cache shared across `ExercisePlayer3D`, `ExerciseThumbnailRenderer`, and `ContactSheetRenderer` to avoid redundant decoding and native shader leaks.
* `ScenePoseHelper` extracting pure-Dart clip framing, scene assembly, and muscle paint weight parity across renderers.
* `CanvasExerciseRenderer` shader disposal fix.

## 0.1.0

* Initial release of `exercise_player_3d`:
  * Pure Dart `TTF1` binary clip, rig (with SHA-256 `rigHash` verification), equipment, and catalog parsers.
  * Pluggable `ExerciseDataSource` (`Memory`, `File`, `Asset`, and header-driven lazy `Remote` with atomic disk cache).
  * Pure Dart dual-quaternion + linear-blend skinning engine, pose interpolation, playback clock, and orbit camera.
  * Pure Flutter `Canvas.drawVertices` 3D renderer with skin texture mapping, lighting, muscle isolation, mistake highlights, and tap-to-pick muscle hit testing.
  * `ExercisePlayer3D` widget and `ExercisePlayerController`.
