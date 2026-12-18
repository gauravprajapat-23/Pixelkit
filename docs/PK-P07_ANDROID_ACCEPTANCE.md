# PixelKit MVP Android acceptance

Status: test plan, not a test result. Follow this once the APK step starts.
Use synthetic, licensed fixtures and a disposable test profile. Record the
exact branch SHA, variant and flags, ABI, Android/API, model/RAM, storage state,
font scale, and whether networking was available. A host test, compilable Kotlin
source, APK installation, and an end-to-end device pass are separate evidence.

## Coverage and order

1. **Configuration.** Verify a default build still hides unfinished tools.
   An explicitly opted-in review build may expose only its registered live
   tools. Record exact codec/model/PDFium dependencies. Check that the
   default build does not contain review-only native libraries or test ad
   settings and that no build requests broad storage access.
2. **Devices.** Cover the lowest supported API (currently proposed API 26)
   with SAF only, an API 29+ device with Gallery export, and a current ARM64
   device in 16 KiB page mode. Record real-phone vs emulator results
   independently. Include a midrange phone, narrow display, wide/landscape,
   large text, light/dark, gesture navigation and TalkBack.
3. **Offline first run.** Install fresh, then launch and execute tools in
   airplane mode with local fixture files. For OCR, do not let a preceding
   connected run warm up or download a model. Video preview and output must
   be independently played with the intended audio behavior.
4. **Interruptions.** Start a large operation and cancel, background, rotate,
   then rerun after killing the app; check for stale output/results. Separately
   fail a destination write and retry, verifying only the attempted output
   can be cleaned and never a prior save or source. Repeat with low storage.
5. **Release packaging.** Separately verify exact packaged native binaries,
   notices, merged permissions, Android min/target SDK and alignment for each
   delivered ABI, signing and update path. Check Play/SDK policies at the time
   of release. APK work is last; no GitHub Actions, publishing or deployment
   without separate authorization.

## Per-tool device checks

| Tracker ID | Operation and independent output evidence |
| --- | --- |
| T01 Compressor | Compare exact source/output byte counts at two settings; test impossible target and a 12 MP image. Decode the saved output independently. |
| T02 Resizer | Assert entered dimensions and aspect-lock rounding against decoded output; reject zero/out-of-bounds values. |
| T03 Converter | Convert JPEG/PNG/WebP; verify bytes/MIME and output dimensions. Check PNG/WebP transparency and the disclosed JPEG matte. |
| T04 Crop | Inspect portrait EXIF and free/preset crop at narrow and wide sizes; exported corners match preview. |
| T05 Rotate/Flip | Known asymmetric grid; verify 90° directions and both mirrors on decoded output. |
| T06 Watermark | Verify text and transparent image overlay placement, scale, opacity and preview parity; track the image-overlay path as a blocker until implemented and verified. |
| T07 Filters | Adjust and reset strength; compare export with preview and check clamp at bounds. |
| T08 Passport Photo | Inspect 4×6 and A4 sheet at selected dimensions and copy counts; verify PNG resolution metadata and print at actual size without fit-to-page. |
| T09 Images to PDF | Reorder distinct filenames/contents, vary margins and orientation, reopen PDF and check page order/layout. |
| T10 PDF Merge | Reorder documents with distinct page labels; reopen and verify searchable text, vector content, page order/count and geometry. Reject encrypted, damaged and unsupported interactive inputs. |
| T11 PDF Split | Enter ordered disjoint ranges, validate rejection of overlap and out-of-bounds, reopen and compare each output with the selected page order and boxes. |
| T12 Video trim | Play preview, pick boundaries and export audible sample; measure decoded duration and A/V sync; verify reported precision matches behavior. |
| T13 Video compress | Export at two resolutions/bitrates; separately check playback, dimensions/rotation, duration, output bytes and audio retained when present. |
| T14 OCR | First-ever offline launch, extract text from a labeled Latin fixture with EXIF orientation; check exact selected/copy/export text or documented recognition deviations. History must not reveal content. |
| T15 QR generator | Scan saved PNG independently with another device; assert exact ASCII and Unicode contents without following an embedded URL. |

For every tool, compare original hashes before/after and record verified save,
share, reopen, and retry. Exercise picker cancel, bad signatures, oversize
rejection, accessibility focus, and potentially missing files in History.
Screenshots/logs must not contain real filenames, media, OCR or QR content.

## Ads and measurements

Test only with approved test configuration after the corresponding task is
implemented. Exercise consent denied/offline/no fill, the cooldown and
successful-job rules, and absent/duplicate rewarded callbacks. Verify ordinary
export is not conditional on ads.

Collect at least five cold launches on the reference midrange phone and five
12 MP compressor runs with the same fixture and settings. Record individual
timings, median and worst, elapsed start-to-interactive/export, and any memory,
frame pacing, low storage or interruption failure. Compare against PRD targets,
rather than marking the targets passed from host timings.

## Recording a result

For each row: tracker ID, revision, device/API/ABI/variant, fixture identity,
expected vs observed, measured result or error, and pass/fail/not-run.
Include safe repro steps and an evidence path. A preflight, unresolved fixture
limit, blocked tool or unperformed device step is not a pass.

Before capturing launcher/startup materials, check round and squircle launcher
masks, API 26 fallback, API 31+ cold and warm launches in light and dark, and
API 33+ themed launcher mode. The violet mark should stay legible and
centered, and Flutter should take over without a duplicate splash or color
flash. Record actual device/variant evidence; XML and resource compilation do
not substitute for this check.

Use the [synthetic review fixture pack](../tool/android_review/FIXTURES.md) to
prepare bounded, non-personal inputs and independently verify copies of
device exports. Its self-test produces desktop samples; those do not count as
exports from the installed app.
