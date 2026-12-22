# Claude Code cloud environment for Android

Use one environment for all Android repos. To set it up, open claude.ai/code, use the environment
selector under the message box, then Add (or edit) environment. Fill in the three fields below.

The VM runs Ubuntu 24.04 (x86_64), and the setup script runs as root. Its result is snapshotted and reused, as long as
the script finishes in about 5 minutes. A change to the script or the allowed domains rebuilds the snapshot.

## 1. Network access

Choose **Limited** and keep **Allow package managers** checked. The default list already covers Maven Central,
`maven.google.com`, `services.gradle.org`, `plugins.gradle.org`, `plugins-artifacts.gradle.org` and Ubuntu apt.
Add these to **Allowed domains**, one per line:

```
dl.google.com
jitpack.io
github.com
*.githubusercontent.com
downloads.gradle.org
```

| Domain | Why |
|---|---|
| `dl.google.com` | Android command-line tools, SDK packages, and the `google()` Maven repo (`maven.google.com` redirects here) |
| `jitpack.io` | MyExplorer's JitPack dependencies |
| `github.com`, `*.githubusercontent.com` | the Gradle wrapper (`services.gradle.org/distributions` redirects to GitHub releases), plus git and `gh` |
| `downloads.gradle.org` | older Gradle distribution links |

## 2. Environment variables

```
ANDROID_HOME=/opt/android-sdk
ANDROID_SDK_ROOT=/opt/android-sdk
```

- **JDK:** Gradle runs on the image's JDK 21. The setup script also installs 17, which CI uses, and 25, which
  MyExplorer's Gradle daemon asks for. To build with 17 in a session, run `export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64` first.
- **No secrets needed:** builds in a session sign with the default debug key; only CI has the shared key. Don't put the
  keystore or its passwords here.

## 3. Setup script

It writes the Android rule to `~/.claude/CLAUDE.md`, then installs the JDK and SDK. Keep it under about 3.8 KB: a Claude
session can't save a longer one for you.

`PACKAGES` covers the org's repos (MyExplorer: 37.2 / 37.0.0, TallyView and Window: 35). Add an entry when a repo moves
to a new compileSdk; AGP would also download a missing one on first build.

```bash
#!/usr/bin/env bash
set -euo pipefail

# Android rule: replaces only the part between the markers
rules="$HOME/.claude/CLAUDE.md"
mkdir -p "$(dirname "$rules")"; touch "$rules"
sed -i '/<!-- android-ci:start -->/,/<!-- android-ci:end -->/d' "$rules"
cat >> "$rules" <<'RULE'
<!-- android-ci:start -->
Every Android project uses KrishnaDasa-Android/ci for builds. At the start of work, check for
.github/workflows/build-apk.yml. If it is missing, tell me and offer a PR that adds it from templates/build-apk.yml in
KrishnaDasa-Android/ci (public), with `working-directory` if the Gradle project is in a subfolder. Create new Android
repos as private in the KrishnaDasa-Android org from android-template unless I say otherwise, and connect them before
writing features. Never write a separate build workflow.
- "cloud build" = push the branch, run build-apk.yml on it, wait for the run, and give me the release link.
- "mac build" needs my Mac: tell me to ask for it in a session there.
- If a build fails with "Signing secrets missing", tell me to run "Provision repo" in KrishnaDasa-Android/ci > Actions
  with the repo name. That only works for org repos; for a bharat1320 repo, tell me to run connect-app.sh on my Mac.
  Never ask for the keystore or its passwords, and never put them in a cloud session.
<!-- android-ci:end -->
RULE

SDK=/opt/android-sdk
PACKAGES=(platform-tools "platforms;android-35" "platforms;android-36" "platforms;android-37.2"
  "build-tools;35.0.0" "build-tools;36.0.0" "build-tools;37.0.0")

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq openjdk-{17,21,25}-jdk-headless unzip curl ca-certificates >/dev/null
for t in java javac; do update-alternatives --set $t /usr/lib/jvm/java-21-openjdk-amd64/bin/$t; done
export JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64

# Java ignores HTTPS_PROXY, so give Gradle and sdkmanager the proxy
cat > /usr/local/bin/android-proxy-sync <<'SYNC'
#!/usr/bin/env bash
set -euo pipefail
props="${GRADLE_USER_HOME:-$HOME/.gradle}/gradle.properties"
mkdir -p "$(dirname "$props")"; touch "$props"
sed -i '/^systemProp\.http[s]\?\.\(proxy\|nonProxy\)/d' "$props"
url="${HTTPS_PROXY:-${https_proxy:-}}"
[ -n "$url" ] || { echo "No HTTPS_PROXY; Gradle proxy settings cleared."; exit 0; }
hostport="${url#*://}"; hostport="${hostport%%/*}"
creds=""; case "$hostport" in *@*) creds="${hostport%@*}"; hostport="${hostport#*@}";; esac
host="${hostport%:*}"; port="${hostport##*:}"
nop="$(echo "${NO_PROXY:-${no_proxy:-localhost,127.0.0.1}}" | tr ',' '|')"
for p in http https; do
  k="systemProp.$p"
  printf '%s\n' "$k.proxyHost=$host" "$k.proxyPort=$port" "$k.nonProxyHosts=$nop"
  [ -z "$creds" ] || printf '%s\n' "$k.proxyUser=${creds%%:*}" "$k.proxyPassword=${creds#*:}"
done >> "$props"
echo "Gradle proxy: $host:$port"
SYNC
chmod +x /usr/local/bin/android-proxy-sync
android-proxy-sync

opts=""
if [ -n "${HTTPS_PROXY:-${https_proxy:-}}" ]; then
  hp="${HTTPS_PROXY:-$https_proxy}"; hp="${hp#*://}"; hp="${hp%%/*}"; hp="${hp#*@}"
  opts="--proxy=http --proxy_host=${hp%:*} --proxy_port=${hp##*:}"
fi

if [ ! -x "$SDK/cmdline-tools/latest/bin/sdkmanager" ]; then
  tmp=$(mktemp -d)
  curl -fsSL "https://dl.google.com/android/repository/commandlinetools-linux-17093898_latest.zip" -o "$tmp/tools.zip"
  mkdir -p "$SDK/cmdline-tools"
  unzip -q "$tmp/tools.zip" -d "$tmp"
  rm -rf "$SDK/cmdline-tools/latest"
  mv "$tmp/cmdline-tools" "$SDK/cmdline-tools/latest"
  rm -rf "$tmp"
fi

sdkmanager="$SDK/cmdline-tools/latest/bin/sdkmanager"
yes | "$sdkmanager" --sdk_root="$SDK" $opts --licenses >/dev/null || true
"$sdkmanager" --sdk_root="$SDK" $opts --install "${PACKAGES[@]}" >/dev/null

echo "Android toolchain ready: $("$JAVA_HOME/bin/java" -version 2>&1 | head -1), SDK at $SDK"
```

## In a session

- Build and test: `./gradlew testDebugUnitTest assembleDebug`. Each repo's CLAUDE.md gives its exact command.
- If Gradle can't download anything (connect timeouts or 403 errors), run `android-proxy-sync` and retry. The
  snapshot may hold an older proxy address. If the host is blocked, the error names it: add it to
  **Allowed domains**.
- `local.properties` must not be committed. If a repo has one with a laptop `sdk.dir`, delete it and let
  `ANDROID_HOME` take over.
- A session can't install APKs on your phone. Run the **Build APK** workflow, or add the `build` label to the PR,
  then download the APK from the pre-release.

## New app repo

See [New app](../README.md#new-app) in the README.
