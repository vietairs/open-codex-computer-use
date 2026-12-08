# Release Guide

This document governs this repository's patch / minor release process. Its goal is to avoid a repeat of the "git tag already pushed, but the npm staging artifact still carries the old version" kind of version-source mismatch.

## When you must read this first

- Read this document before doing any of these:
  - bumping the version
  - cutting a release tag
  - pushing a release tag
  - looking into why a GitHub Actions release run failed
  - re-cutting a failed release

## When to actually publish a public release

- For everyday fixes, official `computer-use` parity verification, and local regression testing, default to building the local app / binaries only and pointing the MCP client at the local build.
- Do not treat a patch release as a routine verification step; only move to the release checklist below once the user explicitly asks for a public release, or a fix has reached a stability level that needs to ship to external users.
- If the only goal is to have Codex use the latest local implementation, prefer updating the `open-computer-use` MCP server command in your local `~/.codex/config.toml` to point at the repo's local build artifact, instead of bumping the version, tagging, and releasing.

## Current release entry points

- Local staging / tgz packaging: `./scripts/release-package.sh`
- Re-package GitHub Release assets locally: `./scripts/package-github-release-assets.sh --version <version>`
- Local Cursor Motion DMG build: `./scripts/build-cursor-motion-dmg.sh --configuration release --arch universal --version <version>`
- Local npm package staging directory: `node ./scripts/npm/build-packages.mjs`
- Local publish: `node ./scripts/npm/publish-packages.mjs`
- CI workflow: `.github/workflows/release.yml`
- Local CI (fallback when the macOS runner is unavailable): see "Local CI release" below
- User-facing release log: `docs/releases/feature-release-notes.md`
- GitHub Release body: `docs/releases/github/vX.Y.Z.md`
- GitHub Release page: the workflow creates or updates the release using the reviewed English notes file; it does not derive the body from PR titles.

## Current version sources

This repository currently has four release version sources:

- npm staging package version: taken from `version` in `plugins/open-computer-use/.codex-plugin/plugin.json`.
- GitHub Release body: taken from `docs/releases/github/<tag>.md`; the file name must exactly match the actual tag.
- `CursorMotion-<version>.dmg` file name and the GitHub Release asset version: taken from the release tag; the workflow normalizes `vX.Y.Z` to `X.Y.Z` for the DMG file name, or you can pass `--version` explicitly for a local build.
- Open Computer Use direct-download asset version: taken from the plugin manifest; `package-github-release-assets.sh --version` rejects a version that differs from the manifest.

In other words:

- Changing only the git tag, without changing this manifest, does not produce a new npm version.
- `scripts/npm/build-packages.mjs` reads the version from this manifest and generates three root/alias staging packages; each package bundles macOS, Linux, and Windows runtime artifacts.
- So the manifest must be bumped to the target version before releasing.
- If the English notes for the target tag are missing, or the notes are inconsistent with the manifest/tag, the `release-metadata` job fails before the npm and DMG jobs start.
- To get the `CursorMotion` DMG file name and release page asset name to land on the target version, you must push using the target tag, or pass the same `--version` explicitly locally.

## Release Checklist

### 1. Unify the version number first

At minimum, check and sync these locations:

- `plugins/open-computer-use/.codex-plugin/plugin.json`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/OpenComputerUseVersion.swift`
- `apps/OpenComputerUseSmokeSuite/Sources/OpenComputerUseSmokeSuite/main.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/OpenComputerUseKitTests.swift`
- `apps/OpenComputerUseLinux/main.go`
- `apps/OpenComputerUseWindows/main.go`
- `scripts/computer-use-cli/main.go`
- `scripts/computer-use-cli/README.md`
- `docs/releases/feature-release-notes.md`
- `docs/releases/github/vX.Y.Z.md`
- the history entry under `docs/histories/` for this release

If this release also touches other externally visible version strings, sync those too; do not do a partial update.

### 2. Prepare and validate the GitHub Release notes

Create the file for the target tag from `docs/releases/github/TEMPLATE.md`, then run:

```bash
node ./scripts/validate-github-release-notes.mjs --tag v0.1.14
```

Validation requirements:

- The tag must be `vX.Y.Z` or `X.Y.Z`, and must match the plugin manifest version.
- The body must start with `## What's Changed` and include 1-3 user-facing changes in English.
- The body must not contain CJK characters.
- The body must contain exactly one `Full Changelog` link pointing at the current tag.

Do not tag until every item passes. After the tag is pushed, the `release-metadata` job re-runs the same validation and blocks the npm and DMG jobs on failure.

