# Headless Animation Self-Evaluation CLI

Dev-only pipeline in `tool/` (excluded from pub.dev via `.pubignore`) that validates `TTF1` exercise animations across `good` and mistake modes (`AnimationValidator` + `OcclusionValidator`) and renders labeled PNG contact sheets (`ContactSheetRenderer`).

## Usage

Run from `repos/exercise_player_3d/`:

```bash
# Help (prints usage immediately without starting Flutter)
fvm dart run tool/eval.dart --help

# Inspect a single exercise across both sexes, rendering every evaluated mode
fvm dart run tool/eval.dart --exercise barbell-bench-press --sex both --render all

# Fast cross-rig regression check (1 clip per unique ClipHeader.rig)
fvm dart run tool/eval.dart --rig-sample --render failed

# Full catalog sweep (all exercises, all mistake modes, stride 2)
fvm dart run tool/eval.dart --all --frame-stride 2 --fail-on-warning
```

## Options

- `--all`: Sweep all exercises listed in `catalog.json`.
- `--rig-sample`: Sweep one representative clip per unique `ClipHeader.rig` name (on a cold cache, inspects clip headers to discover unique rigs; clips are cached under `data/` thereafter).
- `--exercise <id[,id...]>`: Sweep specific exercise IDs (repeatable or comma-separated).
- `--sex <male|female|both>`: Sex filter (default: `both`).
- `--modes <good|all>`: Validate `'good'` only or `'good'` plus all mistake modes (default: `all`).
- `--render <failed|all|none>`: Contact-sheet PNG policy (default: `failed`).
- `--base-url <uri>`: Dataset base URI (default: TalkToFit 3D raw GitHub `data/`).
- `--cache-dir <path>`: Local asset cache directory (default: `data/`, gitignored).
- `--out-dir <path>`: Report and PNG output directory (default: `build/eval/`, gitignored).
- `--frame-stride <n>`: Evaluate every `n`-th frame, `>= 1` (default: `1`).
- `--fail-on-warning`: Exit `1` when warnings are detected even without errors.
- `--no-occlusion`: Skip the software Z-buffer occlusion check (geometry/kinematics only).
- `-h`, `--help`: Print usage and exit `0`.

## Occlusion Checks & Anomaly Overlay

- By default, `OcclusionValidator` runs a single-pass software Z-buffer oracle matched to the contact-sheet tile aspect ratio (`160x147` for default `400x368` scene tiles) across sampled keyframes (`0%`, `25%`, `50%`, `75%`) and 4 camera viewpoints (`default`, `front`, `orbit+90`, `orbit-90`) to detect `bodyEquipmentOcclusion` and `equipmentSelfOcclusion` (zero-equipment clips short-circuit in O(1)).
- Flagged occlusion viewpoints appear in `report.json` (`viewpoint`) and `report.md` (`View` column).
- When a mode's worst anomaly is an occlusion defect, `ContactSheetRenderer` renders the `[ANOMALY <viewpoint>]` tile from that failing camera angle and composites a semi-transparent red (`#FF2D20`) pixel mask over the mis-occluded pixels.

## Outputs & Caching

- Downloaded `catalog.json`, `clips/`, `rigs/`, `equipment/`, and `skins/` are cached atomically under `data/` (reused across runs).
- Reports are written to:
  - `build/eval/report.md` (summary, per-rig rollup, top anomalies table)
  - `build/eval/report.json` (machine-readable full results)
- Contact sheets are written to `build/eval/sheets/<exercise>-<sex>-<mode>.png`.
- Exit code is `0` when clean, `1` when errors/load errors occur (or warnings with `--fail-on-warning`), and `64` on invalid CLI flags.
