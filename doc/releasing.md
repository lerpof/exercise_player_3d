# Releasing `exercise_player_3d`

This guide covers cutting a release of `exercise_player_3d` to GitHub Releases and `pub.dev` using `.github/workflows/release.yml`.

## Prerequisites (One-Time Setup)

`pub.dev` requires the very first version of a new package to be published manually before automated OIDC publishing can be enabled:

1. From the package root on a clean release commit, verify packaging and publish the initial release manually:
   ```sh
   fvm dart pub publish --dry-run
   fvm dart pub publish
   ```
2. Open the package's **Admin** tab on `pub.dev` and enable **Automated publishing from GitHub Actions** for repository `lerpof/exercise_player_3d`, bound to GitHub Environment `pub.dev` and tag pattern `v{{version}}`.
3. Ensure the `pub.dev` GitHub Environment exists in repository settings (optionally configured with required maintainer approval and restricted to `v*.*.*` tags).

No long-lived `PUB_CREDENTIALS` secret is used; `.github/workflows/release.yml` authenticates via GitHub OIDC (`id-token: write`).

## Standard Release Flow

1. **Bump version and update `CHANGELOG.md`**:
   - Update `version:` in `pubspec.yaml` to `X.Y.Z`.
   - Add a matching `## X.Y.Z` (or `## [X.Y.Z]`) section at the top of `CHANGELOG.md` with release notes.
   - Merge those changes to `main` via a pull request.
2. **Tag and push**:
   ```sh
   git checkout main
   git pull --ff-only
   git tag -a vX.Y.Z -m "Release vX.Y.Z"
   git push origin vX.Y.Z
   ```
3. **Automated pipeline**:
   - `validate` checks that tag `vX.Y.Z` matches `pubspec.yaml` and `CHANGELOG.md`, extracts the release notes, runs `dart format`, `dart analyze --fatal-infos`, `flutter test`, and `dart pub publish --dry-run`.
   - `github-release` creates or updates the GitHub Release for `vX.Y.Z` with the extracted changelog notes.
   - `publish` checks out `vX.Y.Z` and runs `dart pub publish --force` in the `pub.dev` environment via OIDC.

## Manual Dispatch (Including GitHub-Only Releases)

You can also trigger `.github/workflows/release.yml` manually from the **Actions** tab (`workflow_dispatch`):

- **`tag`**: Optional target tag (defaults to `v<pubspec version>`). If the tag does not exist yet on the dispatched commit, `github-release` creates and pushes it.
- **`publish_to_pub`**: Defaults to `false` (GitHub-Release-only on branch refs). Set to `true` only when running on a `v*.*.*` tag ref; `pub.dev` OIDC and the `pub.dev` environment require running on a tag ref (either by pushing the tag or selecting the tag in `workflow_dispatch`).
