# Android review bootstrap (no APK yet)

P00 evidence is source and local prerequisite inspection, not a build or device result.

- Flutter 3.50.3 / Dart 3.14.3; Gradle 9.5.0; AGP 9.3.1; Kotlin Gradle plugin 2.4.20. PixelKit compiles/targets API 36, with min API 26. Flutter pins NDK 28.2.13676358.
- The prior Android assembly stopped while resolving Flutter's **included build**, not while compiling PixelKit. Gradle could not resolve `org.gradle.kotlin.kotlin-dsl:org.gradle.kotlin.kotlin-dsl.gradle.plugin:6.5.7` from the configured Plugin Portal (Flutter Gradle file line 7). The original log does not establish the underlying HTTP, DNS, proxy or access cause. Do not change AGP/Kotlin or remove a feature on the strength of that error.
- An unpacked Gradle executable is not a populated plugin/dependency cache. The original cloud Java was a JRE missing `javac` and `jar`; that is a separate prerequisite, not the earlier resolution error. The cloud SDK has API 36 and Build Tools 36.0.0; the Flutter-pinned NDK and Android SDK license file were not present at inspection. An emulator/system image or a real phone is needed for runtime checks, not for configuration.

## Safe preflight sequence

1. Prepare a disposable checkout of the approved review revision; keep temporary directory/config paths and credentials out of Git. Select a full compatible JDK, Android SDK, exact Flutter distribution and pinned Gradle distribution from official sources. Add local Flutter/Android SDK paths in ignored `android/local.properties`. Do not add production identifiers or enable optional debug modules yet.
2. Set `JAVA_HOME`, `ANDROID_HOME` and `GRADLE_BIN` (the extracted `gradle-9.5.0/bin/gradle` for this pinned repository). Run `bash tool/android_review/check_local_prerequisites.sh`. It checks file presence and does **not** run Gradle/Flutter, contact repositories, accept licenses, or create an artifact. An executable path check does not certify the origin/version of the downloaded archive; record its verified checksum. Presence of a license file does not prove all installed SDK licenses are satisfied.
3. Only after local prerequisites, try a configuration-only check from the repo root: `"$GRADLE_BIN" -p android --offline --no-daemon --no-scan help --stacktrace`. If a dependency is absent, record the first exact marker/repository before a controlled online configuration retry against the official repositories. A first successful `help` is not an Android build. No alternate untrusted repositories.
4. At the packaging stage, inspect the resolved debug runtime graph for failed dependencies, then inspect the merged default debug manifest/permissions. Validate one optional debug variant at a time and compare against default. APK/AAB assembly is the final phase; do not dispatch CI or publish. Follow [the device acceptance playbook](PK-P07_ANDROID_ACCEPTANCE.md) separately for installed behavior.

## Isolated JDK and repository evidence

The missing full-JDK prerequisite was fixed without a system install. The
official [Eclipse Temurin 21.0.13.1+2 release assets](https://github.com/adoptium/temurin21-binaries/releases/expanded_assets/jdk-21.0.13.1%2B2)
list SHA-256
`bb8a93f9ae6e7a693b2b721e85dbeff26ae1a77447985a8d7afcdd9c7cf6222e`
for the Linux x64 JDK archive. The downloaded bytes matched before extraction,
and `java`, `javac` and `jar` ran in the isolated install. The local checker
then reported only the SDK license file and pinned NDK absent.

The [official Kotlin DSL plugin page](https://plugins.gradle.org/plugin/org.gradle.kotlin.kotlin-dsl/6.5.7)
confirms version 6.5.7 is published. An HTTPS request for its exact Maven
marker from the build machine timed out before receiving an HTTP response.
This is evidence of this request's reachability failure, not a missing
upstream version, proven persistent outage, or a reason to repin versions.

Against exact review revision `31bb3a5`, Gradle `help` was tried in a
disposable checkout with the verified JDK, official checked-in repositories,
a fresh local Gradle cache and no preview flags. Both offline and
network-enabled runs stopped at the same marker in Flutter's included
build. The network-enabled run logged `java.net.SocketException: Network
is unreachable` while reaching `plugins.gradle.org` via the configured
network route. It did not reach PixelKit app configuration, package
tasks, or the NDK/license checks. Keep the original pins; recheck through
an approved Plugin Portal reachable environment or trusted already
populated Gradle cache. No build artifact was created or CI invoked.
