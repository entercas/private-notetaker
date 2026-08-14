# Network audit

Hardening-pass audit of every network touchpoint in the codebase, checked against the
non-negotiable constraints in `CLAUDE.md` (audio never leaves the device; only transcript text
crosses the network, and only to the user's own VM).

Audited: 2026-07-12 (WhisperKit era); re-audited 2026-08-08 when adding FluidAudio 0.15.5,
and 2026-08-14 when transcription moved to Apple's SpeechAnalyzer
(`NotetakerKit/Package.resolved`).
Method: grep of all Swift sources (app + resolved package checkouts) for `URLSession`,
`URLRequest`, `NWConnection`, socket APIs, data/download/upload tasks, and hardcoded URLs;
plus a scan of FluidAudio internals for telemetry/analytics frameworks (none found).

**Verdict: exactly three app-side network touchpoints exist, all permitted. No third-party
telemetry, analytics, or unexpected endpoints were found.**

## 1. System speech-model download via AssetInventory (one-time, permitted)

_2026-08-14: transcription switched from WhisperKit to Apple's SpeechAnalyzer
(`whisperkit-baseline` git tag preserves the old engine). This touchpoint changed
accordingly; the WhisperKit/Hugging Face path no longer exists in the app._

- **Code path**: `SpeechEngine.ensureAssets(for:)` →
  `AssetInventory.assetInstallationRequest(supporting:)` → the **operating system**
  downloads Apple's on-device speech model as a managed system asset.
- **What it sends**: the download is performed by the OS, not the app, against Apple's
  asset servers — the same mechanism Keyboard/Dictation models use. The app only asks
  for the asset; no audio, transcripts, or identifiers are involved.
- **What it receives**: the system speech model, stored and managed by the OS (shared
  across apps; not in this app's container).
- **When**: first transcription on a device that doesn't already have the model (many
  devices already do, via system dictation).
- **Why permitted**: same category as the previous engine's model download — one-time
  model provisioning; inference then runs entirely on-device with no authorization or
  server round-trips (`SpeechTranscriber` is Apple's fully on-device module).

## 2. `POST /summarize` to the user's own VM (permitted)

- **Code path**: `NotesService` → `SummarizerClient.summarize(transcript:meetingTitle:)` →
  `URLSession.data(for:)` against
  `https://private-notetaker-summarizer.taile0c028.ts.net/summarize` (user-editable base URL,
  `summarizerBaseURL` in UserDefaults; the legacy plain-http default is migrated).
- **What it sends**: JSON containing transcript text, speaker labels, segment timings, and the
  meeting title. Never audio, never audio-derived embeddings, never file paths.
- **What it receives**: `{summary, key_points, action_items, title}`; stored in the encrypted
  session store.
- **When**: only on explicit user action ("Generate Notes" / "Retry"), plus automatic retries
  of a user-initiated request that hasn't succeeded yet (offline queue).
- **Why permitted**: transcript text to the user's own VM is the designed data flow. The VM has
  no public ingress; the MagicDNS hostname resolves only inside the user's tailnet. As of
  2026-08-08 the endpoint is HTTPS: `tailscale serve` on the VM terminates TLS with a
  Tailscale-managed certificate and proxies to the FastAPI service, which is bound to
  localhost only. The `NSAllowsArbitraryLoads` ATS exception has been removed from both
  targets; default ATS policy applies. Tailnet ACLs restrict the flow to the user's iPhone
  and Mac reaching the VM on 443 (plus Mac→VM SSH).

## 3. FluidAudio diarization model download (one-time, permitted)

- **Code path**: `TranscriptionService` → `SpeakerDetector.labelSpeakers(in:audioURL:)` →
  `OfflineDiarizerManager.prepareModels()` → FluidAudio's `ModelHub` / `HFClient`
  (endpoint `https://huggingface.co`, repo `FluidInference/speaker-diarization-coreml`).
- **What it sends**: HTTPS GETs for the five diarization model files (~180 MB total). No
  audio, no transcripts, no identifiers beyond what any HTTPS fetch carries.
- **What it receives**: CoreML models, cached under
  `Application Support/FluidAudio/Models/`; diarization then runs entirely on-device
  (Neural Engine).
- **When**: first speaker detection only. FluidAudio makes **no** hub
  metadata calls once models are cached. As a backstop, `SpeakerDetector` flips
  `ModelHub.offlineMode = true` whenever the cache is complete, which makes any unexpected
  network attempt throw (`DownloadError.networkDisabled`) rather than connect.
- **Why permitted**: same category as touchpoint 1 — one-time model download; inference is
  local. The audio file is read from disk and never transmitted; only the derived
  "Speaker N" labels are stored (in the encrypted session store).
- **Note**: FluidAudio also ships ASR, TTS, VAD, and streaming-diarizer modules with their
  own HF download paths (including a `bert-base-chinese` reference in TTS). This app only
  invokes `OfflineDiarizerManager`; the rest is compiled but dead code. The only live remote
  endpoint in the whole package is `huggingface.co`; no telemetry or analytics.

## Confirmed non-touchpoints

- **AudioRecorder / SessionStore / TranscriptionService (inference) / Diarizer /
  SessionExporter / AppLock / TitleSuggester**: no network APIs at all. Audio is captured and
  read only from local files; gap-based turn splitting and title suggestion are pure text/
  timing heuristics; export builds a local string. Voice-based diarization inference
  (touchpoint 3's models) also runs fully on-device.
- **swift-argument-parser** (FluidAudio transitive dependency): CLI parsing only, no network.
- **No CloudKit yet**: sync (build-plan phase 9) is not implemented; nothing registers cloud
  containers.
- **Sandbox backstop (macOS)**: the app has only `com.apple.security.network.client` — it can
  make outbound connections but cannot listen; removing that entitlement would break both
  permitted touchpoints and nothing else.

## Server side (for completeness — runs on the user's VM, not the device)

- `services/summarizer/main.py` calls Ollama at `http://localhost:11434` (same VM) and listens
  on the tailnet only; the VM has no public IP (`infra/main.tf`).
- `tailscaled` on the VM talks to the Tailscale coordination plane for NAT traversal; meeting
  content never transits it (WireGuard is end-to-end).

## Re-audit triggers

Re-run this audit when: bumping FluidAudio (new versions could add telemetry), adding
CloudKit sync (phase 9), or adding any new dependency.
