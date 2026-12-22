#!/usr/bin/env bash
# "Mac build": tests and builds the current branch on this computer, signs it with the same key as the cloud build,
# and publishes the APK as pre-release mac-<branch>-<timestamp>. Only the newest one per branch is kept.
# Usage: run it from inside any app repo.  <path to ci>/scripts/mac-apk.sh
# Optional: SIGNING_DIR (default ~/KrishnaDasa-Android-signing), GRADLE_DIR, TEST_TASK, ASSEMBLE_TASK.
# Tasks and folder default to the repo's build-apk.yml, so Mac and cloud build the same thing.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=scripts/lib.sh
source "$here/lib.sh"

root=$(git rev-parse --show-toplevel 2>/dev/null) || die "Run this inside an app repo."
cd "$root"
slug=$(repo_slug)
branch=$(git symbolic-ref --quiet --short HEAD) || die "No branch is checked out (detached HEAD)."
sha=$(git rev-parse HEAD)

# The release must match a commit on GitHub, so nothing uncommitted or unpushed may go into the APK.
[ -z "$(git status --porcelain)" ] || { git status --short >&2; die "Commit or stash these changes first."; }
git fetch --quiet origin "+refs/heads/$branch:refs/remotes/origin/$branch" 2>/dev/null \
  || die "Can't fetch branch '$branch' from GitHub. If it was never pushed: git push -u origin $branch"
git merge-base --is-ancestor HEAD "refs/remotes/origin/$branch" || die "Unpushed commits on '$branch'. Run: git push"
[ "$sha" = "$(git rev-parse "refs/remotes/origin/$branch")" ] || echo "Note: GitHub has newer commits on '$branch'; building your older copy."

wf=.github/workflows/build-apk.yml
gdir=${GRADLE_DIR:-$(workflow_input $wf working-directory || find_gradle_dir "$root")}
[ -f "$gdir/gradlew" ] || die "No gradlew in '$gdir'."
test_task=${TEST_TASK-$(workflow_input $wf test-task || echo testDebugUnitTest)}
assemble_task=${ASSEMBLE_TASK:-$(workflow_input $wf assemble-task || echo assembleDebug)}

signing_dir=${SIGNING_DIR:-$HOME/KrishnaDasa-Android-signing}
[ -f "$signing_dir/signing.jks" ] && [ -f "$signing_dir/signing.env" ] || die "signing.jks and signing.env not found in $signing_dir."
# shellcheck disable=SC1091
source "$signing_dir/signing.env"
export SIGNING_STORE_FILE="$signing_dir/signing.jks" SIGNING_STORE_PASSWORD SIGNING_KEY_ALIAS SIGNING_KEY_PASSWORD

use_jdk "$gdir"
use_android_sdk
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
"$JAVA_HOME/bin/keytool" -exportcert -keystore "$SIGNING_STORE_FILE" -storepass:env SIGNING_STORE_PASSWORD \
  -alias "$SIGNING_KEY_ALIAS" -file "$tmp/cert.der" >/dev/null 2>&1 || die "Can't open the keystore with the values in signing.env."
want=$(shasum -a 256 < "$tmp/cert.der" | cut -d' ' -f1)

# Old debug APKs would otherwise be published too, for example from a flavor that no longer exists.
find "$gdir" -path '*/build/outputs/apk/*' -not -path '*/.claude/*' -type d -name debug -prune -exec rm -rf {} +

# Same AGP properties as build.yml. perl sets them because bash can't export names with dots; the passwords stay in the
# environment, never in a command line or file.
# shellcheck disable=SC2016 # perl variables
GRADLE_LAUNCH=(perl -e '
  my %p = ("store.file" => "STORE_FILE", "store.password" => "STORE_PASSWORD", "key.alias" => "KEY_ALIAS", "key.password" => "KEY_PASSWORD");
  $ENV{"ORG_GRADLE_PROJECT_android.injected.signing.$_"} = delete $ENV{"SIGNING_$p{$_}"} for keys %p;
  exec @ARGV or die "Cannot start java: $!\n";')
echo "Building $slug, branch $branch, commit ${sha:0:7} (${test_task:-no tests}, $assemble_task)..."
log="${TMPDIR:-/tmp}/mac-apk-${slug//\//-}.log"
# shellcheck disable=SC2086 # tasks may be a list
if ! run_gradle "$gdir" $test_task $assemble_task --console=plain > "$log" 2>&1; then
  grep -E '^e: |error:|FAILED|What went wrong' -A3 "$log" | head -40 >&2 || tail -20 "$log" >&2
  die "Build failed. Full log: $log"
fi
[ "$sha" = "$(git rev-parse HEAD)" ] || die "HEAD moved during the build, so the APK may not match $sha. Run it again."

find "$gdir" -path '*/build/outputs/apk/*' -name '*.apk' -not -path '*/.claude/*' -path '*/debug/*' \
  -not -path '*/androidTest/*' -not -path '*baselineprofile*' -not -path '*benchmark*' | sort > "$tmp/apks"
[ -s "$tmp/apks" ] || die "The build made no APK."
apksigner=$(find "$ANDROID_HOME/build-tools" -name apksigner | sort -V | tail -1)
[ -n "$apksigner" ] || die "apksigner not found in $ANDROID_HOME/build-tools."
files=()
while IFS= read -r apk; do
  "$apksigner" verify --print-certs "$apk" > "$tmp/certs" 2>&1 || die "$apk is not signed correctly."
  grep -qi "certificate SHA-256 digest: $want" "$tmp/certs" || die "$apk is not signed with the shared key."
  name=$(basename "$apk")
  # A release can't hold two files of one name, e.g. phone/app and tv/app both building app-debug.apk.
  if [ "$(sed 's#.*/##' "$tmp/apks" | grep -cxF "$name")" -gt 1 ]; then
    module=${apk#"$gdir"/}; module=${module%%/build/outputs/*}
    cp "$apk" "$tmp/${module//\//-}-$name"; apk="$tmp/${module//\//-}-$name"
  fi
  files+=("$apk")
done < "$tmp/apks"

safe=${branch//[^A-Za-z0-9._-]/-}
tag="mac-$safe-$(date +%Y%m%d-%H%M%S)"
gh release create "$tag" "${files[@]}" --repo "$slug" --prerelease --target "$sha" --title "Mac build $safe" \
  --notes "Branch \`$branch\`, commit $sha. Built on a Mac." >/dev/null

# The notes name the exact branch, because a/b and a-b share a tag prefix.
# shellcheck disable=SC2016 # env.BRANCH is read by jq
BRANCH="$branch" gh api --paginate "repos/$slug/releases?per_page=100" \
  --jq '.[] | select(.prerelease and ((.body // "") | startswith("Branch `" + env.BRANCH + "`,"))) | .tag_name' > "$tmp/tags"
while IFS= read -r old; do
  case $old in "$tag") continue ;; mac-"$safe"-*) gh release delete "$old" --repo "$slug" --yes --cleanup-tag >/dev/null ;; esac
done < "$tmp/tags"

echo "${test_task:+Tests passed. }${#files[@]} APK(s) signed with the shared key."
echo "https://github.com/$slug/releases/tag/$tag"
