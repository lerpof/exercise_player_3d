#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

fvm flutter test --no-pub tool/capture_readme_media_test.dart
ls -lh doc/screenshots/example-desktop.png doc/screenshots/example-showcase.png doc/screenshots/demo.gif
