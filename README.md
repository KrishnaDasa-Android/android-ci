# ci

One shared build system for all my Android apps: `KrishnaDasa-Android` org or `bharat1320`, public or private.
It makes signed debug APKs only. Every APK, from the cloud or a Mac, has the same signing key, so updates install over
each other.

| Build | How | Release |
|---|---|---|
| Cloud | Actions > **Build APK** > Run workflow, `gh workflow run build-apk.yml --ref <branch>`, or add the `build` label to a PR | `build-<branch>-<run>.<attempt>` |
| Mac | `scripts/mac-apk.sh`, run inside the app repo | `mac-<branch>-<timestamp>` |

Both run the unit tests first and keep only the newest release of each kind per branch. Pushes never build.

## Builds app
<https://krishnadasa-android.github.io/ci/app/> lists every repo that has `build-apk.yml`, with a **Build APK** button
and its releases. It is a web page that installs on Android: in Chrome, open it, then menu > **Add to Home screen** >
**Install**. Tap **Log in with GitHub** and sign in on GitHub's page.

The login needs an OAuth app and a Cloudflare Worker (set up once):
1. [OAuth app](https://github.com/organizations/KrishnaDasa-Android/settings/applications):
   `https://krishnadasa-android.github.io/ci/app/` as the callback URL, and **Expire user access tokens** off.
2. Cloudflare Worker `builds-relay`: the code of `relay/worker.js`, variable `CLIENT_ID` and secret `CLIENT_SECRET`.
   Enter the client secret in Cloudflare only.
3. Its address is in `docs/app/index.html`: the `relay` meta tag and `connect-src`.

The login can read and write all your repos (GitHub's `repo` scope). Revoke it in GitHub > Settings > Applications.

It is served by GitHub Pages: Settings > Pages > Deploy from a branch > `main`, folder `/docs`.

## Connect an app
On the Mac, inside the app repo, run `scripts/connect-app.sh`. It opens a PR with the workflow and the CLAUDE.md build
commands, sets the signing secrets and creates the `build` label. Merge the PR to turn on cloud builds. It is safe to run
again. **APKs of a public repo are public**, so it asks first.

Without the Mac (org repos only): copy `templates/build-apk.yml` to `.github/workflows/`, then run
Actions > **Provision repo** here with the repo name. That needs the `ORG_ADMIN_TOKEN` secret, described in
`.github/workflows/provision-repo.yml`.

## New app
1. Create a private repo from `KrishnaDasa-Android/android-template` ("Use this template").
2. Run `scripts/connect-app.sh` in it, or **Provision repo** from a phone.

## App settings
Apps need no signing code in Gradle: the key is passed through AGP's `android.injected.signing.*` properties, and a build
fails if any APK has a different certificate. `connect-app.sh` fills in these inputs of `build-apk.yml` when needed:

| Input | When |
|---|---|
| `working-directory` | The Gradle project is in a subfolder |
| `test-task` | The app has flavors, which have no `testDebugUnitTest` (e.g. `testFreeDebugUnitTest`), or `''` to skip tests |
| `assemble-task` | Something other than `assembleDebug` |
| `java-version` | The detected JDK is wrong |
| `google-services-path` | `google-services.json` is not in `app/` |

If the app needs `google-services.json` and it isn't committed, store it as the `GOOGLE_SERVICES_JSON_BASE64` secret.
Mac builds use the local file.

## Files
- `.github/workflows/build.yml`: the reusable cloud build that every app calls.
- `templates/build-apk.yml`: the caller workflow that goes into each app.
- `scripts/set-signing-secrets.sh`: sets only the secrets and label, for one or more repos. Secrets are per repo because
  GitHub Free doesn't pass org secrets to private repos.
- `scripts/install-global-rule.sh`: adds the Android rule to `~/.claude/CLAUDE.md` on a computer.
- `docs/app/`: the Builds app.
- `relay/worker.js`: the Cloudflare Worker for its GitHub login.
- `docs/cloud-setup.md`: the Claude Code cloud environment, with the cloud version of that rule.

The keystore lives only in `~/KrishnaDasa-Android-signing` on the Mac and in GitHub secrets. Never commit it.