### 3. Verify locally that the version sources took effect

Run at least these steps:

```bash
node ./scripts/validate-github-release-notes.mjs --tag v0.1.14
swift test
node ./scripts/npm/build-packages.mjs --out-dir dist/release/npm-staging-check
./scripts/build-cursor-motion-dmg.sh --configuration release --arch universal --version 0.1.14
./scripts/package-github-release-assets.sh --version 0.1.14
```

The last command only re-packages: it needs an already built and signed `dist/Open Computer Use.app` plus the Linux / Windows binaries under `dist/`. `./scripts/release-package.sh` builds the inputs and already runs it, so a full release package run needs no separate call.

`--output-dir` is wiped before packaging, so the script confines it. A relative path resolves against the repository root. After symlinks are resolved the path must be a directory inside `dist/release` (the default `dist/release/github` included) and must not contain `.` or `..` segments; anything else, including `.git`, `docs` and the build inputs under `dist/`, is refused. An existing directory is wiped only when it is empty or holds the `.ocu-release-assets` marker file that an earlier run wrote; any other non-empty directory, or one that cannot be listed, is refused with its contents untouched. The marker is excluded from `SHA256SUMS` and `release-assets-manifest.json`. Control characters (newlines included) in `--output-dir` are refused, symlinked components are resolved before the allowlist check, and a symlinked `dist` or `dist/release` is therefore refused.

Release builds refuse ad-hoc or unsigned signing before packaging: `enforce_release_signing_policy` in `scripts/build-open-computer-use-app.sh` stops the build unless `OPEN_COMPUTER_USE_ALLOW_ADHOC_RELEASE=1` is set (the release workflow sets it explicitly when no signing secrets are configured). For a local run, either sign with a real identity or export that override for ad-hoc signing. A fully unsigned local build (`OPEN_COMPUTER_USE_CODESIGN_MODE=none`) still fails because the packaging step verifies the app signature.

`SHA256SUMS` lists only the Open Computer Use direct-download assets; it does not cover `CursorMotion-<version>.dmg`.

Then check the staging package version and DMG file name directly:

```bash
node -p "require('./dist/release/npm-staging-check/open-computer-use/package.json').version"
test -x "dist/release/npm-staging-check/open-computer-use/dist/linux/arm64/open-computer-use"
test -f "dist/release/npm-staging-check/open-computer-use/dist/windows/arm64/open-computer-use.exe"
test -x "dist/release/npm-staging-check/open-computer-use/bin/ocu"
node -e "const bin=require('./dist/release/npm-staging-check/open-computer-use/package.json').bin; if (bin.ocu !== 'bin/ocu') process.exit(1)"
node -e "if (require('./dist/release/npm-staging-check/open-computer-use/package.json').optionalDependencies) process.exit(1)"
ls dist/release/cursor-motion/CursorMotion-0.1.14.dmg
test -f dist/release/github/Open-Computer-Use-0.1.14-macOS-universal.app.zip
test "$(find dist/release/github -maxdepth 1 -type f -name 'open-computer-use-cli-*' | wc -l | tr -d ' ')" = 4
(cd dist/release/github && shasum -a 256 -c SHA256SUMS)
```

If what prints here is not the target version, or the DMG was not produced under the target version name, do not tag.

If the current checkout already has a `dist/Open Computer Use.app` matching the target version, you may temporarily add `--skip-build` to skip a redundant build; but do not add this flag by default on a clean checkout, or the staging script will fail from a missing `dist/Open Computer Use.app`.

### 4. Commit the version bump

- Submit the release version bump as its own commit.
- The commit message should make clear this is a release close-out, not a regular feature commit.

### 5. Tag and push

Current convention is `vX.Y.Z`:

```bash
git tag -a v0.1.14 -m "v0.1.14"
git push origin main
git push origin v0.1.14
```

After the tag push, `.github/workflows/release.yml` automatically does the following:

- Publishes the npm packages.
- Builds the Open Computer Use macOS app, Linux / Windows CLI and skill direct-download packages.
- Builds `CursorMotion-0.1.14.dmg`.
- Once every build job has succeeded, creates or updates the GitHub Release for the matching tag with all assets in one step.

### 6. Check the GitHub Release notes

After every tag push, check the GitHub Release page; do not just confirm the workflow went green:

```bash
gh release view v0.1.14 --json body,url
```

The workflow creates a new Release using `docs/releases/github/<tag>.md`; if the Release already exists, it overwrites the uploaded macOS app, Linux / Windows CLI, skill, checksums, manifest and DMG, and updates the body from the same file. GitHub's auto-generated notes are no longer the source of the body, so PR titles written in Chinese do not affect the language of the public Release.

