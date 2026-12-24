## Summary

<!-- Describe what this PR changes and why. Link any related issue, e.g. Closes #123. -->

## Checklist

- [ ] `fvm dart format --output=none --set-exit-if-changed bin lib test example/lib`
- [ ] `fvm dart analyze --fatal-infos`
- [ ] `(cd example && fvm dart analyze --fatal-infos)` (if `example/` was modified)
- [ ] `fvm flutter test`
- [ ] `fvm dart pub publish --dry-run` (if `pubspec.yaml`, `README.md`, `CHANGELOG.md`, or exports were modified)
