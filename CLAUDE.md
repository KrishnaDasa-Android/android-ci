# CLAUDE.md

The shared build system for all the Android apps: one reusable workflow for cloud builds and scripts for Mac builds,
both making signed debug APKs with the same key. `README.md` explains how it is used; read it first.

This is not an Android project, so don't add `.github/workflows/build-apk.yml` here.

## Layout
- `.github/workflows/build.yml`: the reusable cloud build that every app calls.
- `.github/workflows/provision-repo.yml`: sets an org repo's signing secrets and `build` label.
- `templates/build-apk.yml`: the caller workflow copied into each app.
- `scripts/`: `mac-apk.sh`, `connect-app.sh` and their shared `lib.sh`, plus secret and global-rule setup.
- `docs/app/`: the Builds web app, plain HTML and JS with no build step. GitHub Pages serves `docs/` from `main`.
- `relay/worker.js`: the Cloudflare Worker that passes the app's GitHub device login through; deployed by hand.
- `docs/cloud-setup.md`: the Claude Code cloud environment for Android repos.

## Rules
- **This repo is public.** Never commit the keystore, passwords, tokens or `google-services.json`.
- **`main` is live.** Apps call `build.yml@main`, so a merge changes every app's next build. Keep its inputs and secret
  names compatible with callers that are already in app repos.
- Cloud and Mac builds must stay alike: a change to signing, task defaults, JDK detection, APK selection or release
  cleanup in `build.yml` usually needs the same change in `mac-apk.sh` or `lib.sh`.
- The Android rule for Claude is written twice: `scripts/install-global-rule.sh` (Mac) and `docs/cloud-setup.md`
  (cloud). `connect-app.sh` also writes build commands into each app's `CLAUDE.md`. Keep them consistent.
- The cloud setup script in `docs/cloud-setup.md` must stay under about 3.8 KB.
- The scripts must run with macOS's bash 3.2 and BSD tools.
- Builds are manual, to save Actions minutes. Don't add push triggers.

## Checking changes
There are no tests or CI for this repo itself. Run `bash -n` (and `shellcheck`, if installed) on changed scripts, and
say what was not run end to end. Try app changes in a
browser with `api.github.com` mocked.
