# Dataset & Asset Hosting Guide

`exercise_player_3d` renders 3D exercises stored in the open-source `TTF1` binary format. Because the complete dataset is ~301.7 MB uncompressed (~149 MB compressed across 2,984 files), the assets live in the companion repository [**`lerpof/exercise_player_3d_data`**](https://github.com/lerpof/exercise_player_3d_data) rather than inside this Dart package.

Keeping assets out of `exercise_player_3d` ensures:
- The pub.dev archive stays under 1 MB (well below pub.dev's 100 MB limit).
- Your app only downloads or bundles the exercises, sexes, rigs, and equipment it actually uses.

---

## Dataset Directory Layout

Both the companion repository (`data/`) and any subset created by the dataset CLI share the exact same layout:

```text
data/
├── catalog.json                  # Exercise metadata array (id, name, muscles, mistakes)
├── LICENSE                       # MIT license notice (present when fetched/hosted from root)
├── clips/
│   └── <exercise-id>-<sex>.bin   # TTF1 binary clips (header declares rig, rigHash, equipment)
├── rigs/
│   ├── <rig-name>.json           # Rig bone hierarchy & SHA-256 rigHash metadata
│   └── <rig-name>.bin            # Shared skinning vertex/index/weight buffers
├── equipment/
│   ├── <equipment-name>.json     # Equipment mesh header
│   ├── <equipment-name>.bin      # Equipment geometry buffer
│   └── gym3d-LICENSE.txt         # Included whenever any gym-* equipment is present
├── skins/
│   ├── male.jpg                  # Grayscale male skin texture
│   └── female.jpg                # Grayscale female skin texture
└── anatomy/                      # Optional precomputed full-body muscle maps for MuscleMap3D
    ├── male.json                 # Male muscle metadata & faces layout header
    ├── male.bin                  # Little-endian uint16 rig triangle indices per muscle
    ├── female.json               # Female muscle metadata & faces layout header
    └── female.bin                # Little-endian uint16 rig triangle indices per muscle
```

Each `ExerciseDataSource` expects this structure relative to its root URL, asset prefix, or directory.

---

## Option 1 — Remote Streaming + Local Disk Cache (`RemoteExerciseDataSource`)

`RemoteExerciseDataSource` lazily fetches `catalog.json` and only the `clips/`, `rigs/`, `equipment/`, and `skins/` files needed for the requested exercise and sex.

```dart
import 'dart:io';

import 'package:exercise_player_3d/exercise_player_3d.dart';

// On iOS, Android, macOS, Windows, or Linux, pass a writable cache directory
// (for example from path_provider's getApplicationSupportDirectory()).
// On Flutter Web, pass `cacheDir: null` (or omit it); shared rigs, equipment,
// and skins are still cached in memory for the lifetime of the data source.
final dataSource = RemoteExerciseDataSource.baseUrl(
  Uri.parse('https://cdn.example.com/exercises/'),
  cacheDir: cacheDirectory, // Directory? — pass null on Web
);
```

When `cacheDir` is provided, downloaded files are persisted atomically (written to a temporary file and renamed) so repeated views and shared rigs/equipment load directly from disk without re-downloading.

> **Do not hotlink GitHub raw URLs in production.**
> The companion raw URL (`https://raw.githubusercontent.com/lerpof/exercise_player_3d_data/main/data/`) is convenient for trying out the package and the example app, but GitHub raw endpoints are rate-limited, lack edge CDN controls, and are not intended as a production asset CDN. Self-host the dataset in your own bucket or CDN for production apps.

---

## Option 2 — Self-Hosting (AWS S3, Cloudflare R2, GCS, Firebase Storage)

`exercise_player_3d` includes a pure-Dart CLI (`dart run exercise_player_3d:dataset`) to download the full dataset (or a subset) and upload it with proper cache and content-type headers.

### 1. Fetch the dataset locally

Download the full dataset from `lerpof/exercise_player_3d_data`:

```bash
dart run exercise_player_3d:dataset fetch --all --out ./data
```

Or fetch only the exercises and sex variants you need (see [Option 3](#option-3--local-bundled-subset-assetexercisedatasource) for `--exercises` / `--sex`). Use `--base-url <url>` to pull from a fork/mirror, or `--force` to overwrite existing files.

### 2. Preview and upload to your storage provider

The `upload` command delegates to `aws` CLI v2 (`s3`, `r2`) or `gcloud` CLI (`gcs`, `firebase`). It sets `Cache-Control: public, max-age=31536000, immutable` on immutable binary/mesh/skin files (override via `--cache-control`) and `Cache-Control: public, max-age=300` with `Content-Type: application/json` on `catalog.json`.

Run with `--dry-run` first to verify the exact commands before uploading:

- **AWS S3**

  ```bash
  dart run exercise_player_3d:dataset upload \
    --dir ./data \
    --provider s3 \
    --bucket my-exercise-bucket \
    --prefix exercises \
    --dry-run
  ```

- **Cloudflare R2** (`--endpoint` is required for `r2`)

  ```bash
  dart run exercise_player_3d:dataset upload \
    --dir ./data \
    --provider r2 \
    --bucket my-exercise-bucket \
    --prefix exercises \
    --endpoint https://<account-id>.r2.cloudflarestorage.com \
    --dry-run
  ```

- **Google Cloud Storage (GCS)**

  ```bash
  dart run exercise_player_3d:dataset upload \
    --dir ./data \
    --provider gcs \
    --bucket my-exercise-bucket \
    --prefix exercises \
    --dry-run
  ```

- **Firebase Storage** (backed by GCS via `gcloud storage`)

  ```bash
  dart run exercise_player_3d:dataset upload \
    --dir ./data \
    --provider firebase \
    --bucket <project-id>.firebasestorage.app \
    --prefix exercises \
    --dry-run
  ```

Remove `--dry-run` once you are ready to sync.

> **CORS note for Flutter Web:** If your app targets Flutter Web, configure CORS on your S3, R2, GCS, or Firebase Storage bucket to allow `GET` and `HEAD` requests from your web origin(s) so browsers can fetch `catalog.json`, `.bin`, `.json`, and `.jpg` files.

### 3. Connect from Dart

#### Public CDN / bucket URL

```dart
final dataSource = RemoteExerciseDataSource.baseUrl(
  Uri.parse('https://cdn.example.com/exercises/'),
  cacheDir: cacheDirectory, // null on Web
);
```

#### Private bucket with async signed URLs

Use the default `RemoteExerciseDataSource` constructor with an `ExerciseUrlResolver` (`FutureOr<Uri> Function(String relativePath)`):

```dart
final dataSource = RemoteExerciseDataSource(
  cacheDir: cacheDirectory, // null on Web
  urlResolver: (relativePath) async {
    // Examples of relativePath:
    //   'catalog.json'
    //   'clips/barbell-bench-press-male.bin'
    //   'rigs/body-grip-male.bin'
    //   'equipment/bar-heavy.bin'
    //   'skins/male.jpg'
    return myStorageService.getSignedDownloadUri(relativePath);
  },
);
```

Full constructor signature:

```dart
RemoteExerciseDataSource({
  required ExerciseUrlResolver urlResolver,
  Directory? cacheDir,
  http.Client? client,
  Map<String, String> headers = const {},
  bool verifyRigHash = true,
})
```

---

## Option 3 — Local Bundled Subset (`AssetExerciseDataSource`)

Bundle a small curated set of exercises directly inside your Flutter app for offline playback.

### 1. Fetch only the exercises you need

```bash
dart run exercise_player_3d:dataset fetch \
  --exercises barbell-bench-press,push-up,dumbbell-curl \
  --out assets/exercises
```

Pass `--sex male` or `--sex female` (default: `both`) to further reduce bundle size, and `--anatomy` to also bundle `anatomy/<sex>.{json,bin}` (and `body-palm-flat-<sex>` rigs) for `MuscleMap3D`. The CLI parses each clip's `TTF1` header and automatically downloads only the referenced `rigs/`, `equipment/`, `skins/`, a filtered `catalog.json`, `LICENSE`, and `equipment/gym3d-LICENSE.txt` (whenever any `gym-*` equipment is used).

### 2. Declare asset directories in `pubspec.yaml`

Flutter requires each subdirectory containing assets to be listed in `pubspec.yaml`:

```yaml
flutter:
  assets:
    - assets/exercises/
    - assets/exercises/clips/
    - assets/exercises/rigs/
    - assets/exercises/equipment/
    - assets/exercises/skins/
    - assets/exercises/anatomy/ # Optional, when bundling precomputed anatomy maps
```

### 3. Instantiate `AssetExerciseDataSource`

```dart
final dataSource = AssetExerciseDataSource(prefix: 'assets/exercises');
```

Constructor signature: `AssetExerciseDataSource({String prefix = 'assets/exercises', AssetBundle? bundle, bool verifyRigHash = true})`.

---

## Option 4 — Local Filesystem Directory (`FileExerciseDataSource`)

On desktop, mobile, or CLI targets (`dart:io` platforms), `FileExerciseDataSource` reads an extracted dataset directory directly from disk without HTTP or Flutter asset bundling:

```dart
import 'dart:io';

import 'package:exercise_player_3d/exercise_player_3d.dart';

final dataSource = FileExerciseDataSource(Directory('/path/to/data'));
```

Constructor signature: `FileExerciseDataSource(Directory rootDirectory, {bool verifyRigHash = true})`.

---

## Anatomy Map Assets (`MuscleMap3D`)

`MuscleMap3D` uses an optional `anatomy/<sex>.{json,bin}` pair (`BodyAnatomy`) to map all 22 canonical muscle names (`ExerciseMuscle.name`) to triangle indices on the standing body rig without loading individual exercise clips.

### Schema (`anatomy/<sex>.{json,bin}`)

- **`anatomy/<sex>.json`**
  - `rig` (`String`): Target standing rig name (defaults to `body-palm-flat-<sex>`).
  - `muscles` (`List<String>`): Canonically sorted muscle names matching `ExerciseMuscle.name`.
  - `counts` (`List<int>`): Triangle count per entry in `muscles` (`sum(counts) == faces.length`). Boundary triangles shared by adjacent muscles are preserved in each covering muscle's slice so every muscle retains an unclipped silhouette.
  - `layout.faces` (`[offset, byteLength]`): Byte slice within `anatomy/<sex>.bin`.
- **`anatomy/<sex>.bin`**
  - Little-endian `uint16` array of triangle indices into `rig.indices` (~46–52 KB per sex).

### Generating with the Dataset CLI

Build `anatomy/{male,female}.{json,bin}` locally from an existing dataset directory's `catalog.json` and `clips/`:

```bash
dart run exercise_player_3d:dataset build-anatomy \
  --dir ./data \
  --sex both \
  --rig-prefix body-palm-flat
```

Pass `--force` to overwrite existing `anatomy/` files. You can also pass `--anatomy` to `dataset fetch` to download `anatomy/<sex>.{json,bin}` when present on the remote mirror or synthesize them locally from fetched clips (`fetch --all` does this automatically when remote `anatomy/` files are absent):

```bash
dart run exercise_player_3d:dataset fetch \
  --exercises barbell-bench-press,push-up,dumbbell-curl \
  --out assets/exercises \
  --anatomy
```

### Runtime Clip-Derivation Fallback

If `anatomy/<sex>.{json,bin}` is omitted from a local bundle, filesystem directory, or remote host, `ExerciseDataSource.loadAnatomy` automatically falls back to deriving `BodyAnatomy` at runtime: it runs a greedy set-cover over `catalog.json`, loads only the minimal covering clips (~6 clips for all 22 muscles), and merges their face groups via `AnatomyParser.deriveFromFaceGroups` (falling back to `body-grip-<sex>` if `body-palm-flat-<sex>` is absent). Bundling or hosting `anatomy/{male,female}.{json,bin}` eliminates that startup download/parse overhead.

### Running the example app against a local directory

The `example/` app includes a **Remote / Local** switcher in its top bar:
- **Remote** streams from `https://raw.githubusercontent.com/lerpof/exercise_player_3d_data/main/data/` (override with `--dart-define=EXERCISE_BASE_URL=...` and optional `--dart-define=EXERCISE_CACHE_DIR=...`).
- **Local** uses the 3-exercise subset bundled in `example/assets/exercises/` by default, or reads from a local filesystem directory on non-web platforms when `EXERCISE_DATA_DIR` is passed:

```bash
cd example
flutter run --dart-define=EXERCISE_DATA_DIR=/path/to/data
```

---

## Licenses & Attribution

- **Package & `TTF1` dataset (MIT License):** Derived from [`talktofit-3d-exercises`](https://github.com/cihataykas/talktofit-3d-exercises) (`Copyright (c) 2026 Mustafa Cihat Aykaş`), alongside `Copyright (c) 2026 exercise_player_3d contributors`. See [LICENSE](../LICENSE).
- **`gym-*` equipment meshes (`gym3d-LICENSE.txt`):** Equipment assets prefixed with `gym-` originate from [gym3d](https://github.com/devteamdrew/gym3d) (`Copyright (c) 2026 devteamdrew`, MIT License). Whenever you bundle or host any `gym-*` meshes, you **must** keep `equipment/gym3d-LICENSE.txt` alongside them (`dataset fetch` copies it automatically).
- **Trademark exclusion:** The TalktoFit name and logo are excluded from the MIT license grant and must not be used without permission.
