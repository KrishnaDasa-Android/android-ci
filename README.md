# ci

Shared, manually triggered APK builds for KrishnaDasa-Android repos.

- `.github/workflows/build.yml`: the reusable workflow. It reads the JDK and compileSdk from the caller's Gradle
  files, runs unit tests and `assembleDebug` signed with the shared key, then publishes the APK as a
  pre-release `build-<branch>-<run>.<attempt>`. Older pre-releases from that branch are deleted.
  Apps need no signing code: the key is passed through AGP's `android.injected.signing.*` properties, and the
  build fails if any APK ends up with a different certificate. Apps with flavors must set `test-task`
  (e.g. `testFreeDebugUnitTest`), because Gradle has no `testDebugUnitTest` for them.
- `templates/build-apk.yml`: the caller workflow. Copy it to `.github/workflows/` in each app repo.
  It runs from the Actions tab, `gh workflow run build-apk.yml --ref <branch>`, or when the `build`
  label is added to a PR.
- `.github/workflows/provision-repo.yml`: run it from the Actions tab with a repo name. It copies the
  SIGNING_* secrets into that repo and creates the `build` label. It needs the `ORG_ADMIN_TOKEN` secret.
- `scripts/set-signing-secrets.sh`: the same thing run from a computer that has the keystore.
- `docs/cloud-setup.md`: the Claude Code cloud environment (network, env vars, setup script).

Secrets are set per repo because GitHub Free doesn't pass org secrets to private repos.
Optional per-repo secret: `GOOGLE_SERVICES_JSON_BASE64`.
