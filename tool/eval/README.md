# Headless Animation Self-Evaluation CLI

Dev-only pipeline in `tool/` (excluded from pub.dev via `.pubignore`) that validates `TTF1` exercise animations across `good` and mistake modes (`AnimationValidator`) and renders labeled PNG contact sheets (`ContactSheetRenderer`).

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
- `-h`, `--help`: Print usage and exit `0`.

## Outputs & Caching

- Downloaded `catalog.json`, `clips/`, `rigs/`, `equipment/`, and `skins/` are cached atomically under `data/` (reused across runs).
- Reports are written to:
  - `build/eval/report.md` (summary, per-rig rollup, top anomalies table)
  - `build/eval/report.json` (machine-readable full results)
- Contact sheets are written to `build/eval/sheets/<exercise>-<sex>-<mode>.png`.
- Exit code is `0` when clean, `1` when errors/load errors occur (or warnings with `--fail-on-warning`), and `64` on invalid CLI flags.
