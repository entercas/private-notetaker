# Project Summary — Private Notetaker

_Last updated: 2026-08-15. A living record of what was built, how, and why.
Companion to [ARCHITECTURE.md](ARCHITECTURE.md) (design), [BUILD_PLAN.md](BUILD_PLAN.md)
(original phase plan), and [NETWORK_AUDIT.md](NETWORK_AUDIT.md) (network surface)._

## What this is

A fully private dictation + AI meeting-notes app for iPhone and Mac, built from scratch
because confidential conversations must not transit third-party SaaS. Independent
implementation of the product category served by tools like Wispr Flow and Granola, with
the core assumption inverted: **no third party ever touches content.**

## App details

| | |
|---|---|
| App Store name | **Private Notetaker** (public distribution) |
| iOS bundle ID | `com.rahultn.privatenotetaker` |
| Widget extension | `com.rahultn.privatenotetaker.widgets` ("Recording Status") |
| macOS bundle ID | `com.rahultn.privatenotetaker.mac` (direct/Xcode install only, not on the Store) |
| Version | 1.0.0, build 5 |
| Minimum OS | iOS 26 / macOS 26 (raised from 17/14 when switching to Apple SpeechAnalyzer) |
| Project generation | XcodeGen (`project.yml`); `.xcodeproj` is gitignored and regenerated |
| Code layout | Thin app targets in `App/`; all logic in the `NotetakerKit` Swift package; `NotetakerActivityKit` sub-product shares Live Activity types with the widget extension |
| Privacy label | Data Not Collected; `ITSAppUsesNonExemptEncryption = false` |

## Feature inventory (all shipped in 1.0)

**Recording** — one-tap record from the session list (auto-start on navigate), pause/resume
(single file, engine-pause based), Bluetooth mics (HFP via `.allowBluetooth`),
mid-recording route-change recovery with format conversion, input-device transparency,
background recording with the screen off (`UIBackgroundModes: audio`), Lock Screen +
Dynamic Island Live Activity with a system-driven timer.

**Transcription** — Apple SpeechAnalyzer (system on-device speech framework, iOS 26+/macOS
26+); live transcription streams during recording at natural phrase boundaries (no fixed
chunk cuts), post-hoc full-file analysis via `analyzeSequence`; single system model managed
by `AssetInventory` (one-time download, zero network once cached); no model picker or battery
advisory needed.

**Speaker detection** — v1: gap-based turn splitting + manual labeling. v2: FluidAudio
(pyannote-class CoreML pipeline, on-device) clusters voices and labels turns automatically
after transcription; time-overlap mapping onto SpeechAnalyzer segments; manual correction
remains first-class; `ModelHub.offlineMode` enforced once models are cached. "Detect
Speakers" button lives in the TranscriptView toolbar and only appears when segments are
unlabeled (auto-runs on transcription; button is the re-run escape hatch).

**Titles** — on-device `TitleSuggester` names recordings from transcript content the
moment transcription finishes (filler-word skipping); the summarizer's smarter contextual
title replaces it when notes are generated; user renames always win (`userRenamed` flag).

**AI notes (self-hosted)** — detailed Granola-style summary, key points with full context,
action items with owners; full-page `AINotesView` (linked as "View AI Summary" from the
session detail, parallel to "View Transcript"); one-line summary preview in list rows and
session detail; offline queue with persisted pending flag + exponential backoff; cancel/restart
controls on every state; stuck-generation escape hatch; gated entirely until a server URL
is configured (no baked-in endpoint in the distributed binary); live URL validation row in
Settings; scheme-less hostnames normalized to https.