Minimum requirements:

- The release body must match the target notes file in the repository.
- `What's Changed` must list 1-3 user-facing changes in English for this release.
- The `Full Changelog` link must be preserved.

## Gatekeeper note for direct downloads

A macOS app zip downloaded in a browser carries the quarantine attribute. When the release is ad-hoc signed or not notarized (the CI app zip is both unless the signing and notary secrets are configured), Gatekeeper blocks the first launch. Tell users to either:

- open System Settings > Privacy & Security and choose Open Anyway for `Open Computer Use.app` after the first blocked launch, or
- clear the attribute before launching: `xattr -dr com.apple.quarantine "/Applications/Open Computer Use.app"`.

Downloading with `curl` or `gh release download` does not set the quarantine attribute.

## Notarization

`scripts/build-open-computer-use-app.sh` notarizes `Open Computer Use.app` with `xcrun notarytool` and staples the ticket. `OPEN_COMPUTER_USE_NOTARIZE=auto|required|skip` (default `auto`) controls it:

- `auto` notarizes **release** builds only, and only when the bundle will be signed with a "Developer ID Application" identity and credentials resolve. Anything else skips notarization with one line on stderr; debug builds skip silently.
- `required` notarizes any configuration and fails the build when the identity is not Developer ID Application or no credentials resolve.
- `skip` never notarizes.

The script makes this decision once, before signing. A 40-hex SHA-1 value in `OPEN_COMPUTER_USE_CODESIGN_IDENTITY` is mapped to its certificate name through `security find-identity` (using `OPEN_COMPUTER_USE_CODESIGN_KEYCHAIN` when set), so a hash-pinned Developer ID identity is recognized. `codesign` receives `--timestamp` when the build will be notarized and `--timestamp=none` for debug builds, so the dev loop never contacts Apple and keeps working offline. Other release builds keep `codesign`'s default, which timestamps Developer ID signatures as it did before notarization existed. After signing, the script confirms that `codesign -dvv` reports `Authority=Developer ID Application:` before it submits; in `required` mode a mismatch fails the build.

### One-time local setup

Store a keychain profile once per machine:

```bash
xcrun notarytool store-credentials open-computer-use-notary --apple-id <your-apple-id> --team-id 3HB354R355
```

You will be prompted for an app-specific password for that Apple ID. A local `auto` release build then picks up this profile automatically. `required` mode never probes for it, so set it explicitly:

```bash
OPEN_COMPUTER_USE_NOTARIZE=required OPEN_COMPUTER_USE_NOTARY_PROFILE=open-computer-use-notary \
  ./scripts/build-open-computer-use-app.sh --configuration release
```

### Environment variables (local / CI)

Credentials are resolved in this order, first match wins:

1. `OPEN_COMPUTER_USE_NOTARY_PROFILE=<keychain profile name>`: an explicit keychain profile.
2. An App Store Connect API key: `APPLE_NOTARY_KEY_PATH=/path/to/key.p8` (must exist and be readable) or `APPLE_NOTARY_API_KEY_P8_BASE64=<base64-encoded .p8 contents>`, together with `APPLE_NOTARY_KEY_ID` and `APPLE_NOTARY_ISSUER_ID` (`APPLE_DEVELOPER_TEAM_ID` optional). This path supports Team API keys, which need the issuer ID; store an Individual API key as a keychain profile instead. A base64 key is decoded into a `0600` temporary file that is removed when the script exits; invalid base64 or an empty result fails the build.
3. In `auto` mode only, and only for a release build signed with Developer ID, when neither of the above is set: the keychain profile `open-computer-use-notary`, if `xcrun notarytool history` can use it.

### CI secrets

The `package-npm` job in `.github/workflows/release.yml` uses these secrets:

- `APPLE_NOTARY_API_KEY_P8_BASE64`
- `APPLE_NOTARY_KEY_ID`
- `APPLE_NOTARY_ISSUER_ID`
- `APPLE_DEVELOPER_TEAM_ID` (optional)

The "Prepare Open Computer Use notarization config" step only chooses the mode and writes nothing else to `GITHUB_ENV`:

- All three required secrets set: `OPEN_COMPUTER_USE_NOTARIZE=required`, so a release that cannot be notarized (for example, because no Developer ID signing certificate is configured) fails instead of shipping unnotarized.
- None set: `OPEN_COMPUTER_USE_NOTARIZE=auto` plus a `::notice::`. The release proceeds without notarization.
- Some but not all set: the step fails with an `::error::` naming the missing secret(s).

