# exercise_player_3d

An open-source, **pure Dart/Flutter** 3D animated exercise player package (no native Swift/Kotlin PlatformViews, no third-party native 3D SDKs) that renders exercises stored in the open-source `TTF1` binary format.

Works across **iOS, Android, macOS, Windows, Linux, and Web**.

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
  - `Canvas.drawVertices` + `ImageShader` grayscale skin modulation + 3-lamp studio lighting + O(N) interleaved depth sorting behind an internal `ExerciseRenderer` interface.
  - Muscle-group highlighting/isolation, geodesic mistake-region highlights, and ray-triangle tap-to-pick muscle hit testing.
  - `ExercisePlayer3D` widget & `ExercisePlayerController`, respecting `MediaQuery.disableAnimations`.

## Quick Start

```dart
import 'package:exercise_player_3d/exercise_player_3d.dart';
import 'package:flutter/material.dart';

final dataSource = RemoteExerciseDataSource.baseUrl(
  Uri.parse('https://your-cdn.example.com/exercises/'),
  // Optional: pass a local Directory for atomic on-disk caching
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
  cacheDir: cacheDirectory,
  urlResolver: (relativePath) async {
    // relativePath is e.g. 'clips/barbell-bench-press-male.bin',
    // 'rigs/body-grip-male.bin', 'equipment/bar-heavy.bin', 'skins/male.jpg'
    return myStorageService.getSignedDownloadUri(relativePath);
  },
);
```

## Architecture & Rendering Backend

- Body rigs contain ~22k seamless skin vertices (~41k UV-split drawn vertices, ~44k triangles), plus equipment meshes and procedural primitive parts.
- At clip load time, `SceneAssembler` runs adaptive longest-edge equipment subdivision (`EquipmentSubdivider`, targeting a `0.08 m` maximum triangle edge length while preserving material groups and backing off cleanly within the `60,000` scene solid vertex budget) so long bars, benches, racks, and cables depth-sort accurately without per-frame subdivision overhead.
- Each frame, lighting and projection run on the ~22k seamless skin vertices before scattering to drawn vertices via `weld`. Backface-culled body and equipment triangles are then depth-sorted in O(N) across 1,024 buckets bounded to the frame's dynamic tight `[minZ, maxZ]` depth span, merged into contiguous back-to-front body/solid draw runs using reusable typed buffers, and rasterized via `Canvas.drawVertices` with `BlendMode.modulate` over the grayscale skin `ImageShader`.
- Rendering is isolated behind an internal `ExerciseRenderer` interface so future backends (e.g., `flutter_gpu` once cross-platform stable) can be added without breaking public APIs.

## Attribution & Licenses

- This package is released under the **MIT License** (see [LICENSE](LICENSE)).
- The `TTF1` binary data format and reference player behavior are derived from the MIT-licensed [`talktofit-3d-exercises`](https://github.com/cihataykas/talktofit-3d-exercises) repository (Copyright © 2026 Mustafa Cihat Aykaş). The TalktoFit name and logo are excluded.
- If you host or redistribute any `gym-*` equipment meshes from the dataset (originally from [gym3d](https://github.com/devteamdrew/gym3d), MIT License, Copyright © 2026 devteamdrew), you **must** preserve `gym3d-LICENSE.txt` alongside those asset files, including when bundled inside an application.
