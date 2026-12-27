# exercise_player_3d

[![CI](https://github.com/lerpof/exercise_player_3d/actions/workflows/ci.yml/badge.svg)](https://github.com/lerpof/exercise_player_3d/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

[**Live Web Demo**](https://lerpof.github.io/exercise_player_3d/)

An open-source, **pure Dart/Flutter** 3D animated exercise player package (no native Swift/Kotlin PlatformViews, no third-party native 3D SDKs) that renders exercises stored in the open-source `TTF1` binary format.

Works across **iOS, Android, macOS, Windows, Linux, and Web**.

![3D exercise player animated demo](doc/screenshots/demo.gif)

| Desktop Example (Soft Blue) | Muscle Isolation (Slate Dark) |
| :---: | :---: |
| ![Desktop example app with 3D barbell bench press and live exercise thumbnails](doc/screenshots/example-desktop.png) | ![Example app with dumbbell curl and biceps muscle isolation in Slate Dark theme](doc/screenshots/example-showcase.png) |

## Features

- **Pure Dart `TTF1` format & data layer:**
  - Little-endian `TTF1` binary clip parser (magic bytes, payload offset, padded JSON header, zero-copy typed array views).
  - Shared rig `.json`/`.bin` parser with SHA-256 `rigHash` integrity verification.
  - Shared equipment `.json`/`.bin` and `catalog.json` parsers.
  - Pluggable `ExerciseDataSource`:
    - `MemoryExerciseDataSource` (tests & custom loaders)
    - `FileExerciseDataSource` (local directory layout)
    - `AssetExerciseDataSource` (bundled Flutter assets)
    - `RemoteExerciseDataSource` (lazy HTTP/CDN fetcher with header-driven downloads, atomic disk cache, and custom async `ExerciseUrlResolver` for Firebase Storage, S3, signed URLs, etc.)
- **Pure Dart 3D simulation & skinning engine:**
  - Keyframe interpolation across `depth`, `timings`, `offsets`, `offsetsRamp`, and `overheadSwitch`.
  - Dual-quaternion skinning (DQS) for limbs/hands + linear-blend skinning (LBS) for the rest of the body, plus smooth vertex normal recomputation.
  - Stationary and moving equipment (`prop`, `propJoints`, `stationary`, `pieces`, `rigid`, procedural `parts`), floor shadows, and optional water plane.
  - Playback clock, smooth form cross-blending between good form and coaching mistakes, orbit/zoom camera, auto-orbit that yields on user drag, and mistake guide camera focus.
- **Pure Flutter renderer & widget API:**
  - `Canvas.drawVertices` + `ImageShader` grayscale skin modulation + 3-lamp studio lighting + O(N) band-interleaved depth sorting with per-run vertex compaction behind an internal `ExerciseRenderer` interface.
  - Muscle-group highlighting/isolation, geodesic mistake-region highlights, and ray-triangle tap-to-pick muscle hit testing.
  - `ExercisePlayer3D` widget & `ExercisePlayerController`, respecting `MediaQuery.disableAnimations`.
  - `MuscleMap3D` widget & `MuscleMapController` for standalone full-body workout muscle heatmaps and interactive muscle selection.

## Quick Start

```dart
import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:flutter/material.dart';

final dataSource = RemoteExerciseDataSource.baseUrl(
  Uri.parse('https://your-cdn.example.com/exercises/'),
  // Optional on mobile/desktop: pass a local Directory for atomic on-disk caching.
  // Omit or pass null on Flutter Web.
  // cacheDir: cacheDirectory,
);

class MyExerciseScreen extends StatelessWidget {
  const MyExerciseScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ExercisePlayer3D(
      dataSource: dataSource,
      exerciseId: 'barbell-bench-press',
      sex: ExerciseSex.male,
      theme: ExerciseTheme.softBlue,
      accent: const Color(0xFFFF5A4E),
      onMuscle: (muscleIndex) {
        debugPrint('Tapped muscle group: $muscleIndex');
      },
    );
  }
}
```

### Custom Signed URLs (Firebase Storage / S3)

```dart
final dataSource = RemoteExerciseDataSource(
  cacheDir: cacheDirectory, // pass null on Flutter Web
  urlResolver: (relativePath) async {
    // relativePath is e.g. 'clips/barbell-bench-press-male.bin',
    // 'rigs/body-grip-male.bin', 'equipment/bar-heavy.bin', 'skins/male.jpg'
    return myStorageService.getSignedDownloadUri(relativePath);
  },
);
```

### Headless Exercise Thumbnail Rendering

Render static pose PNG thumbnails offscreen without mounting widget trees:

```dart
final thumbnailRenderer = ExerciseThumbnailRenderer(
  dataSource: dataSource,
  maxConcurrent: 4,
);
try {
  final thumbnailBytes = await thumbnailRenderer.renderThumbnail(
    exerciseId: 'barbell-bench-press',
    sex: ExerciseSex.male,
    size: const Size(200, 200),
    frame: 0,
    theme: ExerciseTheme.softBlue,
    accent: const Color(0xFFFF5A4E),
  );
} finally {
  // Always dispose the renderer when done
  thumbnailRenderer.dispose();
}
```

### Full-Body Muscle Map (`MuscleMap3D`)

Render a standing male or female 3D body highlighting normalized workout muscle activations (`[0.0, 1.0]`):

```dart
final muscleMapController = MuscleMapController();

// Pass controller for imperative showFront() / showBack() / resetCamera() /
// selectMuscle(), or omit it and control selection declaratively via
// selectedMuscle. Call muscleMapController.dispose() in your State.dispose().
MuscleMap3D(
  dataSource: dataSource,
  sex: ExerciseSex.male,
  controller: muscleMapController,
  muscleActivations: const {
    'Chest': 0.95,
    'Front Delts': 0.72,
    'Triceps': 0.65,
    'Lats': 0.85,
    'Quads': 0.80,
  },
  onMuscleSelected: (muscle) {
    debugPrint('Tapped muscle: $muscle');
  },
);

// Imperative camera presets & selection:
// muscleMapController.showFront();
// muscleMapController.showBack();
// muscleMapController.resetCamera();
```

### Example App (Remote & Local Modes)

The [`example/`](example/lib/main.dart) app includes an **Exercises / Muscle Map** view switcher, live 3D preview thumbnails, and an in-app **Remote / Local** switcher:
- **Exercises & Muscle Map Tabs** switch between animated exercise playback (`ExercisePlayer3D`) and a full-body workout activation heatmap (`MuscleMap3D`) with Front/Back/Reset camera controls and synced muscle chips.
- **Live 3D Preview Thumbnails** render lazily in the desktop `ExerciseBrowser` and compact mobile selector via `ExerciseThumbnailRenderer`, backed by a bounded in-memory LRU cache (`ExerciseThumbnailCache`).
- **Remote** streams from the companion dataset repo ([`lerpof/exercise_player_3d_data`](https://github.com/lerpof/exercise_player_3d_data)), or a custom `--dart-define=EXERCISE_BASE_URL=...` (plus optional `--dart-define=EXERCISE_CACHE_DIR=...`).
- **Local** loads a bundled 3-exercise subset plus standing anatomy maps via `AssetExerciseDataSource` (`barbell-bench-press`, `push-up`, `dumbbell-curl`, `anatomy/{male,female}.{json,bin}`), or reads a local directory via `FileExerciseDataSource` when passed `--dart-define=EXERCISE_DATA_DIR=/path/to/data` on non-web platforms.

## Dataset & Assets (Local or Remote)

Because the full `TTF1` dataset is ~300 MB uncompressed, assets are hosted separately in [`lerpof/exercise_player_3d_data`](https://github.com/lerpof/exercise_player_3d_data) so the pub.dev package stays under 1 MB.

Use the built-in pure-Dart CLI (`dart run exercise_player_3d:dataset`) to fetch a subset for local bundling or sync the dataset to your own storage:

```bash
# Fetch a minimal subset for Flutter asset bundling (auto-resolves rigs, equipment, skins, and licenses)
dart run exercise_player_3d:dataset fetch \
  --exercises barbell-bench-press,push-up,dumbbell-curl \
  --out assets/exercises

# Fetch the full dataset and upload to S3 / R2 / GCS / Firebase Storage (preview with --dry-run)
dart run exercise_player_3d:dataset fetch --all --out ./data
dart run exercise_player_3d:dataset upload \
  --dir ./data --provider s3 --bucket my-bucket --prefix exercises --dry-run
```

See [**doc/dataset.md**](doc/dataset.md) for the full guide covering dataset layout, disk caching, self-hosting (`s3`, `r2`, `gcs`, `firebase`) + Web CORS, `AssetExerciseDataSource`, and `FileExerciseDataSource`.

## Architecture & Rendering Backend

- Body rigs contain ~22k seamless skin vertices (~41k UV-split drawn vertices, ~44k triangles), plus equipment meshes and procedural primitive parts.
- At clip load time, `SceneAssembler` runs adaptive longest-edge equipment subdivision (`EquipmentSubdivider`, targeting a `0.08 m` maximum triangle edge length while preserving material groups and backing off cleanly within the `60,000` scene solid vertex budget) so long bars, benches, racks, and cables depth-sort accurately without per-frame subdivision overhead.
- Each frame, lighting (via precomputed sRGB transfer LUTs) and projection run on the ~22k seamless skin vertices before scattering to drawn vertices via `weld`. Backface-culled body and equipment triangles are then depth-sorted in O(N) across 1,024 buckets bounded to the frame's dynamic tight `[minZ, maxZ]` depth span, interleaved across 128 depth bands with contiguous single-layer bands merged into maximal draw runs, compacted per draw run into reusable vertex scratch buffers, and rasterized via `Canvas.drawVertices` with `BlendMode.modulate` over the grayscale skin `ImageShader`.
- Rendering is isolated behind an internal `ExerciseRenderer` interface so future backends (e.g., `flutter_gpu` once cross-platform stable) can be added without breaking public APIs.

## Attribution & Licenses

- This package is released under the **MIT License** (see [LICENSE](LICENSE)).
- The `TTF1` binary data format and reference player behavior are derived from the MIT-licensed [`talktofit-3d-exercises`](https://github.com/cihataykas/talktofit-3d-exercises) repository (Copyright © 2026 Mustafa Cihat Aykaş). The TalktoFit name and logo are excluded.
- If you host or redistribute any `gym-*` equipment meshes from the dataset (originally from [gym3d](https://github.com/devteamdrew/gym3d), MIT License, Copyright © 2026 devteamdrew), you **must** preserve `gym3d-LICENSE.txt` alongside those asset files, including when bundled inside an application.
