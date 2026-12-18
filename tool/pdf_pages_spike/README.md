# PDF merge/split capability spike (desktop only)

**Decision: feasible for ordinary unencrypted pages; not cleared for Android release.** This standalone package and its high-level probe are not imported by the app. The strict probe runs the same direct-ABI worker as the optional app bridge. These checks do not package Android or run it on hardware. Use synthetic developer fixtures only.

## Strict same-handle native follow-up

`../../lib/core/pdf/strict_pdf_pages.dart` holds the shared strict
`StrictPdfPages` worker. The API takes bounded `Uint8List` inputs, not file paths, readers or
native handles. Each source is copied to one owned native buffer. The
envelope check, `FPDF_LoadMemDocument64`, protection checks,
`FPDF_DocumentHasValidCrossReferenceTable`, resource checks and page imports
all use that owned buffer / same open document handle. All source documents
must pass before any merge import. Empty-password encryption is rejected,
not unlocked. Known forms, signatures, document JavaScript, attachments and
page annotations are refused; this is not a sanitizer or assertion that
arbitrary hostile PDF content is safe.

The worker has an 8-file, 32 MiB aggregate input, 32 MiB output and 40-page
limit. Source/output page checks bound geometry, object counts, nested Form
XObject depth, and declared image dimensions/total pixels before import.
Repeated split selections count against the destination resource budget.
The native synchronous write callback stops admitting bytes at the output
cap; no Dart-visible successful bytes are returned if the write fails.
PDFium can still allocate during native document/page parsing or before a
write callback; these checks are not hard memory quotas or timeouts.

The worker creates a fresh destination and reopens its actual serialized
bytes through the same strict policy. It checks ordered page count,
effective Media/Crop/Bleed/Trim/Art boxes (coordinates included),
effective page dimensions, and quarter-turn rotation before returning a
result. PixelKit would still need its usual verified staging, cancellation,
time/memory measurement and save/share flow around this worker.

Pinned Linux PDFium 8125 synthetic checks confirm that corrupt in-range xrefs
are refused with `repairedXref` for both a second merge source and a split
source, unlike the high-level spike below. Protected inputs, malformed
files, interactive annotations, invalid ranges, and resource violations
also return typed failures. Ordered/duplicate page selection and shifted
boxes survive output reopen; independent Poppler verifies searchable text,
vector art, exact page boxes/rotation, and unchanged originals.

### Run strict proof after the archive audit below

Reuse the verified Linux module in `PDFIUM_PATH`. Use a fresh directory
because the probes will not replace an existing fixture output:

```bash
strict="$work/strict-fixtures"
python fixtures.py prepare "$strict"
dart analyze strict_probe.dart
dart --packages=.dart_tool/package_config.json strict_probe.dart "$strict"
python fixtures.py verify "$strict"
python fixtures.py verify-extended "$strict"
python fixtures.py repair-check "$strict"
```

`repair-check` independently shows that the upstream parser can open the
synthetic repaired file when called directly. The strict probe must reject
that same fixture. These scripts use pypdf, Pillow and Poppler only for
developer fixtures/evidence, not in the Dart worker or the app.

The explicit module path and exclusive process ownership are host proof
assumptions. This worker must not initialize/destroy PDFium alongside a
pdfrx viewer, another isolate using PDFium, or another Flutter engine
without a shared, audited lifecycle coordinator. Android packaging of
both native assets, 16 KiB package/runtime alignment, installed license
notices and airplane-mode device loading remain open; the PDF merge/split
tools remain gated. A valid xref flag also does not prove every stream
and content operator in an arbitrary third-party PDF is trustworthy.

## Original high-level probe and archive evidence

- Dart candidate: `pdfrx_engine 0.10.7` → `pdfium_dart 0.4.4`, with the included lockfile. Static `dart analyze probe.dart` passed. The exact upstream Linux x64 PDFium **158.0.8125.0**, validated against the package's pinned archive SHA-256, was loaded explicitly for the desktop run. The default Linux build hook was not tested end-to-end because this environment lacks Clang; the explicit module run exercises assembly against the same pinned PDFium release, not the Android linker or native asset packaging. An earlier exploratory Linux 153.0.7999.0 fallback also passed but is not the pinned evidence.
- Exact-host adapter run: eight PASS lines. Merged B1 → A1 → A2; extracted ranges 2–2 then 1–1 into a single ordered output. Reopened each output to check page count, dimensions, and rotation. Rejected an out-of-range split, a truncated fixture, a corrupt final startxref, password-encrypted input, and empty-user-password encrypted input. No attempt to unlock; the source's encryption flag is checked even when PDFium opens the file without a password. Inputs were unchanged.
- Independent Poppler 26.05.0 verified both outputs' page count, text and order, original mixed MediaBoxes, and 90° rotation. Rendered vector artwork was present and `pdfimages -list` reported no raster image objects. Separate SHA-256 checks confirmed input integrity. This does not guarantee PDF forms, annotations, bookmarks, attachments, links/actions, portfolios, accessibility tags, or digital signatures.
- The original high-level probe reproduced an important **non-pass**: PDFium opens a synthetic PDF with a malformed in-use xref entry when the xref envelope still looks legitimate. Its C API `FPDF_DocumentHasValidCrossReferenceTable` reports false. The high-level Dart document API does not expose this flag, so its simple envelope guard cannot enforce this policy. The strict follow-up above checks the native flag on the very same handle that would be imported.
- Native archive shader/codec build is not recreated here. The exact pinned **public upstream archives** were downloaded and hashed, not added to Git. Static `readelf` agreed with their Android architecture names and found an API-23 Android ABI note on each and only `libc.so`, `libm.so`, `libdl.so` dynamic dependencies. The readelf test also found both native import and xref-validity symbols on all four ABIs.

