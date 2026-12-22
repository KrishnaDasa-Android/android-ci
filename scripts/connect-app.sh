#!/usr/bin/env bash
# Connects an Android repo to the shared builds: opens a PR with build-apk.yml and the CLAUDE.md build commands, sets the
# signing secrets and creates the "build" label. Works for any account you can push to. Safe to run again.
# Usage: run it from inside the app repo.  <path to ci>/scripts/connect-app.sh [--public-ok]
#   --public-ok  you accept that a public repo's APKs are public (needed when nobody can answer the question)
# Optional: SIGNING_DIR (default ~/KrishnaDasa-Android-signing), GRADLE_DIR, TEST_TASK (written to build-apk.yml).
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=scripts/lib.sh
source "$here/lib.sh"
public_ok=''
case "${1:-}" in '') ;; --public-ok) public_ok=1 ;; *) die "Unknown option: $1" ;; esac

root=$(git rev-parse --show-toplevel 2>/dev/null) || die "Run this inside an app repo."
cd "$root"
slug=$(repo_slug)
info=$(gh api "repos/$slug" --jq '[.full_name, .visibility, .default_branch, (.permissions.push|tostring)] | join(" ")') \
  || die "gh can't open $slug. Check the origin URL and 'gh auth status'."
read -r slug visibility base can_push <<< "$info"
[ "$can_push" = true ] || die "Your GitHub login can't push to $slug."
signing_dir=${SIGNING_DIR:-$HOME/KrishnaDasa-Android-signing}
[ -f "$signing_dir/signing.jks" ] && [ -f "$signing_dir/signing.env" ] || die "signing.jks and signing.env not found in $signing_dir."

if [ "$visibility" = public ] && [ -z "$public_ok" ]; then
  echo "WARNING: $slug is PUBLIC. Anyone can download every APK built from it."
  [ -t 0 ] || die "Ask the owner first. If they agree, run again with --public-ok."
  read -r -p "Connect it anyway? Type yes: " answer
  [ "$answer" = yes ] || die "Nothing was changed."
fi

# Work in a temporary worktree of the default branch, so your own checkout and uncommitted work stay untouched.
git fetch --quiet origin "+refs/heads/$base:refs/remotes/origin/$base" || die "Can't fetch '$base' from GitHub."
tmp=$(mktemp -d)
cleanup() { cd "$root"; git worktree remove --force "$tmp/app" >/dev/null 2>&1 || true; rm -rf "$tmp"; }
trap cleanup EXIT
git worktree add --quiet --detach "$tmp/app" "refs/remotes/origin/$base"
cd "$tmp/app"

wf=.github/workflows/build-apk.yml
if grep -q 'KrishnaDasa-Android/ci/' "$wf" 2>/dev/null && [ -z "$(git ls-files -- gradlew '*/gradlew')" ]; then
  gdir=''  # Fresh from android-template: it has the workflow, but no Gradle project yet.
else
  gdir=${GRADLE_DIR:-$(find_gradle_dir "$tmp/app")}
  [ -f "$gdir/gradlew" ] || die "No gradlew in '$gdir' on '$base'."
fi
gradle_files() { [ -z "$gdir" ] || git ls-files -- "$gdir" | grep -E '\.gradle(\.kts)?$'; }

# Google Services: which module uses the plugin, if any. The root file only declares it ("apply false").
gs_module=''
while IFS= read -r f; do
  used=$(grep -vE 'apply false|^ *//' "$f" || true)
  if grep -qiE 'com\.google\.gms\.google-services|plugins\.(google\.?services|google\.gms|gms)' <<< "$used"; then
    gs_module=$(dirname "$f"); break
  fi
