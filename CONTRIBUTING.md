# Contributing to exercise_player_3d

Thank you for contributing to `exercise_player_3d`!

## Local Setup

This repository pins its Flutter SDK version in `.fvmrc` using [FVM](https://fvm.app/).

```bash
# Install the pinned Flutter version (if using FVM)
fvm install

# Fetch dependencies for both the package and the example app
fvm flutter pub get
(cd example && fvm flutter pub get)
```

If you are not using FVM, ensure your local `flutter` matches the version in `.fvmrc`.

## Verification Before Opening a PR

Run all checks locally before pushing:

```bash
# Check formatting
fvm dart format --output=none --set-exit-if-changed bin lib test example/lib

# Run static analysis (very_good_analysis)
fvm dart analyze --fatal-infos
(cd example && fvm dart analyze --fatal-infos)

# Run the test suite
fvm flutter test

# Verify package archive health when touching pubspec.yaml, README.md, CHANGELOG.md, or exports
fvm dart pub publish --dry-run
```

## Pull Request Guidelines

- Branch from `main` and keep pull requests focused on a single topic.
- Add or update unit/widget tests under `test/` for any behavioral change or bug fix.
- Ensure all four required CI checks (`Analyze & Format`, `Test`, `Publish Dry Run`, `Build Example Web`) pass before merge.
- Maintainers cutting a release should follow [`doc/releasing.md`](doc/releasing.md).
