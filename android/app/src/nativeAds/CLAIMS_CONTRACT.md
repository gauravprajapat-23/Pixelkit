# Unwired native review interstitial claim proof

Pure Kotlin host-only state, not an installed or enabled ad feature. There is
no platform-channel registration, manifest change, GMA/UMP call, or new
position from which users can display an ad. The current Settings test remains
load-only and discards its interstitial object. Import this mechanism only
from a separately approved and Android-verified **test** adapter.

## Lifecycle

1. A future adapter maintains **one process-wide owner on Android's main
   looper**. Each real adapter lifetime receives an owned generation and each
   editor route has its own opaque scope. Feed current native consent,
   connection, foreground, focus and modal eligibility, not cached local
   preferences or Flutter assertions of consent. Newer consent revisions can't
   roll backward. Detached generations can't publish again.
2. Only the matching, verified SDK load callback may publish an already-loaded
   ad. The owner stores one instance and weakly remembers exact object
   identities to refuse repeat publication. Reserve only for the explicit
   verified-result departure approved by the existing Dart policy. Reserve
   returns a short-lived, opaque token and cannot call show. This mechanism
   adds no successful-job credits, cooldowns, rewards or route selection.
3. Commit verifies the exact token, inventory, original route, latest epoch
   and live native gates before the 1-second default reservation deadline.
   Consume inventory before calling the adapter's callback. If used later,
   that callback must call the SDK **synchronously on the main looper**, or
   attest it did not call or post show. Never wait for a load or retry. Release,
   timeout, focus/consent loss or route retirement can invalidate an
   uncommitted offer without visual side effects.
4. Only exact committed SDK callbacks can report shown or terminal.
   TERMINAL_CURRENT_ROUTE is one eligibility notification, not navigation: the
   host still checks the same Flutter route and result. Retirement, a changed
   consent revision, or replacement suppresses stale continuation without
   pretending a possible show finished. Expected temporary focus loss under
   an actual fullscreen ad is **not** Flutter route retirement. A timeout
   during a possible display cannot open another display or fake dismissal.
   If the terminal event never arrives, fail closed for further ads and do
   not block unrelated local navigation.

## Flutter/Android async gap

MethodChannel is asynchronous. The separate Dart host proof's synchronous
fake port is not implemented by this class or the current test channel. A
future bridge must prove its bounded native claim and terminal protocol:

- Before commit submission the app can drop the reservation and continue
  ad-free. A stale, expired or dropped reply cannot be committed.
- After commit submission, timeout, exception or a missing reply is **not**
  proof that SDK show didn't happen. The receiver must recheck conditions on
  the native looper immediately before any actual call, and must never queue
  a later display. Only confirmed refusal or an exact terminal resolves an
  uncertain claim. No speculative navigation, duplicate show, automatic
  retry or fabricated SDK callback on a timeout.
- On actual Android, validate test-only variant packaging, real UMP state and
  revocation, foreground/route races and callback order across lifecycle
  changes. A terminal-acknowledged adapter does not exist yet. If it cannot
  be validated, leave this unwired and keep the app ad-free.

## Reproduce the local JVM proof

With an existing full JDK, set KOTLIN_LIB to a local Kotlin 2.3.20 compiler
distribution's JAR directory and SCRATCH to a disposable directory outside
the repo. No AGP, Android classes, Google SDK, or gradle command is used:

```sh
"$JAVA_HOME/bin/java" -cp "$KOTLIN_LIB/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler \
  -no-stdlib -no-reflect -jvm-target 17 \
  -classpath "$KOTLIN_LIB/kotlin-stdlib-2.3.20.jar" \
  -d "$SCRATCH/claims-host.jar" \
  android/app/src/nativeAds/kotlin/com/example/pixelkit/ReviewInterstitialClaims.kt \
  test/native/ReviewInterstitialClaimsProbe.kt

"$JAVA_HOME/bin/java" -cp "$SCRATCH/claims-host.jar:$KOTLIN_LIB/kotlin-stdlib-2.3.20.jar" \
  com.example.pixelkit.ReviewInterstitialClaimsProbeKt
```
