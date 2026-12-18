# PixelKit — Product Requirements Document

Version 1.0 | Android-first | Proposed implementation specification

## 1. Product vision
Build a premium all-in-one photo, video, document and creator utility app that processes files locally and earns advertising revenue. Target everyday smartphone users, students, creators and small businesses worldwide. No account, cloud database, mandatory backend or paid API. Internet is optional for ads and explicitly requested model downloads. Revenue is not guaranteed.

## 2. Goals and non-goals
- Deliver fast, reliable tools with predictable output quality and private local processing.
- Launch 15 production-ready tools, then expand to 56 tools in gated releases.
- Support Android first; preserve portable interfaces for future iOS implementation.
- Do not implement cloud synchronization, social feeds, generative image APIs, subscriptions or automatic uploads in MVP.
- Never present placeholder tools as functional. Hide unreleased tools from production navigation.

## 3. Architecture
Flutter, Dart, Riverpod, feature-first modular architecture. Use Dart image processing or native OpenCV where justified; Android Media3 for supported video transformations; on-device ML Kit OCR; ONNX Runtime or LiteRT for licensed offline models. Evaluate current maintained packages, compatibility, model quality and commercial licenses before adoption. Do not assume all codecs, PDF operations or AI features are supported by a single library. Avoid retired or unmaintained dependencies. No SQL database or remote datastore.

```text
lib/
  app/                 # routing, theme, startup
  core/                # permissions, files, jobs, errors, consent
  features/            # photo, video, audio, pdf, ai, creator
  services/            # processing adapters, ads, model management
  shared/              # reusable editor and export components
android/               # native processing bridges and configuration
test/                  # unit and widget tests
integration_test/      # end-to-end tests
assets/                # licensed templates and bundled models
```

Use typed processing requests and results, isolated workers/native background threads for expensive operations, cancellation, bounded concurrency and explicit capability checks. Store preferences in SharedPreferences and optional history/favorites as bounded JSON files. Store output in user-selected locations or MediaStore; temporary files in app cache. Never embed secret keys. Ad identifiers are configuration, not credentials. Keep debug ad IDs separate from release IDs.

## 4. Complete tool catalog and acceptance criteria
Each row is a distinct deliverable. All tools additionally satisfy the common acceptance contract in section 5. Phase A is MVP; B–E are subsequent releases. Unsupported inputs must produce actionable errors rather than fabricated results.