done < <(gradle_files)
gs_path=''
if [ -n "$gs_module" ]; then gs_path="$gs_module/google-services.json"; [ "$gdir" = . ] || gs_path=${gs_path#"$gdir"/}; fi

if grep -q 'KrishnaDasa-Android/ci/' "$wf" 2>/dev/null; then
  echo "build-apk.yml: already connected on '$base'."
else
  [ ! -f "$wf" ] || echo "build-apk.yml: the existing one doesn't use the shared builds; the PR replaces it."
  with=''
  [ "$gdir" = . ] || with="$with      working-directory: $gdir"$'\n'
  if [ -n "${TEST_TASK:-}" ]; then
    with="$with      test-task: $TEST_TASK"$'\n'
  elif gradle_files | tr '\n' '\0' | xargs -0 grep -qE '^[^/]*productFlavors'; then
    # With flavors there is no testDebugUnitTest, so ask Gradle for the real task names.
    echo "This app has flavors; asking Gradle for its test tasks (can take a few minutes)..."
    use_jdk "$gdir"; use_android_sdk
    run_gradle "$gdir" -q tasks --all --console=plain > "$tmp/tasks" 2> "$tmp/tasks.err" || { tail -20 "$tmp/tasks.err" >&2; die "Gradle can't list this project's tasks."; }
    tests=$(sed -nE 's/^([^ ]*:)?(test[A-Za-z0-9]*DebugUnitTest)( .*)?$/\2/p' "$tmp/tasks" | sort -u | tr '\n' ' ')
    [ -n "$tests" ] || die "Found no debug unit test tasks."
    with="$with      test-task: ${tests% }"$'\n'
  fi
  if [ -n "$gs_path" ] && [ "$gs_path" != app/google-services.json ]; then with="$with      google-services-path: $gs_path"$'\n'; fi
  mkdir -p .github/workflows
  while IFS= read -r line; do
    printf '%s\n' "$line"
    case $line in *"uses: KrishnaDasa-Android/ci/"*) [ -z "$with" ] || printf '    with:\n%s' "$with" ;; esac
  done < "$here/../templates/build-apk.yml" > "$tmp/build-apk.yml"
  cp "$tmp/build-apk.yml" "$wf"
fi

if ! grep -q 'mac-apk\.sh' CLAUDE.md 2>/dev/null; then
  mac_apk="$here/mac-apk.sh"
  # shellcheck disable=SC2088 # a literal ~ for the docs
  case $mac_apk in "$HOME"/*) mac_apk="~/${mac_apk#"$HOME"/}" ;; esac
  [ ! -s CLAUDE.md ] || printf '\n' >> CLAUDE.md
  cat >> CLAUDE.md <<EOF
## APK builds
- "mac build" = commit and push, run \`$mac_apk\` from this repo, and give the release link it prints.
- "cloud build" = push, run \`gh workflow run build-apk.yml --ref <current branch>\`, wait for that run to finish, and give
  the link to its release \`build-<branch>-<run>.<attempt>\`. If it fails, give the error instead.
- Both sign debug APKs with the same shared key. Never write a separate build workflow.
EOF
fi

git add .github/workflows/build-apk.yml CLAUDE.md
# CI runs ./gradlew, which needs the executable bit.
[ -z "$gdir" ] || git update-index --chmod=+x "$gdir/gradlew"

echo "Setting the signing secrets and build label on $slug..."
"$here/set-signing-secrets.sh" "$signing_dir" "$slug"

if git diff --cached --quiet; then
  echo "Nothing to change in the files: $slug is already connected."
else
  branch=ci/connect-builds
  pr=$(gh pr list --repo "$slug" --head "$branch" --state open --json url --jq '.[0].url // ""')
  if [ -n "$pr" ]; then
    echo "The PR is already open: $pr"
  else
    # Left over from an earlier, closed PR: use a new name instead of overwriting it.
    if [ -n "$(git ls-remote origin "refs/heads/$branch")" ]; then branch="$branch-$(date +%Y%m%d-%H%M%S)"; fi
    git commit --quiet -m "Connect to the shared APK builds"
    git push --quiet origin "HEAD:refs/heads/$branch"
    pr=$(gh pr create --repo "$slug" --base "$base" --head "$branch" --title "Connect to the shared APK builds" \
      --body "Adds the manual **Build APK** workflow, which calls \`KrishnaDasa-Android/ci\`, and the \"mac build\" and \"cloud build\" commands in CLAUDE.md. Signing needs no Gradle changes. Cloud builds work once this is merged into \`$base\`.")
    echo "PR: $pr"
  fi
fi

repo_secrets=$(gh secret list --repo "$slug")
if [ -n "$gs_path" ] && [ -z "$(git ls-files -- "$gs_module/google-services.json" "$gs_module/src/*google-services.json")" ] \
  && ! grep -q '^GOOGLE_SERVICES_JSON_BASE64' <<< "$repo_secrets"; then
  echo "WARNING: this app needs google-services.json, which is not in the repo or its secrets, so cloud builds will fail."
  echo "Download it from the Firebase console if you don't have it, then run:"
  printf '%s\n' "  base64 < $gs_module/google-services.json | tr -d '\n' | gh secret set GOOGLE_SERVICES_JSON_BASE64 -R $slug"
fi
