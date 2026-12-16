# PixelKit PDFium Android debug preview assets

**Scope:** local preparation and source wiring for an opt-in debug variant.
A normal build still has no PDFium native payload. This is not approval to
build, install, publish, or claim Android/device acceptance.

## Prepare a fresh, local bundle

The payload is the exact audited [PDFium 158.0.8125.0 / Chromium 8125](https://github.com/bblanchon/pdfium-binaries/releases/tag/chromium%2F8125)
prebuilt runtime. Use these original public archives:

| Flutter Android ABI | Upstream archive name | Static ELF minimum LOAD alignment |
|---|---|---:|
| arm64-v8a | `pdfium-android-arm64.tgz` | 16 KiB |
| armeabi-v7a | `pdfium-android-arm.tgz` | 4 KiB |
| x86_64 | `pdfium-android-x64.tgz` | 16 KiB |

The upstream 32-bit x86 asset was audited on the desktop but is **not**
packaged by this preview. The selected three archive binaries report
Android ABI API 23 in their ELF notes. Loader/symbol support on the app's
API 26 minimum still needs device testing.

From the repository root, use Python 3.11+ and run:

```text
python tool/pdf_pages_spike/prepare_android_assets.py prepare <local-archives-folder> <new-directory-outside-this-repo>
python tool/pdf_pages_spike/prepare_android_assets.py verify <new-directory-outside-this-repo>
```

The output parent must already exist. The preparer does not download
archives, overwrite a pre-existing output directory, or copy any archive
member outside its allowlisted bundle. It checks upstream archive digests
and each selected member, then verifies the finished bundle against the
source-controlled `android_pdfium_8125.sha256`. An altered ELF, missing
notice, symlink or extra asset/ABI is an error.

The prepared directory has exactly 25 files:

- `jniLibs/<ABI>/libpdfium.so`: three unchanged pinned shared objects.
- `assets/pixelkit/pdfium-notices/chromium-8125/LICENSE` and
  `assets/pixelkit/pdfium-notices/chromium-8125/licenses/*`: the 22 original
  native distribution notices, verified identically against all three
  selected archives.

Do not commit the generated directory, archives, notices extracted for
local packaging, build properties containing machine paths, or binaries.
The app-local FFI binding source provenance/attribution is separate from
the native distribution's notice bundle; retain both when distributing.

## Opt-in and loading contract

When an Android debug artifact is separately authorized, pass the local
bundle through the Gradle property
`-Ppixelkit.dev.pdfAssetsDir=<absolute-prepared-directory>`. Paths with spaces
should be quoted by the shell. Relative Gradle property values resolve
under the Android project root. A present but invalid/blank property fails
closed. The Gradle checksum guard verifies at configuration and before
debug asset inputs are consumed. This feature does not configure a
package-download or native-asset build hook.

Only the debug variant gets that source-set asset path, the JNI source
root, and `BuildConfig.PIXELKIT_PDFIUM_ENABLED=true`. Normal debug without
the property and profile/release use `false` and get no preview payload.
The existing release gate remains unchanged. Preserve the audited ELF bytes
by excluding `libpdfium.so` from stripping when the property is present;
that does not by itself prove 16 KiB ZIP alignment.

The packaging flag means **prepared**, not loaded. The app's bridge checks actual loading and reports unavailable on missing
or mismatched library, ABI or symbols. It loads by Android application
SONAME (`System.loadLibrary("pdfium")` /
`DynamicLibrary.open("libpdfium.so")`) from the app package, not from the
absolute build-machine path, an unverified file copied at runtime, or an
assumed extracted path under `nativeLibraryDir`. No first-run fetch, paid
API, account or cloud processing is allowed. A process-wide lease must
cover the dedicated PDFium worker from native initialization through all
handle cleanup and native shutdown; do not mix this worker with pdfrx
library initialization in the same process. The working host implementation
and malformed/repaired xref policy are covered by the [strict probe](README.md).

## In-app native license notices

On Android, Settings lists **PDFium native notices** only for the opted debug
payload after all 22 original notice texts pass their pinned digest checks.
Reading notices never loads PDFium and remains available independently of
the Dart editor flag or native ABI runtime. It is separate from Flutter's
**Open-source licenses**. Filenames are exact allowlisted names, and every
selected text is rechecked within the byte limits before display. The exact
FreeType notice is decoded as ISO-8859-1 to preserve its original copyright
character; the rest use strict UTF-8. No stored assets are rewritten.


## Reproducible developer checks and remaining acceptance

Run the prep tests with existing pinned archives (no Gradle/Android build):

```bash
cd tool/pdf_pages_spike
PDFIUM_ARCHIVES_DIR=/path/to/pinned-archives PYTHONDONTWRITEBYTECODE=1 \
  python -m unittest test_prepare_android_assets -v
```

The host tests check exact original assets and no overwrites, altered/missing
archives, unexpected ABI contents, a tampered ELF, missing license and a
symlink. The checksum verifier in the Gradle script uses only JDK/Kotlin
file APIs and can be extracted between its labelled standalone markers
(with the script imports) for pure JVM verification without executing Gradle.

Before moving this preview toward release, inspect an **authorized** actual
debug artifact for the final bytes under `lib/<ABI>/libpdfium.so` and
`assets/pixelkit/pdfium-notices/chromium-8125/`, absence in default/profile
outputs, manifest and duplicate-library checks, and native loader symbol and
lease behavior. Verify [16 KiB ZIP/ELF alignment](https://developer.android.com/guide/practices/page-sizes)
on the packaged artifact, plus API 26 and current ARM64/16 KiB first-launch
airplane-mode device tests. Test native failures/recovery and demonstrate
installed access to notices. No APK/AAB, AGP task graph, installed notice,
Android native load, or device tests are claimed by host preparation.
