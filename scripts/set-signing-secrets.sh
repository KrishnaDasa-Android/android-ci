#!/usr/bin/env bash
# Sets the four signing secrets on one or more repos (org-level secrets don't reach private repos on GitHub Free).
# Usage: scripts/set-signing-secrets.sh <keystore-dir> <owner/repo> [<owner/repo>...]
# <keystore-dir> holds signing.jks and signing.env (SIGNING_STORE_PASSWORD, SIGNING_KEY_ALIAS, SIGNING_KEY_PASSWORD).
# Values go to gh through stdin, so they never appear in argv or the terminal.
set -euo pipefail
dir=${1:?keystore dir}; shift
[ $# -gt 0 ] || { echo "Name at least one owner/repo" >&2; exit 1; }
# shellcheck disable=SC1091
source "$dir/signing.env"
for repo in "$@"; do
  base64 < "$dir/signing.jks" | tr -d '\n' | gh secret set SIGNING_KEYSTORE_BASE64 -R "$repo"
  printf '%s' "$SIGNING_STORE_PASSWORD" | gh secret set SIGNING_STORE_PASSWORD -R "$repo"
  printf '%s' "$SIGNING_KEY_ALIAS"      | gh secret set SIGNING_KEY_ALIAS -R "$repo"
  printf '%s' "$SIGNING_KEY_PASSWORD"   | gh secret set SIGNING_KEY_PASSWORD -R "$repo"
  gh label create build -R "$repo" --color 0E8A16 --description "Build a signed debug APK" --force >/dev/null
  echo "$repo: signing secrets and build label set"
done
