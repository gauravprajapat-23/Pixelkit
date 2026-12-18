#!/usr/bin/env bash
# Read-only: never runs Gradle/Flutter, accepts licenses, or produces an APK.
set -u
missing=0
check() {
  local label=$1
  shift
  if "$@"; then
    printf 'OK      %s\n' "$label"
  else
    printf 'MISSING %s\n' "$label"
    missing=$((missing + 1))
  fi
}

android_sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
java_bin=
if [[ -n ${JAVA_HOME:-} ]]; then
  java_bin=$JAVA_HOME/bin
elif command -v java >/dev/null 2>&1; then
  java_path=$(realpath "$(command -v java)" 2>/dev/null || true)
  if [[ -n $java_path ]]; then java_bin=${java_path%/*}; fi
fi

has_java_tool() { [[ -n $java_bin && -x $java_bin/$1 ]]; }
has_android_file() { [[ -n $android_sdk && -f $android_sdk/$1 ]]; }
has_android_program() { [[ -n $android_sdk && -x $android_sdk/$1 ]]; }
has_gradle() {
  local gradle_bin=${GRADLE_BIN:-}
  [[ -n $gradle_bin && -x $gradle_bin ]] || return 1
  local resolved
  resolved=$(realpath "$gradle_bin" 2>/dev/null) || return 1
  [[ $resolved == */gradle-9.5.0/bin/gradle ]]
}

check 'Java runtime' has_java_tool java
check 'Full JDK compiler (javac)' has_java_tool javac
check 'Full JDK archiver (jar)' has_java_tool jar
check 'JDK signing tools (keytool)' has_java_tool keytool
check 'Pinned Gradle 9.5.0 binary (set GRADLE_BIN)' has_gradle
check 'Android SDK API 36 platform' has_android_file platforms/android-36/android.jar
check 'Android SDK Build Tools 36.0.0 aapt2' has_android_program build-tools/36.0.0/aapt2
check 'Android SDK Build Tools 36.0.0 apksigner' has_android_program build-tools/36.0.0/apksigner
check 'Android SDK Build Tools 36.0.0 zipalign' has_android_program build-tools/36.0.0/zipalign
check 'Android SDK license file (presence only)' has_android_file licenses/android-sdk-license
check 'Flutter-pinned Android NDK 28.2.13676358' has_android_file ndk/28.2.13676358/source.properties
if (( missing > 0 )); then
  printf '%d local prerequisite checks missing. Plugin and variant configuration are not tested.\n' "$missing"
  exit 1
fi
printf '%s\n' 'Local file checks passed. Plugin resolution, license validity and Android configuration have not been tested.'
