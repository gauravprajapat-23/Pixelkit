#!/usr/bin/env bash
# Exercises reporting without invoking any of the fabricated binaries.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
export JAVA_HOME="$fixture/java"
export ANDROID_HOME="$fixture/android"
export GRADLE_BIN="$fixture/gradle-9.5.0/bin/gradle"
export TOOL_CALLED="$fixture/unexpected-execution"

make_fake_tool() {
  mkdir -p "$(dirname "$1")"
  cat > "$1" <<'TOOL'
#!/usr/bin/env bash
: > "$TOOL_CALLED"
exit 41
TOOL
  chmod +x "$1"
}
for tool in java javac jar keytool; do make_fake_tool "$JAVA_HOME/bin/$tool"; done
for tool in aapt2 apksigner zipalign; do
  make_fake_tool "$ANDROID_HOME/build-tools/36.0.0/$tool"
done
make_fake_tool "$GRADLE_BIN"
mkdir -p "$ANDROID_HOME"/{platforms/android-36,licenses,ndk/28.2.13676358}
touch "$ANDROID_HOME"/platforms/android-36/android.jar \
  "$ANDROID_HOME"/licenses/android-sdk-license \
  "$ANDROID_HOME"/ndk/28.2.13676358/source.properties

ready=$(bash "$here/check_local_prerequisites.sh")
grep -Fq 'Plugin resolution, license validity and Android configuration have not been tested.' <<<"$ready"

rm "$JAVA_HOME/bin/javac" "$ANDROID_HOME/licenses/android-sdk-license"
code=0
partial=$(bash "$here/check_local_prerequisites.sh") || code=$?
[[ $code -eq 1 ]]
grep -Fq 'Full JDK compiler (javac)' <<<"$partial"
grep -Fq '2 local prerequisite checks missing.' <<<"$partial"
[[ ! -e $TOOL_CALLED ]]
printf '%s\n' 'Android prerequisite preflight: ready and partial cases passed; no fake tools invoked.'
