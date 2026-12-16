# PixelKit development tracker

Source: [PixelKit PRD v1.0](docs/PixelKit_PRD.md) (all 171 lines). Android-first; launch 15 tools, later expand to 56. Local processing, no account/database, no mandatory backend, no paid API, no placeholder tools. Do not run further CI, deploy, activate live ads or publish without explicit approval.

States: Verified only with recorded evidence for the exact criterion; In progress, Pending, Blocked otherwise. Device acceptance is separate from desk and host tests. Record evidence, touched files and blockers before closing a task.

## Design-first launch review

| ID | Work | Dependency | Acceptance | Status |
|---|---|---|---|---|
| PK-UX-01 | Premium Violet launch design | PixelKit PRD and P00 capability boundaries | Onboarding, Home, Tools, input, editor, processing, result, History, Settings; all 15 MVP tools and key recovery states | Design prototype ready for review; see [interactive HTML](docs/design/PixelKit-MVP-Prototype.html) and [handoff spec](docs/design/PixelKit-MVP-Design-Spec.md) |
| PK-UX-02 | Approve direction and map to Flutter | PK-UX-01 | Confirm shared patterns, controls and 15 launch contracts before replacing the existing shell | Approved by owner on December 16, 2026; all 15 launch contracts mapped in the design handoff |

**Latest sequence:** approved design → Flutter implementation and host verification → APK/AAB packaging at the final stage. One separately approved debug APK was built and verified; Android device acceptance and the release AAB are still open.

## Phase gates
| Phase | Scope | Dependencies | Exit gate | Status |
|---|---|---|---|---|
| PK-P00 | Repository, dependency/license audit, capability spikes, device matrix | None | Buildable baseline and documented feasibility | In progress: [Android bootstrap preflight](docs/PK-P00_ANDROID_BOOTSTRAP.md) captures the Kotlin DSL marker and separate local JDK/SDK gaps; configuration and artifact remain pending. |
| PK-P01 | Theme, navigation, onboarding, catalog, settings | P00 build | Widget tests and accessible navigation | In progress |
| PK-P02 | File picker, job engine, cache, exports, history | P01 shell | Offline file lifecycle and interruption tests | In progress: image intake, jobs, SAF and API 29+ Gallery export, share, and saved History integrated. Bounded PDF/MP4 intake wired in source; Android providers, interruption behavior and device acceptance remain. |
| PK-P03 | T01–T08 photo tools | P02 + image spike | Fixture and device acceptance for all eight | All eight photo tools implemented in debug review; host fixtures pass. Device quality, performance and APK acceptance pending. |
| PK-P04 | T09–T11 PDF tools | P02 + PDF spike | Page count/order and corrupted input tests | In progress: all three editors wired for debug review. Merge/Split use an explicitly prepared Android PDFium bundle, a failed-load gate and a shared strict worker verified against pinned Linux PDFium. The verified debug APK includes the pinned PDFium library and notice assets; installed visibility and native device runtime remain unverified. |
| PK-P05 | T12–T15 media/OCR/QR | P02 + media/OCR/QR spikes | Playback, OCR and QR roundtrip tests | In progress: QR host-verified. Optional debug-only Trim/Compress and Latin OCR editors wired, native sources and mocked Android contract checks pass. Actual device codec/recognition, Gradle packaging and release review remain. |
| PK-P06 | AdMob, consent, frequency caps | P01 settings + P02 job events | Test ads, offline/no-fill and reward callback tests | In progress: test-only eligibility/reward policy and opt-in Android consent/sample-load Settings wired and host-verified. No ad presentation path; APK/manifest, actual UMP, test loading and normal-flow placements remain. |
| PK-P07 | MVP regression, privacy, signing, store assets | P03–P06 + devices + release config | All 15 tools verified; release candidate AAB | In progress: device matrix, privacy/backup controls, launcher resources, listing draft and synthetic inputs prepared. Verified review APK available; real-device acceptance, release identity/signing, release AAB and store submission remain gated. |
| PK-P08 | Phase B T16–T28 | P07 + model rights | Model license, quality, memory and offline gates | Pending |
| PK-P09 | Phase C T29–T39 | P07 + codec matrix | Codec matrix and device playback gates | Pending |
| PK-P10 | Phase D T40–T48 | P07 + document integrity | Document integrity and password handling gates | Pending |
| PK-P11 | Phase E T49–T56 | P07 + asset rights | Creator export and template license gates | Pending |
| PK-P12 | Full regression and performance | Released phases + QA | All released tools verified; final release candidate | Pending |

