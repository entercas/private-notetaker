# Project Summary — Private Notetaker

_Last updated: 2026-08-12. A living record of what was built, how, and why.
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
| Version | 1.0.0, build 3 — submitted for App Review 2026-08-12 |
| Minimum OS | iOS 17 / macOS 14; iPhone-only on iOS (`TARGETED_DEVICE_FAMILY 1`) |
| Project generation | XcodeGen (`project.yml`); `.xcodeproj` is gitignored and regenerated |
| Code layout | Thin app targets in `App/`; all logic in the `NotetakerKit` Swift package; `NotetakerActivityKit` sub-product shares Live Activity types with the widget extension |
| Privacy label | Data Not Collected; `ITSAppUsesNonExemptEncryption = false` |

## Feature inventory (all shipped in 1.0)

**Recording** — one-tap record from the session list (auto-start on navigate), pause/resume
(single file, engine-pause based), Bluetooth mics (HFP via `.allowBluetooth`),
mid-recording route-change recovery with format conversion, input-device transparency,
background recording with the screen off (`UIBackgroundModes: audio`), Lock Screen +
Dynamic Island Live Activity with a system-driven timer.

**Transcription** — WhisperKit (CoreML Whisper) on the Neural Engine; user-selectable
model (base / small / medium / large-v3-turbo) with per-platform defaults (small on
iPhone — medium exceeded the iOS per-app memory limit; medium on Mac); offline-first
loading (zero network once cached — WhisperKit's `download()` is bypassed because it
always makes a hub metadata call); corrupt/partial cache self-heal (marker-file checks +
wipe-and-redownload); low-battery advisory for heavy models.

**Speaker detection** — v1: gap-based turn splitting + manual labeling. v2: FluidAudio
(pyannote-class CoreML pipeline, on-device) clusters voices and labels turns
automatically after transcription; time-overlap mapping onto Whisper segments; manual
correction remains first-class; `ModelHub.offlineMode` enforced once models are cached.

**Titles** — on-device `TitleSuggester` names recordings from transcript content the
moment transcription finishes (filler-word skipping); the summarizer's smarter title
replaces it when notes are generated; user renames always win (`userRenamed` flag).

**AI notes (self-hosted)** — summary, key points, action items, title from the user's own
server; offline queue with persisted pending flag + exponential backoff; cancel/restart
controls on every state; stuck-generation escape hatch; gated entirely until a server URL
is configured (no baked-in endpoint in the distributed binary); live URL validation row in
Settings; scheme-less hostnames normalized to https.

**Storage & security** — AES-GCM encrypted store (key in Keychain), `NSFileProtectionComplete`
on finalized recordings, optional Face ID / Touch ID app lock (relock after >1 min
backgrounded, no content rendered pre-auth), no analytics/telemetry of any kind.

**Organization & retrieval** — projects (single group per recording), pinning, archiving
(collapsed bucket, retains project), full-text on-device search across titles, projects,
notes, transcript text, and speaker names with match-context lines; archived items included.

**Output** — chat-style transcript page (speaker avatars, per-speaker colors, bubbles),
Markdown export via share sheet, separate Copy Notes / Copy Transcript, one-line notes
summary in list rows.

## Server (Part 2 — optional, user-hosted)

- **Infra**: GCP `e2-standard-4`, Terraform (`infra/`) + cloud-init; no public IP; egress
  via Cloud NAT; admin over Tailscale SSH (IAP SSH exists but is currently broken —
  key rejected server-side; rainy-day fix).
- **Stack**: Ollama running **gemma3:4b** (switched from gemma2:9b, which took minutes per
  meeting-length transcript on CPU and caused HTTP 500 timeouts; 4b does a 6-minute
  meeting in ~40 s warm) with `keep_alive 24h`; FastAPI `/summarize` bound to
  `127.0.0.1:8787`; 280 s internal timeout (below the app's 300 s).
- **Transport**: `tailscale serve` terminates TLS with a Tailscale-managed certificate on
  the MagicDNS hostname; plain http and the raw-IP path are dead; tailnet ACLs
  (default-deny) allow only the user's devices → VM:443 and admin → VM:22.
- **Contract**: `POST /summarize` with `{transcript:[{speaker,text,start_seconds,end_seconds}],
  meeting_title}` → `{summary, key_points, action_items, title}`.

## Distribution state

- **iOS**: public App Store release, v1.0 build 3 in review (submitted 2026-08-12,
  manual release). Earlier attempts: build 1 rejected at validation for missing
  orientations (90474); iPad screenshot requirement resolved by going iPhone-only;
  build 3 validation initially failed on the widget extension's missing
  `CFBundleDisplayName`.
- **Signing**: paid Apple Developer Program (Individual), team `YQSS8GQ6Y4`.
- **Public assets**: GitHub repo public; GitHub Pages serves the privacy policy and
  self-hosting guide from `docs/`.
- **macOS**: Xcode-run install; Developer ID + notarization is a future task.

## Hard-won lessons (the expensive ones)

1. **Raw IPs are not ATS-exempt** — plain http to a Tailscale IP needs
   `NSAllowsArbitraryLoads` (later removed entirely by moving to HTTPS over MagicDNS).
2. **WhisperKit's `download()` always phones the hub**, even fully cached — offline
   support requires bypassing it with a local `modelFolder`.
3. **`.mlmodelc` directory existence ≠ a usable model** — interrupted downloads leave
   shells that pass naive checks and fail CoreML parsing; check marker files and
   self-heal.
4. **Whisper medium is jetsam bait on iPhone** — the CoreML load spike exceeds the
   per-app memory limit; default small on iOS and warn on heavy models.
5. **Model size vs. CPU-only inference is a product decision** — gemma2:9b was
   "better" and unusable; gemma3:4b is the right trade on this hardware.
6. **Distributed binaries can't carry personal infrastructure** — the baked-in server
   URL had to become user configuration, with the UI gated and observable
   (`@AppStorage`, not raw UserDefaults reads, or views don't update).
7. **App Store validation nits**: orientations required (90474), embedded extensions
   need `CFBundleDisplayName` (90360), iPad support demands iPad screenshots, and the
   ASC UI needs a save + hard refresh before "Add for Review" enables.

## Remaining roadmap

- **In review**: 1.0(3) — awaiting Apple verdict.
- **Planned**: Personal/Work workspace split (per-workspace summarizer URL; work VM over
  corporate Tailscale); iPhone ↔ Mac sync (CloudKit private DB — deliberately deferred);
  chunked summarization server-side if long meetings outgrow single-shot generation;
  Developer ID notarized Mac build; IAP SSH repair.