| ID | Phase | Tool | Tool-specific acceptance |
|---|---|---|---|
| PK-T01 | A | Image compressor | Adjustable quality; show original/output bytes; report when target cannot be met |
| PK-T02 | A | Image resizer | Pixel dimensions and aspect lock; validate bounds |
| PK-T03 | A | Image converter | JPEG/PNG/WebP; explain transparency loss; correct MIME |
| PK-T04 | A | Crop | Free and preset ratios; accurate preview/export |
| PK-T05 | A | Rotate and flip | 90-degree rotation and both flips; correct orientation |
| PK-T06 | A | Watermark | Text or image overlay; opacity and placement |
| PK-T07 | A | Photo filters | Adjustable intensity; consistent preview and output |
| PK-T08 | A | Passport photo | User-selected dimensions and sheet layout; no official acceptance guarantee |
| PK-T09 | A | Image to PDF | Reorder images; choose page size and margins |
| PK-T10 | A | PDF merge | Reorder input PDFs; preserve page order and count |
| PK-T11 | A | PDF split | Select valid ranges; output requested pages |
| PK-T12 | A | Video trim | Preview range; playable output; disclose keyframe precision limits |
| PK-T13 | A | Video compress | Resolution/bitrate options; playable output with audio where supported |
| PK-T14 | A | OCR | Extract selectable text offline after model availability; copy/export |
| PK-T15 | A | QR generator | Text/URL encoding; independently decodable output |
| PK-T16 | B | Background removal | Licensed local segmentation; alpha PNG; manual edge refinement |
| PK-T17 | B | Background replacement | Solid color or user image; composite respects mask |
| PK-T18 | B | AI upscaling | Supported scale factors; tiled inference; warn about synthesized details |
| PK-T19 | B | Photo denoise | Adjustable strength; preserve dimensions |
| PK-T20 | B | Photo sharpening | Adjustable strength; avoid destructive defaults |
| PK-T21 | B | Photo restoration | Licensed local model; compare before/after; disclose limitations |
| PK-T22 | B | Color adjustment | Brightness, contrast, saturation, warmth; reset |
| PK-T23 | B | Blur | Region or whole image; adjustable radius |
| PK-T24 | B | Pixelation | Region selection; flatten output; no reversible hidden layers |
| PK-T25 | B | Collage | Multiple layouts; spacing; reorder photos |
| PK-T26 | B | Batch resize | Per-file results and failures; cancel safely |
| PK-T27 | B | Batch compression | Per-file size reporting; preserve originals |
| PK-T28 | B | Metadata viewer/remover | Show supported EXIF fields; verify requested metadata removal |
| PK-T29 | C | Video mute | Output has no audio track |
| PK-T30 | C | Audio extraction | Export supported audio format; preserve duration within tolerance |
| PK-T31 | C | Video to GIF | Select range, FPS and size; valid animated GIF |
| PK-T32 | C | Video frame capture | Export selected frame; timestamp shown |
| PK-T33 | C | Video rotate | Correct playback orientation |
| PK-T34 | C | Video crop | Selected aspect ratio; correct output dimensions |
| PK-T35 | C | Video speed | Supported speed range; audio behavior disclosed |
| PK-T36 | C | Video merge | Compatible clips joined; incompatible formats handled explicitly |
| PK-T37 | C | Audio trim | Preview range; playable output |
| PK-T38 | C | Audio conversion | Supported codecs only; correct extension and MIME |
| PK-T39 | C | Audio merge | Ordered tracks; no unexpected silence or truncation |
| PK-T40 | D | Document scanner | Camera capture, perspective correction, page reorder |
| PK-T41 | D | PDF to images | Selected pages rendered at chosen resolution |
| PK-T42 | D | PDF compression | Explain lossy image recompression; verify readability and page count |
| PK-T43 | D | PDF page reorder | Preview and reorder; preserve all selected pages |
| PK-T44 | D | PDF page rotate | Selected pages rotate correctly |
| PK-T45 | D | PDF watermark | Position/opacity; preserve page count |
| PK-T46 | D | PDF page numbers | Start number and position; correct numbering |
| PK-T47 | D | PDF password protection | Supported encryption; password not logged or retained |
| PK-T48 | D | PDF unlock | Requires valid user-supplied password; no bypass |
| PK-T49 | E | Sticker maker | Transparent export; supported sticker dimensions |
| PK-T50 | E | Meme maker | Editable text; readable output; licensed fonts |
| PK-T51 | E | Thumbnail maker | Templates and custom layers; exact export dimensions |
| PK-T52 | E | Social image resizer | Platform presets; crop or pad preview |
| PK-T53 | E | Poster maker | Editable text, image and shape layers |
| PK-T54 | E | Color palette extractor | Extract representative colors; copy hex values |
| PK-T55 | E | QR scanner | Decode locally; confirm before opening links |
| PK-T56 | E | Contact sheet maker | Grid, spacing, labels and export size controls |

## 5. Common functional contract
For every tool: select input via system picker; validate type, size and supported capabilities; display preview and editable parameters; process with progress or indeterminate state; allow cancellation where feasible; verify output before reporting success; offer save/share; preserve originals; clean temporary files. Handle empty, loading, ready, processing, success, cancelled and error states. Do not require ads or connectivity for basic processing. Reject malformed or excessively large files safely. Avoid silently changing quality or format. Include automated fixtures, edge cases and manual device acceptance per tool.

