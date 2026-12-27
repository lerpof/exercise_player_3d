## 0.4.0

* Standalone interactive 3D full-body muscle-heatmap viewer (`MuscleMap3D`, `MuscleMapController`, and `MuscleMapView`) supporting arbitrary normalized `Map<String, double>` muscle activations across male and female standing bodies, orbit/zoom gestures, Front/Back/Reset camera presets, `MediaQuery.disableAnimations`, accessible `Semantics`, and tap-to-pick canonical muscle selection.
* Pure-Dart `BodyAnatomy` model and `AnatomyParser` (`parse`, `encode`, `deriveFromFaceGroups`, `validateRigName`) for the additive `anatomy/<sex>.{json,bin}` dataset schema.
* Backward-compatible `ExerciseDataSource.loadAnatomy` and `loadMuscleMapScene` (`MuscleMapSceneAssets`) across `Asset`, `File`, `Remote`, and `Memory` data sources with automatic greedy set-cover clip-derivation fallback when `anatomy/` assets are absent and path-traversal hardening.
* Dataset CLI `build-anatomy` command and `fetch --anatomy` support for offline generation and bundling of anatomy maps.
* Example app **Muscle Map** tab with workout presets (`Full Body`, `Push`, `Pull`, `Legs`, `Clear`), interactive selected-muscle intensity slider, Front/Back/Reset camera controls, and bundled offline 22-muscle anatomy assets.

## 0.3.0

* Example app lazy 3D exercise preview thumbnails in `ExerciseBrowser` and compact mobile selector powered by `ExerciseThumbnailRenderer` with a bounded in-memory LRU cache (`ExerciseThumbnailCache` in the example app).
* README and `pub.dev` visual showcase screenshots and animated demo GIF.

## 0.2.0

* Headless `ExerciseThumbnailRenderer` for offscreen static pose PNG thumbnail generation with bounded concurrency (`maxConcurrent`), in-flight deduplication, and safe `dispose()`.
* Shared `SkinImageCache` bounded LRU decoded skin texture cache shared across `ExercisePlayer3D`, `ExerciseThumbnailRenderer`, and `ContactSheetRenderer` to avoid redundant decoding and native shader leaks.
* `ScenePoseHelper` extracting pure-Dart clip framing and muscle paint weight parity across renderers.
* `CanvasExerciseRenderer` shader disposal fix.

## 0.1.0

* Initial release of `exercise_player_3d`:
  * Pure Dart `TTF1` binary clip, rig (with SHA-256 `rigHash` verification), equipment, and catalog parsers.
  * Pluggable `ExerciseDataSource` (`Memory`, `File`, `Asset`, and header-driven lazy `Remote` with atomic disk cache).
  * Pure Dart dual-quaternion + linear-blend skinning engine, pose interpolation, playback clock, and orbit camera.
  * Pure Flutter `Canvas.drawVertices` 3D renderer with skin texture mapping, lighting, muscle isolation, mistake highlights, and tap-to-pick muscle hit testing.
  * `ExercisePlayer3D` widget and `ExercisePlayerController`.