## Engineering tasks
| ID | Scope | Dependencies | Acceptance | Status / evidence |
|---|---|---|---|---|
| PK-P00-01 | Inspect repository and read PRD | None | Check source, branches and workflows; read all 171 lines | Verified: repository had no branches and the entire PRD was read |
| PK-P00-02 | Traceability tracker | P00-01 | 13 phase rows, 56 tool rows, 15 QA rows, gate and status for each | Verified by structural count; DEVELOPMENT_TRACKER.md |
| PK-P00-03 | Flutter baseline and dependency lock | P00-01 | Android dev build with min API 26, tested SDK and pinned dependencies; no broad storage or backend | Flutter 3.50.3 / Dart 3.14.3, app and dependency locks verified; verified Android debug APK with min API 26 and pinned Flutter via the approved GitHub run. Local cloud Gradle resolution remains blocked; production signing is separate. |
| PK-P00-04 | Photo/QR feasibility | P00-01 | Format, alpha, orientation, limits and independent QR roundtrip verified | Host evidence: 7 photo checks + 3 independently decoded QR fixtures pass; full EXIF, limits and device checks pending; tool/photo_qr/ |
| PK-P00-05 | PDF feasibility | P00-01 | Order/count/text/rotation preserved; corrupt and encrypted inputs rejected | Pinned desktop strict reference and optional Android source adapter verified. Android package, native load and device acceptance pending. |
| PK-P00-06 | Media/OCR feasibility | P00-01 | Playable H.264/AAC MP4, unsupported codec rejected, bundled OCR offline | Desktop video reference fixtures verified; opt-in local OCR/Media3 editor sources and platform contracts checked. Android package, offline inference and actual playback pending. |
| PK-P00-07 | Commercial/license review | P00-01 | Record exact SDK, codec, tools, model, fixture and transitive notices; exclude unapproved assets | In progress: exact PDF generation dependency and new transitive notices recorded in docs/PK-P04_PDF_DEPENDENCIES.md. Watermark uses platform fonts. Exact optional PDFium notice inventory and viewer host-verified; model/runtime and final merged/package notices review pending. |
| PK-P00-08 | Device matrix and production identity | P00-01 | API 26 low-memory, API 33+, current API midrange, tablet/landscape and Android 16KB; owner-approved app ID | Pending; proposed com.pixelkit.studio is not confirmed |
| PK-P01-01 | Material 3, navigation and onboarding | P00-03 | Violet light/dark, four tabs, separate editor, skip/start, no login or permission prompt; accessible focus, 48dp targets and large text | 6 Flutter checks pass for shell, navigation and separate debug editor, including 320px at 2× text. Device/TalkBack pending. |
| PK-P01-02 | Home, catalog and favorites | P01-01 | Search, recent, favorites and six categories; no unreleased or nonfunctional tool actions | Debug Home and Tools offer available-only quick tools, local Favorites and bounded recent IDs, name/alias search and categories. 8 catalog + 9 Home checks; release catalog remains gated on finished tools and device acceptance. |
| PK-P01-03 | Settings and preferences | P01-01 | Persist theme/locale/favorites; usable help/privacy/license and supported model/consent settings | In progress: theme and onboarding persist; Home favorites use local storage. Settings includes offline file help, build-specific privacy and Flutter dependency notices. Manual expired temporary file cleanup source and host checks passed. PDFium native notices viewer wired for opted debug; installed visibility and inventory remain to verify. Locale and later model settings pending; debug consent remains test-only. |
| PK-P02-01 | Photo Picker/SAF and file guards | P00-03, P01 | MIME sniffing, extension disagreement, size and decoded limits; cancellation/denial and distinct unavailable provider or expired URI recovery | Android image/PDF/MP4 private staged intake and typed Dart ports compile; 84 JVM policy checks across three input families. Actual Android picker/provider/track behavior remains pending. |
| PK-P02-02 | Typed jobs and workers | P02-01 | Typed definitions/requests/results/errors; bounded concurrency, progress, cancellation and duplicate completion tests | Verified scheduler: 12 tests pass (FIFO, caps, cancellation, typed failures, monotonic progress, cleanup and exactly-once terminal results). Isolated compressor wiring tracked with T01. |
| PK-P02-03 | Verified cache, output and sharing | P02-02 | Verify staged file; MediaStore pending on API 29+; SAF for API 26–28 and chosen documents; verify destination before success; safe cleanup and retry; share/reopen | Implemented: verified SAF or API 29+ Gallery output, private pending rows, identity-checked cleanup, and read-only share/reopen. Private cache cleanup now protects active process-owned stages and is available through confirmed Settings action. 12 export channel checks + real PNG editor test; Android providers, process kill and OEM behavior pending. |
| PK-P02-04 | Local history | P02-03 | Bounded versioned JSON using actual saved URI and display name; no successful save entry on cancellation or failure; startup cleanup and missing output UX; no source URI or OCR content by default | Wired into all photo, PDF, video, OCR and QR review families: only verified saves record actual result URI/name; includes loading retry, missing/no-viewer notices and metadata-only clearing. 6 JSON + 4 history checks; real viewer and grant lifecycle still pending. |
| PK-P03-01 | Photo editor and result UI | P02 | Controls, preview parity including EXIF, undo/reset and accessible save/share | All eight photo editors share offline import, worker processing, preview, verified export and History. Host acceptance covered; Android accessibility, performance and print checks remain. |
| PK-P04-01 | Document intake and page integrity | P02 | Bounded input, corrupt/encrypted rejection and independent output validation | Host-verified and wired for opt-in Android debug: strict same-handle xref, source/output limits, worker lease, verified private staging/cleanup, and independent Poppler checks. Device APK/loader/storage acceptance pending. |
| PK-P05-01 | Native media/OCR bridge | P02 | Typed capability probe, background processing, typed failures and no sensitive logs | Optional native MP4 and bundled Latin OCR bridges registered only with explicit debug build flags and runtime capability checks. Combined Kotlin source compile passes; device processing, SDK disclosures and final package verification remain. |
| PK-P06-01 | Test ads and UMP | P01-03, P02 | Debug/release IDs separate, consent/privacy controls and offline/no-fill behavior verified | Debug consent and load-only stage wired and source-tested; GMA 25.6.0/UMP 4.0.0 gated together. See [consent review](docs/PK-P06_TEST_ADS_CONSENT.md). Android packaging, real consent forms and sample traffic remain untested. |
| PK-P06-02 | Placement, timing and reward guard | P06-01 | No ads startup/permissions/edit/processing/back; labeled native; ≤1 interstitial/3 completed jobs and ≥120s; no export gate; opt-in reward once | Host policy and placement contract verified: unique jobs, one-use foreground offers, preloaded test-only inventory, monotonic cooldown and exact callback ownership. Debug SDK sample loading is separate and cannot show ads. Android presentation/placement and device behavior remain pending. |
| PK-P07-01 | MVP release gates | P03–P06 | 15 tools real-device accepted; signing/privacy/Data Safety/current policies/third-party notices/store assets complete; no known critical defects | In progress: [privacy and permissions source audit](docs/PK-P07_PRIVACY_AND_PERMISSIONS_AUDIT.md) and device test gates documented. Debug signature, package/min SDK, selected PDFium binaries/notices and absence of configured ad IDs verified from the review package. No device pass, submitted form or release approval. |
| PK-P08-01 | Offline model manifests | P07, P00-07 | Pinned exact model checksum/version/license/size and device set; optional download consent and offline inference | Pending |
| PK-P09-01 | Codec and playback matrix | P07, P05-01 | Track, timestamp, output playback and cancellation verified per codec/device | Pending |
| PK-P10-01 | Docs privacy and encryption | P07, P04-01 | Camera only for scan; password accepted only when valid, never persisted/logged | Pending |
| PK-P11-01 | Creator asset and export contract | P07, P00-07 | Licensed fonts/templates, layer correctness and exact output dimensions | Pending |
| PK-P12-01 | Performance, regression and signed candidate | Released phases + QA | Assess <3s startup and <5s for 12MP compression on named midrange device; measure resource bounds; 99.5% crash-free is a post-launch target only | Pending |

## Tool backlog (56)
Each tool requires P02 and the matching batch, validated input/capabilities, preview and editable parameters where applicable, progress/cancellation, verified output before success, save/share, originals preserved and cleanup; malformed or oversized inputs fail safely. Cover empty/loading/ready/processing/success/cancelled/error plus automated and physical-device checks. Do not list unreleased tools in the app.