## 6. Screen map and UX
- Onboarding: brief value and privacy explanation, skip/start; no login or premature permission prompts.
- Home: search, recent tools, favorites, category cards and optional clearly labeled native ad.
- Categories: Photo, AI, Video, Audio, PDF, Creator; searchable tool grid.
- Tool input: picker, supported formats, sample-free empty state, input summary.
- Editor: preview, tool-specific controls, undo/reset where applicable, accessible primary action.
- Processing: progress, cancel, safe navigation behavior; no disruptive ads.
- Result: before/after where applicable, dimensions/size, save/share, optional rewarded enhancement.
- History: local records only, clear history, handle missing files gracefully.
- Settings: theme, language, cache cleanup, privacy, consent choices, licenses, help and model management.

Design: premium Material 3, light/dark themes, restrained violet accent, consistent icons and spacing, minimum 48dp touch targets, accessible contrast, scalable text, keyboard-safe layouts and no clipped controls. Test narrow phones, tablets, landscape and large text. Bottom navigation: Home, Tools, History, Settings. Keep editor navigation separate from dashboard navigation.

## 7. Local data and processing lifecycle
ToolDefinition: id, category, label, capabilities, supported formats. Job: id, toolId, input URIs, parameters, state, progress, error code. Result: output URI, MIME, dimensions/duration, bytes. History: toolId, timestamp, optional output URI and summary. Preferences: theme, locale, favorites, consent-related SDK state. Model manifest: version, license, checksum, size and supported devices. Do not persist source media or sensitive extracted text in history by default. Use atomic temporary writes and cleanup after interrupted jobs; no silent deletion of user files.

## 8. Advertising and revenue
Use Google Mobile Ads SDK and UMP consent flow where applicable. Configure test ads during development. No ads on splash, permission dialogs, active editing, processing or immediately on back navigation. Native ads must be labeled and visually distinct. Interstitials only at natural completed-task transitions, proposed maximum one per three successful jobs and minimum 120 seconds between displays; never block export or share. Rewarded ads are explicit opt-in for optional enhancements, not basic tools; grant reward only after SDK reward callback. If offline, no fill or ad failure, continue core workflow. Do not encourage clicks. Verify current AdMob and Play policies before release.

Illustrative gross monthly revenue = DAU × actual daily impressions per user × 30 × blended eCPM / 1000. Example: 10,000 DAU × 4 × 30 × ₹25 / 1000 = ₹30,000. This is a scenario, not a forecast. Track store acquisition, retention, crashes and AdMob aggregate metrics; optional analytics requires a separate privacy review and is not an MVP dependency.

## 9. Security, privacy and licensing
Use Android Photo Picker, Storage Access Framework and MediaStore as appropriate. Request camera only when scanning; avoid broad storage permissions. No upload of user media. Validate content independently of extension, sanitize filenames, constrain decoding and model inputs, and avoid logging sensitive content. Strip metadata when requested; explain export defaults. Verify model checksums and licenses; optional downloads require explicit consent and size disclosure. Document third-party ad SDK network/data behavior accurately; do not claim the entire app never transmits data. Publish privacy policy, Data Safety declaration, dependency notices and consent controls. Review SDK and codec licensing before distribution.

## 10. Nonfunctional targets (proposed, validate on real devices)
- Cold start target under 3 seconds on representative midrange Android device; measure release builds.
- Interactive editor remains responsive during processing; no heavy work on UI thread.
- 12MP image compression target under 5 seconds on reference device; AI/video targets established by benchmark, not assumed.
- Bound memory via sampling, tiling and streaming; graceful low-memory and low-storage errors.
- Offline core tools pass airplane-mode tests; downloaded models must remain usable offline.
- Crash-free sessions target 99.5% after sufficient production measurement.
- Android minimum SDK proposed 26, confirm dependency support; target current Play-required SDK at release.