| Android upstream archive architecture | ELF | Minimum LOAD alignment | Recorded ABI note |
|---|---|---:|---:|
| arm64 | AArch64 64-bit | 16 KiB | 23 |
| x64 | x86-64 64-bit | 16 KiB | 23 |
| arm | ARM 32-bit | 4 KiB | 23 |
| x86 | Intel 80386 32-bit | 4 KiB | 23 |

Both 64-bit archives also satisfied the segment-offset congruence check for 16 KiB pages. This table is not a claim that Android API 26 loads every symbol, that 32-bit apps run on a 16 KiB device, or that the app will ship all upstream ABIs.

### Redistribution and Android gates

- [pdfrx_engine](https://pub.dev/packages/pdfrx_engine/versions/0.10.7) and [pdfium_dart](https://pub.dev/packages/pdfium_dart/versions/0.4.4) are MIT. Locked Dart package root license files were present; the chain is permissive MIT, BSD, and Apache-2.0, including build-hook dependencies. PDFium's upstream source license is [BSD-style](https://pdfium.googlesource.com/pdfium/+/refs/heads/main/LICENSE). This project uses no paid API, account, or backend for page assembly.
- [Chromium/8125 upstream builder release](https://github.com/bblanchon/pdfium-binaries/releases/tag/chromium%2F8125) shipped **22 byte-identical native license/notice files across the four Android archives**: builder LICENSE and abseil, agg23, catapult, cpu_features, both dragonbox licenses, fast_float, freetype, harfbuzz, highway, icu, lcms, both libjpeg_turbo notices, libopenjpeg, libpng, libunwind, llvm-libc, pdfium, simdutf, and zlib. Record exact paths/hashes with `audit_assets.py`. Before distributing, retain the actual unmodified license texts in release notices and verify installed access. The [package build hook](https://github.com/espresso3389/pdfrx/blob/master/packages/pdfium_dart/hook/build.dart) fetches the approved archive at **build time** and bundles only `libpdfium.so` from it; do not assume Flutter's Dart package notice aggregation includes the native archive notices.
- [Native Assets build](https://pub.dev/packages/pdfium_dart/versions/0.4.4) additionally compiles the `pdfrx_pdfium_gate` library. Before adding an app dependency, pin the appropriate Flutter packaging/initialization integration (the publisher normally recommends `pdfrx` or `pdfium_flutter` for Flutter), inspect every built .so including the gate, verify [Android 16 KiB ZIP/ELF alignment](https://developer.android.com/guide/practices/page-sizes) in the actual signed candidate, and test API 26 and current ARM64/16 KiB devices with airplane mode enabled from first launch. Build-time downloads are not runtime downloads; actual bundling and first-launch offline loading remain **unverified**.
- The spike caps input/selection and requires a streaming saver, but PDFium's native saver creates its own intermediate file **before** delivery to the caller's capped sink. Product acceptance still needs free-space checks, cancel/cleanup lifecycle, memory/work limits, large/malformed/interactive PDF fixtures, integration of the strict same-handle worker, and a safe supported-features disclosure or rejection policy. No signature preservation claims. Do not rasterize pages to silently work around unsupported input.

## Reproduce locally (Linux x64 example)

Requires Dart 3.14+, Python 3.11+ with pypdf, cryptography and Pillow, GNU readelf, and Poppler (`pdfinfo`, `pdftotext`, `pdfimages`, `pdftoppm`). These packages/commands are developer QA only. For a full native Dart hook run, also install Clang.

From this directory:

```bash
dart pub get
work="$(mktemp -d)"
for target in android-arm android-arm64 android-x64 android-x86 linux-x64; do
  curl -fLsS --connect-timeout 60 --max-time 120 \
    "https://github.com/bblanchon/pdfium-binaries/releases/download/chromium%2F8125/pdfium-${target}.tgz" \
    -o "$work/pdfium-${target}.tgz"
done
python audit_assets.py "$work"
tar -xOf "$work/pdfium-linux-x64.tgz" lib/libpdfium.so > "$work/libpdfium.so"
export PDFIUM_PATH="$work/libpdfium.so"
python fixtures.py prepare "$work/fixtures"
dart --packages=.dart_tool/package_config.json probe.dart "$work/fixtures"
python fixtures.py verify "$work/fixtures"
python fixtures.py repair-check "$work/fixtures"
```

`repair-check` succeeds only when it reproduces the **release blocker** (repair-tolerant open plus native invalid-xref flag). It is not a product test pass. The manual `PDFIUM_PATH` override is for this controlled desktop proof only. No PDF fixtures, archives, native binaries, APK or generated audit output should be committed.