| ID | Tool | Dependencies | Acceptance | Status |
|---|---|---|---|---|
| PK-T01 | Image compressor | PK-P02, PK-P03 | Adjustable quality; show original/output bytes; report when target cannot be met | Functional debug preview: JPEG/PNG/WebP codec with isolate worker, SAF/Gallery save, share and local history. 5 codec + 1 integration test; 12 MP performance and Android acceptance pending; hidden from release catalog. |
| PK-T02 | Image resizer | PK-P02, PK-P03 | Pixel dimensions and aspect lock; validate bounds | Host-verified debug editor: exact width/height, lock from either axis, reject invalid bounds; real PNG result and saved-history test plus 8 codec tests. Device acceptance pending; not yet in release catalog. |
| PK-T03 | Image converter | PK-P02, PK-P03 | JPEG/PNG/WebP; explain transparency loss; correct MIME | Host-verified debug editor: choose JPEG/PNG/WebP; verify format and MIME, explicitly require JPEG white matte for transparency. 8 codec tests and 1 real PNG→JPEG widget test; device acceptance pending. |
| PK-T04 | Crop | PK-P02, PK-P03 | Free and preset ratios; accurate preview/export | Host-verified debug editor: drag/move/resize a crop frame, exact integer bounds and preset ratios; normalized preview and actual PNG output tested. Android gestures, TalkBack and device matrix pending. |
| PK-T05 | Rotate and flip | PK-P02, PK-P03 | 90-degree rotation and both flips; correct orientation | Host-verified debug editor: left/right quarter turns and output-axis horizontal/vertical flips, live preview and reset. Pixel-level, EXIF and widget checks pass. Android device acceptance pending. |
| PK-T06 | Watermark | PK-P02, PK-P03, T02 + compositor | Text or image overlay; opacity and placement | Host-verified debug editor: user text or picked photo, nine positions, opacity/size, verified output preview and save. 8 compositor tests and real PNG widget scenario pass; Android font/provider/device checks pending. |
| PK-T07 | Photo filters | PK-P02, PK-P03 | Adjustable intensity; consistent preview and output | Host-verified debug editor: Original/Warm/Mono/Cool, intensity and bounded before/after preview with same filter math as export. 10 codec tests and real PNG widget scenario pass; device/performance pending. |
| PK-T08 | Passport photo | PK-P02, PK-P03, T02/T04 + sheet layout | User-selected dimensions and sheet layout; no official acceptance guarantee | Host-verified debug editor: custom mm dimensions, copies, centered crop and 4×6/A4 at 300 DPI. Eight engine tests and real PNG widget case pass; ImageMagick independently checked sheet sizes/density. Physical print and Android pending. |
| PK-T09 | Image to PDF | PK-P02, PK-P04 | Reorder images; choose page size and margins | Host-verified debug editor: ordered multi-select (max 8), page size/orientation/margins, verified PDF export. Six engine checks, real PDF widget case and Poppler page size/order/margins pass. Android provider and PDF viewer acceptance pending. |
| PK-T10 | PDF merge | PK-P02, PK-P04, PDF page import | Reorder input PDFs; preserve page order and count | Exact Linux PDFium 8125 strict merge preserves page order/text/vector art/boxes/rotation and rejects repaired xrefs, protected docs and bounded unsafe inputs on the native handle. Review editor uses the same strict worker and verified export; opt-in bundle and loader gate wired. Android package and device acceptance pending. |
| PK-T11 | PDF split | PK-P02, PK-P04, PDF page extraction | Select valid ranges; output requested pages | Exact Linux strict range extraction preserves ordered selected pages, page boxes and searchable text. Repaired-xref, encryption, range and resource-limit cases pass. Review editor validates ordered ranges and supports combined or separate output through the same worker. Android package and device acceptance pending. |
| PK-T12 | Video trim | PK-P02, PK-P05, Media3 trim spike | Preview range; playable output; disclose keyframe precision limits | Host-verified opt-in debug editor: bounded MP4 intake, trim time controls, local range playback view and verified save/share bridge. Native Kotlin compiled and host contracts passed. Actual Android playback, trim boundaries/A/V sync and package checks pending. |
| PK-T13 | Video compress | PK-P02, PK-P05, Media3 transcode spike | Resolution/bitrate options; playable output with audio where supported | Host-verified opt-in debug editor: supported height and bitrate, verified audio/receipt policy and save/share. Formal Media3 source compile and host mocks passed; no actual Android encode/packaging accepted. |
| PK-T14 | OCR | PK-P02, PK-P05, Bundled OCR | Extract selectable text offline after model availability; copy/export | Host-verified opt-in debug editor: bundled Latin recognizer route, selectable result, explicit Copy and verified UTF-8 save. History excludes OCR text. Android inference, privacy/merged dependencies and packaging pending. |
| PK-T15 | QR generator | PK-P02, PK-P05, QR independent decoder | Text/URL encoding; independently decodable output | Host-verified debug editor: exact text/URL UTF-8 QR PNG, selectable dimensions, quiet zone and save/share without opening URLs. 6 engine tests, 1 editor case and 4 independent ZBar decodes. Android and physical scan pending. |
| PK-T16 | Background removal | PK-P02, PK-P08, Licensed segmentation weights | Licensed local segmentation; alpha PNG; manual edge refinement | Pending; no implementation or device evidence |
| PK-T17 | Background replacement | PK-P02, PK-P08, T16 | Solid color or user image; composite respects mask | Pending; no implementation or device evidence |
| PK-T18 | AI upscaling | PK-P02, PK-P08, Licensed upscale weights | Supported scale factors; tiled inference; warn about synthesized details | Pending; no implementation or device evidence |
| PK-T19 | Photo denoise | PK-P02, PK-P08 | Adjustable strength; preserve dimensions | Pending; no implementation or device evidence |
| PK-T20 | Photo sharpening | PK-P02, PK-P08 | Adjustable strength; avoid destructive defaults | Pending; no implementation or device evidence |
| PK-T21 | Photo restoration | PK-P02, PK-P08, Licensed restoration weights | Licensed local model; compare before/after; disclose limitations | Pending; no implementation or device evidence |
| PK-T22 | Color adjustment | PK-P02, PK-P08 | Brightness, contrast, saturation, warmth; reset | Pending; no implementation or device evidence |
| PK-T23 | Blur | PK-P02, PK-P08 | Region or whole image; adjustable radius | Pending; no implementation or device evidence |
| PK-T24 | Pixelation | PK-P02, PK-P08 | Region selection; flatten output; no reversible hidden layers | Pending; no implementation or device evidence |
| PK-T25 | Collage | PK-P02, PK-P08 | Multiple layouts; spacing; reorder photos | Pending; no implementation or device evidence |
| PK-T26 | Batch resize | PK-P02, PK-P08, T02 | Per-file results and failures; cancel safely | Pending; no implementation or device evidence |
| PK-T27 | Batch compression | PK-P02, PK-P08, T01 | Per-file size reporting; preserve originals | Pending; no implementation or device evidence |
| PK-T28 | Metadata viewer/remover | PK-P02, PK-P08, EXIF privacy fixtures | Show supported EXIF fields; verify requested metadata removal | Pending; no implementation or device evidence |
| PK-T29 | Video mute | PK-P02, PK-P09 | Output has no audio track | Pending; no implementation or device evidence |
| PK-T30 | Audio extraction | PK-P02, PK-P09 | Export supported audio format; preserve duration within tolerance | Pending; no implementation or device evidence |
| PK-T31 | Video to GIF | PK-P02, PK-P09, T32 + GIF encoder | Select range, FPS and size; valid animated GIF | Pending; no implementation or device evidence |
| PK-T32 | Video frame capture | PK-P02, PK-P09 | Export selected frame; timestamp shown | Pending; no implementation or device evidence |
| PK-T33 | Video rotate | PK-P02, PK-P09 | Correct playback orientation | Pending; no implementation or device evidence |
| PK-T34 | Video crop | PK-P02, PK-P09 | Selected aspect ratio; correct output dimensions | Pending; no implementation or device evidence |
| PK-T35 | Video speed | PK-P02, PK-P09 | Supported speed range; audio behavior disclosed | Pending; no implementation or device evidence |
| PK-T36 | Video merge | PK-P02, PK-P09, Codec compatibility | Compatible clips joined; incompatible formats handled explicitly | Pending; no implementation or device evidence |
| PK-T37 | Audio trim | PK-P02, PK-P09 | Preview range; playable output | Pending; no implementation or device evidence |
| PK-T38 | Audio conversion | PK-P02, PK-P09 | Supported codecs only; correct extension and MIME | Pending; no implementation or device evidence |
| PK-T39 | Audio merge | PK-P02, PK-P09 | Ordered tracks; no unexpected silence or truncation | Pending; no implementation or device evidence |
| PK-T40 | Document scanner | PK-P02, PK-P10, Camera + perspective | Camera capture, perspective correction, page reorder | Pending; no implementation or device evidence |
| PK-T41 | PDF to images | PK-P02, PK-P10, PDF renderer | Selected pages rendered at chosen resolution | Pending; no implementation or device evidence |
| PK-T42 | PDF compression | PK-P02, PK-P10 | Explain lossy image recompression; verify readability and page count | Pending; no implementation or device evidence |
| PK-T43 | PDF page reorder | PK-P02, PK-P10, T10/T11 | Preview and reorder; preserve all selected pages | Pending; no implementation or device evidence |
| PK-T44 | PDF page rotate | PK-P02, PK-P10 | Selected pages rotate correctly | Pending; no implementation or device evidence |
| PK-T45 | PDF watermark | PK-P02, PK-P10 | Position/opacity; preserve page count | Pending; no implementation or device evidence |
| PK-T46 | PDF page numbers | PK-P02, PK-P10 | Start number and position; correct numbering | Pending; no implementation or device evidence |
| PK-T47 | PDF password protection | PK-P02, PK-P10, Approved PDF encryption | Supported encryption; password not logged or retained | Pending; no implementation or device evidence |
| PK-T48 | PDF unlock | PK-P02, PK-P10, T47 + password fixtures | Requires valid user-supplied password; no bypass | Pending; no implementation or device evidence |
| PK-T49 | Sticker maker | PK-P02, PK-P11, Alpha export | Transparent export; supported sticker dimensions | Pending; no implementation or device evidence |
| PK-T50 | Meme maker | PK-P02, PK-P11, Licensed fonts | Editable text; readable output; licensed fonts | Pending; no implementation or device evidence |
| PK-T51 | Thumbnail maker | PK-P02, PK-P11, Licensed templates | Templates and custom layers; exact export dimensions | Pending; no implementation or device evidence |
| PK-T52 | Social image resizer | PK-P02, PK-P11, T02/T04 + presets | Platform presets; crop or pad preview | Pending; no implementation or device evidence |
| PK-T53 | Poster maker | PK-P02, PK-P11 | Editable text, image and shape layers | Pending; no implementation or device evidence |
| PK-T54 | Color palette extractor | PK-P02, PK-P11 | Extract representative colors; copy hex values | Pending; no implementation or device evidence |
| PK-T55 | QR scanner | PK-P02, PK-P11, QR decoder + camera | Decode locally; confirm before opening links | Pending; no implementation or device evidence |
| PK-T56 | Contact sheet maker | PK-P02, PK-P11 | Grid, spacing, labels and export size controls | Pending; no implementation or device evidence |

