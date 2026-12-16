#!/usr/bin/env bash
# Source compatibility check only. Does not invoke Gradle, assemble Android, or run codecs.
set -euo pipefail
here=$(cd "$(dirname "$0")"; pwd)
: "${ANDROID_HOME:?Path to Android SDK}"
: "${KOTLIN_LIB:?Path containing Kotlin K2JVMCompiler, Kotlin stdlib and compiler dependencies}"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for part in common effect extractor muxer transformer; do
  root="https://dl.google.com/dl/android/maven2/androidx/media3/media3-${part}/1.11.1"
  curl --fail --silent --show-error --location --max-time 45 \
    "$root/media3-${part}-1.11.1.aar" -o "$work/$part.aar"
  unzip -p "$work/$part.aar" classes.jar > "$work/$part.jar"
done
(cd "$work"; sha256sum --check "$here/official-aar.sha256")
stdlib=$(find "$KOTLIN_LIB" -maxdepth 1 -name 'kotlin-stdlib-*.jar' -print -quit)
test -n "$stdlib"
cp="$ANDROID_HOME/platforms/android-36/android.jar:$stdlib:$work/common.jar:$work/effect.jar:$work/extractor.jar:$work/muxer.jar:$work/transformer.jar"
java -cp "$KOTLIN_LIB/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler \
  -jvm-target 17 -no-stdlib -no-reflect -classpath "$cp" \
  -d "$work/compile-proof.jar" "$here/LocalVideoTransformer.kt"
echo "PASS: Media3 1.11.1 source compiled against official AARs and Android API 36."
