# Release Guide

Null Mode for Mac ships as a DMG signed with Developer ID and notarized by
Apple, attached to a GitHub release. The website
([nullmode.app](https://nullmode.app)) lives in the iPhone app repository and
links straight to the latest DMG.

## One-time setup

- A "Developer ID Application" certificate in your login keychain.
- Notarization credentials saved as a keychain profile:

```bash
xcrun notarytool store-credentials notary
```

## Standard release flow

1. Make sure everything passes:

```bash
swift test
swift build -c release
```

2. Merge your changes into `main` through a PR.

3. Build the signed, notarized DMG locally:

```bash
VERSION=1.0.1 ./scripts/build_dmg.sh
```

`build_dmg.sh` finds the Developer ID certificate in the keychain, signs with
the hardened runtime, submits to Apple with the `notary` profile and staples
the ticket. It writes `dist/NullMode-<version>.dmg` and `dist/SHA256SUMS`.
Environment variables: `SIGN_IDENTITY`, `NOTARY_PROFILE`, `SKIP_NOTARIZE=1`.

4. Create the release and upload the DMG twice: once with the version in the
name, and once as `NullMode.dmg`:

```bash
cp dist/NullMode-1.0.1.dmg dist/NullMode.dmg
gh release create v1.0.1 dist/NullMode-1.0.1.dmg dist/NullMode.dmg dist/SHA256SUMS \
  --title "Null Mode 1.0.1" --notes "…"
```

The download buttons on nullmode.app and in the README point to
`releases/latest/download/NullMode.dmg`. That link always serves the
`NullMode.dmg` of the latest release, so every release needs that file or the
buttons break.

## The `Release` workflow

Pushing a `v*` tag also runs `.github/workflows/release.yml`. It runs the test
suite, builds an **ad-hoc signed** DMG plus an SBOM, and attaches them to a
**draft** release. CI has no Developer ID certificate, so don't publish that
DMG. Upload the locally built, notarized one instead.