## Verification backlog (15)

See the [Android acceptance playbook](docs/PK-P07_ANDROID_ACCEPTANCE.md) for device-level steps per MVP tool and recording criteria. The playbook is ready; device tasks are not marked passed.
| ID | Scenario | Depends on | Acceptance | Status |
|---|---|---|---|---|
| QA-01 | Fresh install in airplane mode | P02–P05 | Core app and available offline tools work | Pending |
| QA-02 | Picker cancelled or permission denied | P02-01 | No crash; preserve prior editor state; distinguish inaccessible or cloud-only input and offer a local file | Host empty-state picker cancellation across 14 routes is covered; native picker, real permission denial/provider recovery and prior loaded work on Android remain. |
| QA-03 | Corrupt/unsupported file | P02 + tool | Actionable error; no invalid output | Pending |
| QA-04 | Very large image/video/PDF | P02 + tool | Bounded memory or graceful rejection | Pending |
| QA-05 | Low disk space | P02-03 | Safe failure; originals preserved | Pending |
| QA-06 | Cancel job or kill process | P02-02/03 | No false success; clean app temp and attempt cleanup of only the new destination; surface unverified cleanup | Host-tested Images to PDF cancellation and Resizer late picker/allocation teardown: late owned temp files released once, no success/History on cancellation. Cooperative cancellation/device latency and process-death cleanup remain pending. |
| QA-07 | Rotate device/background app | P01/02 | Stable editor state or documented recovery | Real Resizer input/verified PNG retained through host portrait-wide-portrait reflow and simulated pause/resume. Android activity restoration/process death remain pending. |
| QA-08 | Export/share and reopen | P02-03 + tool | API 26/28 SAF and API 29+ MediaStore; valid read-back, actual URI/display name with duplicates, revoked grant, write failure after create, no duplicate history, share does not imply save | Pending |
| QA-09 | Ads unavailable/consent denied | P06 | Core flow remains usable | Pending |
| QA-10 | Rapid navigation and repeated exports | P06-02 | Frequency caps respected; no ad loops | Pending |
| QA-11 | Reward callback absent/duplicated | P06-02 | No false or duplicate reward | Pending |
| QA-12 | Small screen, large text, dark mode | P01 + tool | Readable controls, no overflow | Host audit: all 15 empty editor routes on 320×480 / 2× dark plus QR simulated keyboard. Loaded Resizer/Crop/Watermark/QR 2× dark flows now tested; Android/TalkBack and other loaded states remain. |
| QA-13 | Missing model/checksum failure | P08-01 | Explain availability; no fabricated AI result | Pending |
| QA-14 | Metadata removal and privacy | P02 + T28 | Requested fields absent; no sensitive logs | Pending |
| QA-15 | Release APK/AAB on real devices | P07 | Startup, permissions, all released tools verified | Pending |

## Startup isolation after reported splash crash (PK-P04-01 / PK-P07-01)

- **Reported, unresolved on Android:** the delivered review APK exits at splash. Its packaging checks did not exercise app launch. This source change addresses one confirmed eager-loading path, not an established cause of that crash.
- PDF tool availability now checks configuration and packaged ABI eligibility without loading PDFium, either in the Android gate or the Flutter startup probe. The first real PDF operation still checks the native library before granting the lease; the isolated worker validates symbols and handles unavailable results.
- Host evidence: analyzer clean; **334 Flutter tests passed** with checksum-pinned Linux PDFium, including the passive capability regression and real PDF service fixtures. No new APK, CI, device run or release.
- Next: measure first launch without any optional processing; isolate video/OCR and cache startup paths independently where justified. Reproduce and verify before calling the reported crash fixed.

