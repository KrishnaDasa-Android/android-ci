# Shared by mac-apk.sh and connect-app.sh; sourced, not run. Works with macOS's bash 3.2 and BSD tools.
# shellcheck shell=bash

die() { echo "STOPPED: $*" >&2; exit 1; }

# owner/repo from the origin URL (https, ssh, or an ssh host alias).
repo_slug() {
  local url
  url=$(git remote get-url origin 2>/dev/null) || die "This repo has no 'origin' remote."
  url=${url%/}; url=${url%.git}
  echo "$url" | sed -E 's#^.*[:/]([^/:]+/[^/]+)$#\1#'
}

# Reads one `with:` input from a build-apk.yml. Fails if it isn't set, so '' can mean "skip".
workflow_input() { # <file> <input>
  local line
  line=$(grep -E "^ +$2:" "$1" 2>/dev/null | head -1) || return 1
  [ -n "$line" ] || return 1
  echo "$line" | sed -E "s/^ +$2: *//; s/ +#.*$//" | sed -E "s/^'(.*)'$/\1/; s/^\"(.*)\"$/\1/"
}

# The committed folder that holds both the Gradle wrapper and a settings file, relative to the repo root.
find_gradle_dir() { # <repo root>
  local d found='' count=0
  while IFS= read -r d; do
    d=$(dirname "$d")
    if [ -f "$1/$d/settings.gradle" ] || [ -f "$1/$d/settings.gradle.kts" ]; then
      found="$found$d"$'\n'; count=$((count + 1))
    fi
  done < <(git -C "$1" ls-files -- gradlew '*/gradlew')
  [ $count -gt 0 ] || die "No Gradle project found (a committed gradlew next to settings.gradle)."
  [ $count -eq 1 ] || die "Several Gradle projects found. Choose one with GRADLE_DIR=<folder>:"$'\n'"$found"
  printf '%s' "${found%$'\n'}"
}

# Same rule as build.yml: at least JDK 17, or whatever higher version the Gradle files ask for.
use_jdk() { # <gradle dir>
  local need home
  need=$(cd "$1" && { echo 17; git ls-files | grep -E '\.gradle(\.kts)?$|\.toml$|^(buildSrc|build-logic)/.*\.kt$' | tr '\n' '\0' | xargs -0 grep -hoE \
    '(jvmToolchain\(|JavaLanguageVersion\.of\() *[0-9]+|JavaVersion\.VERSION_[0-9]+|JVM_[0-9]+|jvmTarget *= *"[0-9]+' 2>/dev/null \
    | grep -oE '[0-9]+$' || true; } | sort -n | tail -1)
  if [ -x /usr/libexec/java_home ]; then
    home=$(/usr/libexec/java_home -F -v "$need" 2>/dev/null) || home=''
    if [ -z "$home" ] && [ -x "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java" ]; then
      home="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
    fi
    [ -n "$home" ] || home=$(/usr/libexec/java_home -F -v "$need+" 2>/dev/null) || home=''
  else
    home=${JAVA_HOME:-}
  fi
  [ -n "$home" ] || die "JDK $need not found. Install it, for example: brew install --cask temurin@$need"
  export JAVA_HOME="$home"
}

use_android_sdk() {
  export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
  [ -d "$ANDROID_HOME" ] || die "Android SDK not found at $ANDROID_HOME. Set ANDROID_HOME."
}

# Runs the project's Gradle wrapper. Starting its jar directly lets run_gradle_signed pass property names with dots,
# which some shells drop from the environment when they run ./gradlew.
run_gradle() { # <gradle dir> <args...>
  local dir=$1; shift
  [ -f "$dir/gradle/wrapper/gradle-wrapper.jar" ] || die "$dir/gradle/wrapper/gradle-wrapper.jar is missing."
  # shellcheck disable=SC2086 # the *_OPTS are lists of flags
  (cd "$dir" && "${GRADLE_LAUNCH[@]:-env}" "$JAVA_HOME/bin/java" ${JAVA_OPTS:-} ${GRADLE_OPTS:-} \
    -cp gradle/wrapper/gradle-wrapper.jar org.gradle.wrapper.GradleWrapperMain "$@")
}
