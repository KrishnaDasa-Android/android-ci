#!/usr/bin/env bash
# Adds the Android build rule to ~/.claude/CLAUDE.md on this computer, with the real path of these scripts.
# Only the part between the markers is replaced; everything else in the file is kept. Safe to run again, and needed
# after moving this folder. Cloud sessions get their own version from docs/cloud-setup.md.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC2088 # a literal ~ for the docs
case $here in "$HOME"/*) here="~/${here#"$HOME"/}" ;; esac
file="$HOME/.claude/CLAUDE.md"
mkdir -p "$(dirname "$file")"; touch "$file"
# An unmatched marker would make the replacement below cut away your own text.
[ "$(grep -c 'android-ci:start' "$file")" = "$(grep -c 'android-ci:end' "$file")" ] || { echo "STOPPED: fix the android-ci markers in $file first." >&2; exit 1; }
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
awk '/<!-- android-ci:start -->/ {skip = 1} !skip {print} /<!-- android-ci:end -->/ {skip = 0}' "$file" > "$tmp"
cat >> "$tmp" <<EOF
<!-- android-ci:start -->
Every Android project uses KrishnaDasa-Android/ci for builds. At the start of work, check for .github/workflows/build-apk.yml. If it is missing, tell me and offer to run connect-app.sh. Create new Android repos as private in the KrishnaDasa-Android org from android-template unless I say otherwise, clone them into ~/AndroidStudioProjects, and connect them before writing features. Never write a separate build workflow.
- Connect a repo: \`$here/connect-app.sh\`, run inside it. If it is public, ask me before using \`--public-ok\`.
- "mac build": \`$here/mac-apk.sh\`, run inside the app repo, then give me the link.
- "cloud build": run build-apk.yml on the current branch, wait for it, then give me the release link.
<!-- android-ci:end -->
EOF
cat "$tmp" > "$file"
echo "Android rule written to $file, using the scripts in $here"