**Storage & security** — AES-GCM encrypted store (key in Keychain, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`),
`NSFileProtectionComplete` on finalized recordings, optional Face ID / Touch ID app lock
(relock after >1 min backgrounded, opaque overlay on `scenePhase != .active` so the
iOS app-switcher screenshot never captures session content), no analytics/telemetry of any kind.

**Organization & retrieval** — projects (single group per recording), pinning, archiving
(collapsed bucket, retains project), full-text on-device search across titles, projects,
notes, transcript text, and speaker names with match-context lines; archived items included.

**Output** — chat-style transcript page (speaker avatars, per-speaker colors, bubbles),
full-page AI Summary view (summary paragraphs, key points, action items), Markdown export
via share sheet, Copy Notes / Copy Transcript.

**Privacy manifest** — `PrivacyInfo.xcprivacy` in both the iOS app and widget extension
targets declares `NSPrivacyAccessedAPICategoryUserDefaults` (reason `CA92.1`); required
by App Store validation.

## Server (Part 2 — optional, user-hosted)

- **Infra**: GCP `e2-standard-4`, Terraform (`infra/`) + cloud-init; no public IP; egress
  via Cloud NAT; admin over Tailscale SSH (IAP SSH exists but is currently broken —
  key rejected server-side; rainy-day fix).
- **Stack**: Ollama running **gemma3:4b** (switched from gemma2:9b, which took minutes per
  meeting-length transcript on CPU and caused HTTP 500 timeouts; 4b does a 6-minute
  meeting in ~40 s warm) with `keep_alive 24h`; FastAPI `/summarize` bound to
  `127.0.0.1:8787`; 280 s internal timeout (below the app's 300 s).
- **Transport**: `tailscale serve` terminates TLS with a Tailscale-managed certificate on
  the MagicDNS hostname (`private-notetaker-summarizer.taile0c028.ts.net`); plain http
  and the raw-IP path are dead; tailnet ACLs (default-deny) allow only the user's
  devices → VM:443 and admin → VM:22.
- **Contract**: `POST /summarize` with `{transcript:[{speaker,text,start_seconds,end_seconds}],
  meeting_title}` → `{summary, key_points, action_items, title}`.
- **Prompt**: rewritten for detailed Granola-style output — full paragraph summary, self-contained
  key points with context, action items with owners, and a specific contextual title
  (e.g. "Q3 Budget Review" not "Team Meeting").

## Distribution state

- **iOS**: public App Store release, v1.0 build 5 pending archive + upload.
  Guideline 2.1 information reply drafted (`docs/APP_STORE_REVIEW_NOTES.md`), screen
  recording captured. Build history: build 1 rejected (missing orientations, 90474);
  build 2 resolved iPad screenshot requirement by going iPhone-only; build 3 failed
  widget `CFBundleDisplayName` (90360); build 4 switched to SpeechAnalyzer engine;
  build 5 adds `PrivacyInfo.xcprivacy`, app-switcher privacy overlay, AI Summary view.
- **Signing**: paid Apple Developer Program (Individual), team `YQSS8GQ6Y4`.
- **Public assets**: GitHub repo public (`entercas/private-notetaker`); GitHub Pages serves
  the privacy policy and self-hosting guide from `docs/`.
- **macOS**: Xcode-run install; Developer ID + notarization is a future task.

## Hard-won lessons (the expensive ones)

1. **Raw IPs are not ATS-exempt** — plain http to a Tailscale IP needs
   `NSAllowsArbitraryLoads` (later removed entirely by moving to HTTPS over MagicDNS).
2. **WhisperKit's `download()` always phones the hub**, even fully cached — offline
   support required bypassing it with a local `modelFolder`. Moot after the SpeechAnalyzer
   switch; the OS manages the asset.
3. **`.mlmodelc` directory existence ≠ a usable model** — interrupted downloads leave
   shells that pass naive checks and fail CoreML parsing; check marker files and
   self-heal. (WhisperKit-era; no longer applies.)
4. **Whisper medium is jetsam bait on iPhone** — the CoreML load spike exceeds the
   per-app memory limit. Moot after SpeechAnalyzer switch.
5. **Model size vs. CPU-only inference is a product decision** — gemma2:9b was
   "better" and unusable; gemma3:4b is the right trade on this hardware.
6. **Distributed binaries can't carry personal infrastructure** — the baked-in server
   URL had to become user configuration, with the UI gated and observable
   (`@AppStorage`, not raw UserDefaults reads, or views don't update).
7. **App Store validation nits**: orientations required (90474), embedded extensions
   need `CFBundleDisplayName` (90360), iPad support demands iPad screenshots, and the
   ASC UI needs a save + hard refresh before "Add for Review" enables.
8. **`PrivacyInfo.xcprivacy` is required** for any app using `UserDefaults` — App Store
   will flag its absence. Each target (app + extensions) needs its own manifest.
9. **iOS app-switcher screenshots fire on `.inactive`, not `.background`** — the blur/lock
   overlay must be applied at `.inactive` or the snapshot captures live content.

## Remaining roadmap

- **Next**: archive build 5, upload to App Store Connect, attach to Guideline 2.1 reply
  with screen recording, submit.
- **Planned**: Personal/Work workspace split (per-workspace summarizer URL; work VM over
  corporate Tailscale); iPhone ↔ Mac sync (CloudKit private DB — deliberately deferred);
  chunked summarization server-side if long meetings outgrow single-shot generation;
  Developer ID notarized Mac build; IAP SSH repair.