The secret values are passed as `env:` only to the "Build npm release artifacts" step, where the build script decodes the key itself.

### Submission and stapling

The script zips the bundle with `ditto`, then runs `xcrun notarytool submit --wait --timeout 30m --output-format json`. A submission still in progress after 30 minutes fails the build like any other non-accepted status. It reads stdout (JSON) and stderr separately and treats only `"status": "Accepted"` as success; any other status fails the build even when `notarytool` exits 0. On failure it prints the submission id and status and fetches `xcrun notarytool log <id>`. After acceptance, `xcrun stapler staple` is tried up to 3 times (waiting 10s, then 20s) to allow for ticket propagation. `xcrun stapler validate` is fatal, and `spctl -a -vvv -t exec` is printed as evidence only.

### Verification

After a notarized build, confirm the ticket is valid:

```bash
xcrun stapler validate "dist/Open Computer Use.app"
spctl -a -vvv -t exec "dist/Open Computer Use.app"
codesign -dvv "dist/Open Computer Use.app" 2>&1 | grep -E '^(Authority|Timestamp)='
```

A notarized bundle shows a `Timestamp=` line. A debug Developer ID build shows only `Signed Time=`.

## Local CI release (fallback when GitHub macOS runners are unavailable)

Use this when `package-npm` and `release-cursor-motion-dmg` in `release.yml` stay queued (no `macos-26` runner) and the run is cancelled. Local CI repeats those jobs on your Mac, then finishes what `publish-github-release` does. Run it from a detached worktree at the tag, never from a dirty checkout.

```bash
TAG=v0.3.12-vietairs.3; VER=${TAG#v}
git worktree add --detach .claude/worktrees/build-$VER "$TAG" && cd .claude/worktrees/build-$VER

# 1. Notes check (same as release-metadata)
node ./scripts/validate-github-release-notes.mjs --tag "$TAG"

# 2. package-npm job: build + sign + pack. Notarization is skipped unless the notary env vars are set.
export OPEN_COMPUTER_USE_CODESIGN_MODE=identity
export OPEN_COMPUTER_USE_CODESIGN_IDENTITY="Developer ID Application: <name> (<team>)"
export OPEN_COMPUTER_USE_NOTARIZE=skip
pnpm run npm:pack            # writes dist/release/{npm,github,npm-staging}

# 3. release-cursor-motion-dmg job
CURSOR_MOTION_CODESIGN_MODE=identity CURSOR_MOTION_CODESIGN_IDENTITY="$OPEN_COMPUTER_USE_CODESIGN_IDENTITY" \
  ./scripts/build-cursor-motion-dmg.sh --configuration release --arch universal --version "$VER"

# 4. publish-github-release job: same commands as the workflow
gh release create "$TAG" dist/release/github/* dist/release/cursor-motion/*.dmg \
  --title "$TAG" --notes-file "docs/releases/github/$TAG.md"
# release already exists: gh release upload "$TAG" <assets> --clobber && gh release edit "$TAG" --notes-file ...

# 5. npm publish from your own terminal (the CI OIDC route is not available locally)
node ./scripts/npm/publish-packages.mjs --skip-build --out-dir dist/release/npm-staging --tag latest
```

Rules:

- Cancel the CI run first (`gh run cancel <run-id>`) so CI and your Mac never publish the same version twice.
- Local CI has no build provenance attestation, and without notarization the app zip triggers Gatekeeper warnings. Say so in the release notes when you skip notarization.
- npm needs `NODE_AUTH_TOKEN` or OIDC. Without either, publish each tarball with your own login and one-time code (`npm publish dist/release/npm/<file>.tgz --access public --otp <code>`), or fix trusted publishing on npmjs.com.
- After step 4, run `gh release view "$TAG" --json assets,body,url` and `npm view @vietairs/open-computer-use version`.
- Remove the worktree after the release: `git worktree remove .claude/worktrees/build-$VER`.

## Debugging a release failure

### 1. Check the latest run first

```bash
gh run list -R vietairs/open-codex-computer-use --limit 10
gh run view -R vietairs/open-codex-computer-use <run-id> --log-failed
```

### 2. Focus on which category of error

- `release-metadata` failure
  - Run `node ./scripts/validate-github-release-notes.mjs --tag <tag>` locally first.
  - Check whether `docs/releases/github/<tag>.md` exists, whether the manifest version matches, whether the body contains CJK characters, and whether `Full Changelog` points at the current tag.