## Verified Android debug package (PK-P00-03 / PK-P07-01)

- Build evidence: [GitHub run 49881635515](https://github.com/gauravprajapat-23/Pixelkit/actions/runs/49881635515) succeeded on `e3c14efcbf7a23d124ee0bff8fee8d1be79d4b85`. Flutter 3.50.3 and the dependency lock were verified before compile.
- **Verified:** debug signature, `com.example.pixelkit.dev`, min Android API 26, pinned PDFium binaries/notices and absence of configured ad IDs. Build flags enable the PDF, video and bundled Latin OCR review tools, not test ads.
- [Debug ZIP](https://github.com/gauravprajapat-23/Pixelkit/actions/runs/49881635515/artifacts/17038903230) contains `PixelKit-review-debug.apk` and `SHA256SUMS.txt`. GitHub artifact expiry: 2026-12-19 19:19:09 UTC. The review APK is not a release artifact.
- **Next gate:** use the [device playbook](docs/PK-P07_ANDROID_ACCEPTANCE.md) and the [synthetic fixtures](tool/android_review/FIXTURES.md). First record an airplane-mode cold start, then T01 pick → compress → save → reopen/share, followed by offline PDF, video and fresh OCR runs. Record device/API/ABI and independent output evidence. QA-15, physical device checks, production signing, Data Safety and Play submission stay unverified.

## Release decisions
- Confirm production package ID, branding, upload signing, ad IDs and privacy-policy URL. No credentials in Git. No real ads or Play submission without authorization.
- Recheck [Play target API requirements](https://support.google.com/googleplay/android-developer/answer/11926878); confirm native 16 KB compatibility and dependency/model licenses with exact release-pinned versions.
- Revenue is not guaranteed. Optional analytics requires its own privacy review.

## Host verification for the first real tool

- Flutter 3.50.3: `flutter analyze --no-pub` passed without issues, and `flutter test --no-pub` passed all 47 cases. The editor test uses a real PNG and actual codec worker, with mocked Android channels for selected file, destination cancel/error/retry and chooser. It byte-checks the unchanged original.
- Android Kotlin entry point, picker, SAF and share provider compiled together against API 36, the Flutter embedding and AndroidX Lifecycle; 19 additional JVM image-intake policy assertions passed. This does not exercise a phone or produce an APK.
## Gallery, History and resize-engine verification

- Clean `flutter analyze --no-pub`; full Flutter host suite **64 passed**. Includes 12 export channel checks, 6 journal and 4 history checks, 8 resize-engine checks, and the compressor scenario with a real PNG plus mocked Android receipts (cancel, failed save, retry, share, Gallery, history recording).
- Project Kotlin classes and entry point compile against Android API 36 and the Flutter embedding; 19 JVM intake assertions still pass. No Gradle build, APK, GitHub Actions, release or device tests.
- Gallery saves are explicit, use API 29+ MediaStore pending writes, read-back SHA-256, provider-assigned name, and only recover pending rows matching the original transaction identity. Process death between insert and journaling, or an OEM blocking guarded cleanup, can leave a pending row for [MediaStore expiration](https://developer.android.com/reference/android/provider/MediaStore.MediaColumns#DATE_EXPIRES). Do not label this device acceptance.
- History only stores saved output metadata. Opening uses read-only access that Android still permits; no persistent SAF grants are introduced. A moved/deleted or expired SAF item offers Files/Gallery guidance. Clearing history never removes user files; gallery and SAF/provider behavior across restarts still needs device checks.
## Resizer, Converter and catalog host verification

- `flutter analyze --no-pub` clean; `flutter test --no-pub` **82 tests passed**. Two widget scenarios run the real resize/conversion codecs and staged file writes, using simulated system channels for save/share/history. Tests cover locked sizing from both axes, exact alpha-preserving PNG dimensions, a blocked JPEG without explicit white-matte consent, actual JPEG after consent and an unchanged source.
- The debug catalog lists only implemented routes, search aliases and available categories, and persists stable favorite IDs locally. Eight catalog tests include narrow 320 dp dark mode with 200% text, filtering, retry and write ordering. The app route test opens all three editors. No release catalog exposure.
## Crop, Rotate & Flip and Home host verification

- Clean `flutter analyze --no-pub`; full Flutter host suite **104 tests passed**. Eleven geometry tests cover exact crop pixels and alpha, four rotations, both flips, EXIF/preview parity, PNG/WebP alpha, bounded thumbnails, and corrupt/unsupported inputs. Two editor tests include actual crop/rotate PNG writes and mocked Android save channels.
- Home shows only supported tool IDs: persisted recent launches (at most eight), available Favorites and Quick Tools. Nine Home checks include bounded/private IDs, races, storage failures and narrow 320 dp dark mode with 200% text. Five working tools are reachable only in debug review mode.
## Watermark and filter host verification

- Clean `flutter analyze --no-pub`; full Flutter host suite **124 passed**. New checks include 8 watermark-engine and 10 filter-engine cases and 2 editor scenarios that run the real PNG effects and mock Android's picker/export. Source and logo bytes stay unchanged. Seven tools are review-only until device acceptance.
- Watermark: nine anchors, opacity and size, text via device fonts, or a second offline file as a logo. Output preview uses final composited bytes; PNG and WebP preserve transparency. Release package font/license audit remains open.
- Filters: Original, Warm, Mono and Cool with debounced, bounded preview from an orientation-normalized thumbnail. The preview and output use the same pixel operation; JPEG/WebP output compression still applies. No APK, CI, deploy or physical device checks.
## Passport Photo and Images to PDF host verification

- `flutter analyze --no-pub` clean; full Flutter host suite **149 passed**. This includes 8 passport engine tests, 6 PDF tests (with independent Poppler), batch picker contracts, and real output editor cases. Tests use synthetic inputs and simulated system pick/save channels.
- Independent ImageMagick read-back: 4×6 PNG 1200×1800 and A4 PNG 2480×3508, both 118.11 px/cm on both axes (~300 DPI). Printing requires the chosen paper and 100% scale. No national eligibility claim.
- Independent Poppler fixture: two Landscape Letter pages 792×612 pt in the requested blue/red order, with white margins. PDF outputs are generated offline with a pinned library, verified xref/page tree/MediaBoxes and receiving-provider write checks. PDF import is a separate capability gate.
- Kotlin compiled with the Android SDK/Flutter embedding; **28 JVM run assertions** include cumulative batch bounds. No Gradle packaging, APK, actual picker/provider device test, CI, deploy or publishing.
## PDF intake, page bounds, and QR verification

- `flutter analyze --no-pub` clean; **176 Flutter tests passed**. Direct Kotlin compile succeeded against Android API 36 and the Flutter embedding. The JVM suite passed **28 image + 21 PDF assertions**; Android/provider execution is not included.
- PDF intake uses Android's document picker and bounded app-private staging: up to eight PDFs and 32 MiB total, strict envelope and MIME checks, original files untouched and no partial batch success. Page-range validation preserves supplied order and rejects overlap, invalid pages and oversized requests. Neither component parses protected PDF internals or implies Merge or Split works.
- QR Generator is the tenth debug-review tool. Exact offline PNG flow includes truthful export, payload-private History, four-module minimum quiet zone and UTF-8 ECI. The exact `qr_gen` 0.1.0 dependency was checked against its MIT package license and locked; it does not override the PDF package's existing barcode encoder. The independent `tool/photo_qr/verify_qr.py` decoded four actual generated PNGs (ASCII, URL, Devanagari/mixed Unicode/emoji, multiline and whitespace). Use `dart run tool/write_qr_generator_fixtures.dart "$OUT"` before running the verifier.
## PDF page operations, Video and OCR capability verification

- Clean `flutter analyze --no-pub`; full Flutter host suite **209 passed**. App Kotlin compiled with SDK36 and Flutter embedding; **84 JVM policy checks** (28 image, 21 PDF and 35 MP4). MP4 includes three synthetic FFmpeg-produced AVC clips (normal AVC/AAC, rotated/faststart with AAC, and silent AVC); this checks container policy, not actual Android codec execution.
- [PDFium 8125 isolated spike](tool/pdf_pages_spike/README.md): eight desktop adapter and three independent Poppler checks passed on the pinned Linux build. Verified four Android archive hashes and 64-bit ELF 16 KiB alignment. A malformed in-use xref was still repaired by the candidate API: require strict detection and release notice, ABI/package and offline device checks. No app PDFium dependency or Merge/Split route.
- [Media3 1.11.1 isolated adapter](tool/media3_spike/README.md) compiled against five checksum-verified Google Maven AARs and Android API 36 without Gradle. App MP4 intake probes real tracks only when running on Android, and the host-tested video plans bound ranges/bitrate. Actual MediaCodec rendering/export, device codecs and A/V timing are not verified; no app Media3 dependency.
- [ML Kit bundled Latin 16.0.1 spike](tool/ocr_spike/README.md): direct Kotlin compile against exact dependency classes plus mock Dart tests. No OCR inferencing occurred in this run. App remains without the OCR SDK dependency/route until offline first-launch device and privacy/packaging gates pass.
- Existing Images to PDF now announces cancellation while the current worker finishes, accepts only one cancellation, and the controlled test confirms no stage is allocated from a cancelled result. No APK, CI, deploy or publishing.
## Video and OCR editor integration

- Clean `flutter analyze --no-pub`; full Flutter host suite **232 tests passed**. Native bridge, base Android entry point, optional video playback, Media3 worker and ML Kit OCR source compile together against SDK36 and exact dependency class jars. The 84 JVM intake assertions also pass.
- [Native review switches](docs/NATIVE_REVIEW_TOOLS.md): Video Trim, Compress Video, and Text from Image only appear in explicit debug builds with registered components (and baseline codecs for video). Main/release dependency graph stays unchanged when flags are off.
- Host tests cover exact trim ranges, compress bitrate and measured receipt, stale result suppression after cancel, saved-file/clipboard actions, private OCR output and catalog gates. System operations were mocked; actual device codecs, playback, first-launch offline OCR, Gradle assembly, notices and 16 KiB packaging remain to verify.
- The [strict PDF page worker](tool/pdf_pages_spike/README.md) now uses the same isolated PDFium document handle for xref and security validity, resource checks and page import. Verified the exact pinned Linux candidate: **20 native checks and 4 independent Poppler/original-hash checks**. Rejects the reproduced repair-tolerant fixture and tested protected, interactive/budget-exceeding and malformed input. The generic PDF Android tools remain gated; no app PDFium dependency was added.
- This batch preceded the PDF editor integration documented below. No APK, CI, deploy or publishing.

## Settings help and privacy verification

- Offline Privacy and File & export help, plus the Flutter license registry, are reachable in Settings. Privacy describes save/share and history behavior accurately, shows the current no-ads state, and discloses diagnostic traffic only when the optional OCR module is available. This is not a final store policy or a native license inventory.
- 10 targeted Flutter widget checks passed (3 new Settings cases and 7 app/session cases). Full baseline: analyzer clean, 235 Flutter host tests passed. Includes 320 × 480 at 2× text, notices navigation, and privacy copies with and without OCR. No APK, Android device acceptance, CI or publishing.


## PDF Merge and Split app integration

- T10: reorder selected PDFs with input page counts, reject unsupported source batches, preserve ordered searchable pages, produce one verified PDF.
- T11: choose disjoint pages/ranges in explicit order, combine selections or export one PDF per range, keep successful outputs separate from canceled/failed destination attempts. Editors show counts/range summaries, not page thumbnails.
- Default/release stays off. The [debug bundle prep](tool/pdf_pages_spike/ANDROID_PREVIEW.md) pins three runtime ABIs and all 22 original upstream native notices. Android must load the library and find the required FFI symbols before any tools appear. A process-wide lease keeps PDFium isolated while in use. Only app-owned input/output UUIDs enter the worker. In-flight native calls are cooperatively retired, without publishing late output.
- Evidence: analyzer clean and all 245 Flutter host tests passed with the exact Linux PDFium fixture enabled. Includes 8 PDF editor/parser checks and 5 bridge checks (including actual pinned Linux PDFium plus independent Poppler text/order validation); 20 strict native fixtures and 4 independent post-checks; 8 Python bundle-prep and 6 standalone Kotlin checksum checks. Base plus optional Kotlin compiled directly against API 36/Flutter using a BuildConfig shape stub, not AGP; 84 existing JVM policy assertions passed.
- APK, Android AGP merge/no-payload check, actual native load/lease and Android offline processing, 16 KiB artifact alignment, installed notices and phone accessibility still pending. No Gradle assembly, CI, deployment or signing.
- Next independent batch: PK-P06 host-only ad eligibility, consent/test-ID fail-closed boundaries and tests. No release ad IDs or real traffic. APK remains last.

## Test-ad eligibility and callback safeguards

- PK-P06-02: host policy accepts only a fresh verified-result transition, requires three distinct verified jobs and a 120-second minimum interval, and ignores startup, Back, editor, prompts, save/share/export and duplicate gestures. A no-fill, missing consent, offline, or revoked foreground offer can never present later on its own.
- Optional rewarded eligibility is separate: require a disclosed, affirmative choice and matching SDK earned-reward callback. Missing, failed or duplicate callbacks do not create a grant. Live inventory is deliberately rejected.
- Analyzer clean and 11 targeted Flutter checks passed. This does not initialize an SDK, load a consent form or request an ad, nor change the app's UI. Actual UMP/SDK and Android review acceptance for QA-09–11 remain open.

## Debug-only Test ads consent and sample loading

- A developer may opt in with `pixelkit.dev.ads=true` and `PIXELKIT_TOOL_PREVIEW=true`. Settings visibility needs a legitimate native capability response. App/screen opening performs a passive query only. Consent refresh, eligible Privacy choices and loading Google's demo interstitial are separate manual operations. No ad is shown or retained and no reward is offered. Default app and offline file work do not require this SDK.
- Strict typed replies fail closed; cancel/background invalidates session readiness and drops late callbacks. The native process guard serializes consent changes, checks current UMP eligibility and validated network before loading, and does not release a cancelled UMP operation until its callback retires. The opt-in SDK has a startup manifest provider; real traffic behavior is outside host evidence. SDK-generated startup behavior must be measured before any wider activation.
- Evidence: analyzer clean; suite passed 268 Flutter tests, with 23 focused app/Settings/channel checks re-run after fail-closed routing hardening, 24 Kotlin session guard checks and direct Kotlin source compilation against exact Google SDKs and Android 36/Flutter. No Gradle build, merged manifest/APK, actual consent display/ad request, device or CI.
- Next: wire policy to a verified-result transition before any display exists. Keep no-fill, export, offline use, and test-only isolation. Record authorized device acceptance separately.

- Follow-up: a repeat/blocked/error reply after an earlier successful sample load preserves only the diagnostic receipt. It never permits a second load or a display. Unknown and contradictory replies still fail closed. Analyzer clean; all 11 targeted service and Settings screen cases passed.


## Confirmed temporary file cleanup (PK-P02-03)

- Settings exposes the cleanup only when the native bridge exists, and asks for confirmation before calling it. Reports exact files/bytes removed, failures and incomplete scans instead of a generic success.
- Native cleanup inspects at most 1,024 entries per allowlisted bucket: image, PDF and video private imports, and private result stages. Only unused regular UUID files strictly older than 24 hours qualify. No symlinks or recursive deletion. A process-wide registry now protects a stage across Android activity/engine recreation and between native reservation and Dart verification. Device restart/process kill retires in-memory ownership; qualifying old orphans can later be pruned.
- User files, Gallery/SAF receipts, History, share copies, scratch/cache outside these buckets and active drafts are unaffected. Startup pruning of these four buckets uses the same fenced policy. Other share/scratch retention policies are unchanged.
- Host checks cover receipt/UI confirmation, age boundary, four-bucket scope, active writes and recreation, expired orphans, non-recursion, symlinks and bounded/partial results. Real Android recreation, low-storage and filesystem behavior remain part of device acceptance.

## Ad-free browse after a verified photo result

- All eight shared photo editors can return to Tools explicitly after a current, locally verified result. When no saved file exists for that exact result the editor asks before discarding the staged output. Cancel leaves the result and Save available. A dirty/failed/cancelled rerun invalidates its old navigation receipt without erasing the older result or saved copy.
- The receipt is opaque and scoped to the mounted editor instance. It carries no filename, media, path or user identifier. Duplicate presses and stale routes cannot pop twice. Back, Save, Share and normal navigation do not invoke it. This is ad-free navigation; no SDK request or presentation was attached.
- Releases a completed but unadopted private photo stage if the editor unmounts before it can publish it. Device and any eventual ad placement acceptance are still pending.

Analyzer clean and the exact integrated Flutter suite passed all 280 tests, including the Home → real PNG compressor → discard confirmation → Tools regression, with no ad request. Native cache probe and combined direct Android 36/Flutter Kotlin compilation passed; 24 existing Ads and 84 existing image/PDF/MP4 JVM checks also passed. No APK, deployment, GitHub Actions, or device testing.

## Privacy and permission release inventory (PK-P07-01)

- Source audit separates app-local file operations, Android providers and selected sharing targets, and optional SDK initialization/diagnostics. Records exact packaging checks for permissions, startup providers, outbound SDK behavior, backup/transfer and Data Safety before any release.
- Debug Settings now discloses that the opt-in SDK provider can start at app launch, distinct from manual consent checks and sample loading. Default/offline tools do not gain a network dependency. Device-to-device backup behavior is not asserted without artifact and OEM testing.
- Evidence: analyzer clean and all four Settings privacy/help widget checks passed, including the startup notice only in opted debug. No packaged or Play evidence.

## Verified-result ad placement contract (PK-P06-02)

- The host-only coordinator binds one app-scoped policy to opaque verified-result receipts and a strictly preloaded presentation port. Local Tools navigation continues immediately with no port, no consent, offline/no fill, stale inventory, a skipped claim or a failed show. It does not wait for SDK loading, ask for consent, or reuse an earlier route.
- Readiness must stay current at the claim; exactly one SDK attempt can continue the exact route after its terminal event. Retired routes and duplicate/stale callbacks cannot navigate. A missing terminal keeps future ads suppressed without blocking other current local exits.
- Targeted analysis clean. 22 new coordinator cases plus the 11 previous ad-policy checks pass (33). No app route, metadata reporting, or SDK show adapter uses this host contract yet. The existing debug diagnostic drops loaded demo handles; it cannot satisfy a true native claim. Validate the scoped Android request/terminal protocol on real test-only devices before connecting a presentation path. No deployment or publishing.

## In-app PDFium native notices (PK-P04-01 / PK-P07-01)

- Settings offers a separate offline **PDFium native notices** entry only after all 22 opted debug assets are confirmed against their reviewed hashes. No PDFium load or user-file path is needed. Selected texts are read by exact allowlist and rechecked, bounded to 32 KiB each / 192 KiB total. The verified original FreeType ISO-8859-1 text is displayed faithfully, the other 21 use strict UTF-8.
- Analyzer clean and all 310 Flutter host tests passed; 22 targeted checks included Settings gating and native notice UI/service; Kotlin compiled directly against Android 36 and Flutter, and the checked host bundle probe verified all 22 originals, traversal/missing/tamper/oversize rejection and recheck. Flutter registry remains separate. No Gradle, APK, installed visibility or device behavior verified.

## Android bootstrap non-build preflight (PK-P00)

- Prior Gradle log stopped in Flutter's included build on unresolved Kotlin DSL plugin marker `6.5.7`; underlying repository transport cause unverified. Local file-only doctor confirms cached Gradle 9.5.0 + API/Build Tools 36, but missing full JDK compiler/archiver, Android license file and Flutter-pinned NDK. Earlier direct JVM sources checked Android API types but not this build configuration.
- Bash syntax and ready/partial/no-execution fixtures passed. Current cloud run returned the expected four missing file checks. No Gradle/Flutter tasks were invoked by the new preflight, no licenses accepted, and no Android artifact created.

- The full Java 21 JDK is now checksum-verified and available locally. Configuration-only offline and online `help` still stop at Flutter Kotlin DSL `6.5.7`; the online log confirms the current build machine cannot reach the Plugin Portal over its configured route. No application configuration, compilation or APK/AAB. SDK license and pinned NDK are independent, still missing locally.

## App-private backup/transfer exclusions (PK-P07-01)

- Android manifest preserves `allowBackup=false` and now references legacy full-backup and Android 12+ cloud/device-transfer rules. The documented app-private root/files/preferences/database/per-app external and device-protected domains are excluded without adding permissions. Rules do not delete or transfer user-selected original or saved Files/Gallery exports; verify receiving-device migration and merged manifests before declaring actual behavior.
- Four host manifest/rule contract checks passed, and SDK 36 `aapt2 compile` produced the two resource representations. No APK link, Gradle build, OEM transfer, or Play action.

## Store listing and screenshot capture draft (PK-P07-01)

- [Draft copy and six-shot capture plan](docs/PK-P07_STORE_LISTING_DRAFT.md) use the approved violet direction, separate each verified-tool gate from release claims, and define exact required asset sizes and accessibility/rights checks using Play documentation.
- Verified the draft title/short/full lengths (29/61/638) and all six alt texts. The name is a candidate; screenshots and final artwork use evidence from an accepted build. No asset was presented as an installed app screenshot; no Console changes or publishing.

## Native violet launch appearance (PK-P01 / PK-P07-01)

- Retains the existing violet glyph and app label/package. Adds adaptive Android launcher layers with a centered 48dp glyph in the 66dp safe zone, an API 33 monochrome variant, and a legacy vector fallback.
- Uses native Android 12+ light/dark splash theme resources with the same mark, and a consistent opaque legacy startup window and Flutter theme handoff. No new activity, startup hold, dependency, permission, or store image. Backup/transfer rules are unchanged.
- Six launch source contracts and four existing backup contracts passed; Android Build Tools 36 `aapt2 compile` processed all 14 source resources. Merged/link, masked icons, cold/warm splash and actual device transitions still need the Android build and physical checks.

## Reproducible synthetic device fixtures (PK-P07-01)

- [Fixture pack and export oracle](tool/android_review/FIXTURES.md) produce nine small inputs for photo transparency/orientation, searchable PDFs, exact ASCII/Unicode QRs, synthetic OCR text and audible/silent MP4. No real media or binary fixture is committed.
- Independent desktop generation produced byte-identical packs and manifests (105,336 input bytes excluding manifest). Oracle verified eight media exports plus OCR text and both QR payloads, and rejected tampered input, incorrect dimensions, wrong PDF page order and wrong QR payload. This is synthetic host proof, not app or Android-device acceptance.

## PRD-to-tracker source guard

- Four static checks compare the tracker to the approved specification: all 13 roadmap phases, engineering coverage for each, all 56 original tool acceptance criteria and their expected phase dependencies, and a distinct row for each of the 15 QA scenarios. Missing/duplicate or incomplete rows fail. This guards the plan, not Android implementation or release status.

## Narrow editor empty states (QA-02 and QA-12)

- Real Tools catalog opened all 15 editors at 320×480, 2× text and dark mode in the host run with the pinned Linux PDFium capability enabled. No Flutter overflows. The 14 file tools retained reachable primary targets, did not solicit an input on arrival, and allowed retry after mocked picker cancellation.
- QR's empty-input guard leaves the primary action reachable with a simulated keyboard and starts no job. The default, no-native-fixture run still checks both PDF empty widgets directly without pretending PDFium is registered.
- Analyzer clean and all 326 Flutter host tests passed with both exact PDFium fixtures enabled. Added 16 host tests; no shell or editor implementation change needed for the assessed states. Real Android layout, TalkBack, OS picker and edited/result state coverage remain separate.

## Real T01 12 MP desktop benchmark (PK-P07-01 / PK-P12-01)

- [Offline compression benchmark](tool/android_review/COMPRESSION_BENCHMARK.md) generates a fixed, varied 4000×3000 synthetic JPEG outside the repo and runs the actual isolated T01 engine at quality 80. The integration replay recorded 1 warmup and 5 measured samples: engine minimum/median/maximum 2.355/2.416/2.441 s, worker wall median 2.439 s. The output reopened as the same 4000×3000 JPEG at 4,813,983 bytes from 10,842,976 bytes, 55.6% smaller, with unchanged source SHA and zero invariant failures.
- A separate host trial at a 512 KiB target met the limit using quality 1 (342,684 bytes); this is not a visual-quality claim. A truncated input returned typed `corruptInput` without output. All durations are desktop Dart host evidence, not proof of Android <5 s, startup latency, UI responsiveness or device memory. The benchmark and docs are committed, not images/reports. No APK, CI or ads.

## Narrow loaded editor keyboard and crop fixes (QA-12)

- Resizer Width now offers IME **Next** to Height, and Height offers Done. At 320×480 / 2× dark, tested both directions of aspect locking and an actual decoded resized PNG.
- Crop capture is scoped to the frame and nearby handle. Vertical target drags move the frame without moving the page; drags in the gutter still scroll. Tested diagonal corner resize, exact fields and exported PNG pixels.
- Loaded host regressions also exercised real Watermark JPEG preview/result, verified local save plus sharing through mocked Android ports, and QR generation/editor result actions. Ten focused checks passed, including four new loaded-route tests. Analyzer clean and all 330 Flutter host tests passed with pinned Linux PDFium enabled. No claim about physical touch, keyboard or TalkBack; Android package/device acceptance still pending.

## Resizer lifecycle and late temporary receipts (QA-06 and QA-07)

- The actual catalog route held its Resizer state, aspect lock, dimensions, original and real verified PNG through host portrait → wide → portrait layout and simulated pause/resume. No new picker, ad request, save or History write was triggered.
- Deterministic platform-channel barriers forced two distinct late results: a valid picker return after a busy editor is torn down, and output allocation after canceling a real codec task. The abandoned import or output stage is released exactly once, never adopted or recorded as success, and source release waits for an active job to retire.
- The host also verifies that normal system Back is guarded when busy; forced teardown is deliberately not the normal Android Back path. Three new tests and five adjacent checks passed; analyzer clean and all 333 Flutter host tests passed with the pinned Linux PDFium fixture. Android permissions/provider callbacks, activity relaunch, OS process death and actual viewer behavior still require device checks.

## Native one-use test ad claim proof (PK-P06-02, unwired)

- Added a [pure Kotlin claim/terminal contract](android/app/src/nativeAds/CLAIMS_CONTRACT.md) for a future separately opted Android review adapter. Reserving cannot call display. Commit validates short deadline, exact loaded object and route, foreground/focus/connectivity/consent and latest adapter generation, and consumes the object before invoking a possible display. An uncertain invocation cannot unlock a second presentation without the exact SDK terminal callback or resurrect a retired route.
- All 59 standalone JVM checks passed with Kotlin 2.3.20 and full Java 21. The current load-only test bridge remains unchanged, with no adapter registration or app UI capable of displaying an ad. Closing a Flutter channel request on timeout is not proof that a native show never happened; validate real asynchronous claim/terminal and device policy before wiring. No SDK/ad calls, Android app artifact, CI, or deployment.
