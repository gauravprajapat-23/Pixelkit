# PK-P07/P12: T01 12 MP offline desktop preflight

The benchmark calls PixelKit's actual Dart `compressImage` at quality 80, in a
fresh worker isolate per attempt. No Android, Flutter UI, Gradle, native
module, APK signing, network, ad SDK or CI is exercised. Host numbers must **not**
be used to close the PRD's Android targets: under 5 seconds for a 12 MP image,
under 3 seconds for representative midrange release cold launch, responsive
editing, and bounded device memory. Record those separately when an Android
artifact and device run are authorized.

## Run

Prerequisites: the repository's already available Dart/Flutter packages
(`.dart_tool/package_config.json`; if absent use `flutter pub get --offline`
once with a populated cache), Python 3.11+ with installed Pillow and NumPy,
and the current project Dart SDK executable. There is no dependency
installation or SDK fetch in the benchmark itself.

```sh
python3 tool/android_review/bench_compression_12mp.py /absolute/scratch/t01-host-run \
  --dart /absolute/dart-sdk/bin/dart --warmups 1 --runs 5
```

Default: one warmup, five measured runs, quality 80, without a size target.
Optional separate constrained run (the current engine may try multiple
qualities, so do not combine these samples with the default case):

```sh
python3 tool/android_review/bench_compression_12mp.py /absolute/scratch/t01-target-run \
  --dart /absolute/dart-sdk/bin/dart --warmups 1 --runs 1 --target-kib 512
```

The output folder must be new and outside the checkout. It contains only
a synthetic source `synthetic-12mp.jpg`, representative T01 output
`t01-representative.jpg`, and structured `compression-host-report.json`;
do not commit those generated artifacts. A target that cannot be reached with
the engine's available quality trials is reported as `target_met: false`, not
misrepresented as a successful target hit. This is distinct from corrupt
output or an engine error.

## Metric boundaries and evidence

- **Source:** fixed integer-generated 4,000×3,000 (12,000,000 pixels) RGB with
  twelve distinct gradients, line frequencies and seeded textures; Pillow
  encodes it as JPEG quality 96, 4:4:4. There is no captured content. The
  report records the recipe version, Pillow/NumPy versions, SHA-256, byte
  count, actual pixel dimensions and preprocessing time. Identical bytes
  are expected for the same host producer versions; JPEG is not promised
  byte-for-byte identical across encoder versions.
- **Engine time:** monotonic wall time only for `compressImage` in the worker,
  including the codec's real decode/encode, any target-quality retries, and
  built-in verification/reopen. Excludes generation, file reads, result
  transfer, and independent host verification.
- **Worker wall time:** monotonic time for the fresh isolate, scratch file
  read, engine work, and result handoff. Excludes fixture generation, staging
  a real Android export, platform file picker/gallery/share, and UI time.
  Whole host process time is separate (includes Dart CLI startup and sample
  writing but not fixture generation or Python/Pillow output verification).
- **Results:** row per warmup/measured attempt, with typed error (if any),
  duration, actual input/output bytes, MIME, geometry, quality used and
  target status. Measured successful host samples get min, median,
  nearest-rank p95 and max. The host Dart VM's process-wide RSS high-water
  mark is diagnostic only, not per-isolate or Android memory.
- **Regression invariants:** a real decodable JPEG of exactly the same
  dimensions; independent Pillow full decode; compressed bytes smaller
  than this deliberately high-quality synthetic source; repeat outputs
  byte-identical within a run; size/quality/target semantics consistent;
  original file SHA-256 unchanged; all requested attempts report positive
  ordered timings or typed failure. A nonzero exit or invariant failure is
  not a benchmark pass. There is no pass threshold for wall-clock speed
  based on this development machine. The process watchdog only bounds a
  hung host command; it is not a performance target.