## 11. Implementation roadmap
| Batch | Work | Exit gate |
|---|---|---|
| PK-P00 | Repository, dependency/license audit, capability spikes, device matrix | Buildable baseline and documented feasibility |
| PK-P01 | Theme, navigation, onboarding, catalog, settings | Widget tests and accessible navigation |
| PK-P02 | File picker, job engine, cache, exports, history | Offline file lifecycle and interruption tests |
| PK-P03 | T01–T08 photo tools | Fixture and device acceptance for all eight |
| PK-P04 | T09–T11 PDF tools | Page count/order and corrupted input tests |
| PK-P05 | T12–T15 media/OCR/QR | Playback, OCR and QR roundtrip tests |
| PK-P06 | AdMob, consent, frequency caps | Test ads, offline/no-fill and reward callback tests |
| PK-P07 | MVP regression, privacy, signing, store assets | All 15 tools verified; release candidate AAB |
| PK-P08 | Phase B T16–T28 | Model license, quality, memory and offline gates |
| PK-P09 | Phase C T29–T39 | Codec matrix and device playback gates |
| PK-P10 | Phase D T40–T48 | Document integrity and password handling gates |
| PK-P11 | Phase E T49–T56 | Creator export and template license gates |
| PK-P12 | Full regression and performance | All released tools verified; final release candidate |

## 12. QA matrix
| Test ID | Scenario | Expected |
|---|---|---|
| QA-01 | Fresh install in airplane mode | Core app and available offline tools work |
| QA-02 | Picker cancelled or permission denied | No crash; clear retry path |
| QA-03 | Corrupt/unsupported file | Actionable error; no invalid output |
| QA-04 | Very large image/video/PDF | Bounded memory or graceful rejection |
| QA-05 | Low disk space | Safe failure; originals preserved |
| QA-06 | Cancel job or kill process | No false success; partial files cleaned |
| QA-07 | Rotate device/background app | Stable editor state or documented recovery |
| QA-08 | Export/share and reopen | Valid file, correct MIME, correct content |
| QA-09 | Ads unavailable/consent denied | Core flow remains usable |
| QA-10 | Rapid navigation and repeated exports | Frequency caps respected; no ad loops |
| QA-11 | Reward callback absent/duplicated | No false or duplicate reward |
| QA-12 | Small screen, large text, dark mode | Readable controls, no overflow |
| QA-13 | Missing model/checksum failure | Explain availability; no fabricated AI result |
| QA-14 | Metadata removal and privacy | Requested fields absent; no sensitive logs |
| QA-15 | Release APK/AAB on real devices | Startup, permissions, all released tools verified |

## 13. Instructions for the development AI
Inspect repository before edits. If no repository exists, initialize Flutter project with owner-confirmed package ID (proposed com.pixelkit.studio, availability unverified). Create DEVELOPMENT_TRACKER.md with task ID, status, dependencies, acceptance evidence, changed files and blockers. Implement in small reviewable batches; independent work may run in parallel only when file ownership and dependencies are clear. Do not mark tasks complete without evidence. Run flutter analyze, flutter test, integration tests where supported and local Android builds. Do not claim device tests passed if no device is available. Do not trigger CI, publish, deploy or push without applicable authorization. Never commit signing credentials; provide ignored local key.properties and a safe example. Produce signed release AAB only when owner provides signing configuration. Report commit IDs only for actual commits.

## 14. Definition of done and open decisions
A released tool is fully functional, has validated output, accessible UI, documented limitations, tests and device evidence. Release requires no known critical data-loss, privacy, startup or export defects, verified ad behavior, store listing assets and current policy review. Owner must confirm final branding, package ID, signing credentials, ad unit IDs and privacy policy URL. Proposed phase order, stack and performance targets are design decisions, not validated implementation results. No live market research, code implementation or device verification was performed for this PRD.