- `npm error 403 ... You cannot publish over the previously published versions`
  - Usually not a token permission issue; the staging package version is still the old one.
  - Check `plugin.json`'s `version` first, then check the actual `package.json` produced by the staging package.
- `npm error 404 Not Found - PUT https://registry.npmjs.org/<package>`
  - First confirm whether the target package's old version is still visible on the registry: `npm view <package> versions --json`.
  - The current publish script skips a package version that already exists before publishing, and does a short retry on publish failure; if GitHub Actions OIDC is available, it prefers `--provenance` trusted publishing, then falls back to `NODE_AUTH_TOKEN`. If a package was already partially published successfully before a tag re-push, re-running the same release will not abort just because that package already exists.
- `npm error need auth ... You need to authorize this machine using npm adduser`
  - If the log shows `GitHub Actions OIDC trusted publishing` was selected, check the npm CLI version in CI first; trusted publishing needs npm `11.5.1+`; the current release workflow's npm package job uses Node `24` and explicitly checks the npm version.
  - If the npm CLI version satisfies the requirement and this error still appears, it means the npmjs.com package side has not yet configured this GitHub repo / workflow file as a trusted publisher.
- Jobs stay queued with no runner, then cancel after about 15 minutes
  - No `macos-26` runner was available to the repo. Check Settings > Billing and Actions runner access, then either re-run the failed jobs or use "Local CI release".
- Build-stage failure
  - Check `Build npm release artifacts`, the architecture / archive checks in `package-github-release-assets.sh`, `Build Cursor Motion DMG`, or Swift compilation errors first.
- GitHub Release asset upload failure
  - Check the `publish-github-release` job first: confirm both upstream artifacts were uploaded, the tag exists, `GH_TOKEN` permissions are correct, and the downloaded asset paths match.
- Publish authentication failure
  - Check `.github/workflows/release.yml`, `scripts/npm/publish-packages.mjs`, and the npm trusted publishing / token fallback configuration.

## Current known boundaries

- `Open Computer Use` npm release artifacts still fall back to ad-hoc signing when `OPEN_COMPUTER_USE_CODESIGN_P12_BASE64` / `OPEN_COMPUTER_USE_CODESIGN_P12_PASSWORD` and related secrets are not configured; when configured, the workflow imports the `Developer ID Application` certificate first, then signs uniformly with that identity, and (with notary secrets also configured) notarizes and staples the app bundle.
- `Cursor Motion`'s current release asset reuses `OPEN_COMPUTER_USE_CODESIGN_*` to sign the app with `Developer ID Application` first; if `APPLE_NOTARY_API_KEY_P8_BASE64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER_ID`, `APPLE_DEVELOPER_TEAM_ID` are also configured, the workflow proceeds to notarize and staple the `.dmg`.
- If the signing secrets are missing, the workflow falls back to ad-hoc signing. If none of the notary secrets are set, notarization is skipped; a partial set fails the `package-npm` job.
- The direct-download app zip comes from the same `.app` the build script signs and notarizes: with Developer ID signing plus all notary secrets it is notarized and stapled, otherwise it is ad-hoc signed and not notarized, and no separate notarization step runs.
- The direct-download Linux / Windows CLI archives contain only the native CLI / MCP runtime; the Node adapter behind `ocu js` / `ocu repl` still ships through the npm packages.
- macOS direct download must keep the whole `.app` bundle; do not distribute `Contents/MacOS/OpenComputerUse` on its own, or the app-scoped permission identity cannot be reused reliably.
- The `open-computer-use` npm root package bundles six `os-arch` native artifacts, so the package size is larger than a macOS-only build; before releasing, confirm the staging package includes `dist/Open Computer Use.app`, `dist/linux/`, and `dist/windows/`, and confirm the launcher does not declare `optionalDependencies`.

## If the tag was already pushed wrong

If the remote tag already points at the wrong commit, delete the tag first, fix the version sources, then re-tag.

Delete locally:

```bash
git tag -d v0.1.14
```

Delete on the remote:

```bash
git push origin :refs/tags/v0.1.14
```

Once fixed, recreate and push the same-named tag.

## Documentation sync requirements

Every release must sync at least these three kinds of documents:

- `docs/releases/feature-release-notes.md`
- `docs/releases/github/vX.Y.Z.md`
- the matching release history under `docs/histories/`
- this `docs/releases/RELEASE_GUIDE.md`, if the release process itself changed

If a release surfaces a new process pitfall, do not just remember it in chat; add it to this document directly.
