# Network audit

Hardening-pass audit of every network touchpoint in the codebase, checked against the
non-negotiable constraints in `CLAUDE.md` (audio never leaves the device; only transcript text
crosses the network, and only to the user's own VM).

Audited: 2026-07-12, at WhisperKit 1.0.0; re-audited 2026-08-08 when adding FluidAudio 0.15.5
(`NotetakerKit/Package.resolved`).
Method: grep of all Swift sources (app + resolved package checkouts) for `URLSession`,
`URLRequest`, `NWConnection`, socket APIs, data/download/upload tasks, and hardcoded URLs;
plus a scan of WhisperKit and FluidAudio internals for telemetry/analytics frameworks (none
found).

**Verdict: exactly three app-side network touchpoints exist, all permitted. No third-party
telemetry, analytics, or unexpected endpoints were found.**

## 1. WhisperKit model download (one-time, permitted)

- **Code path**: `TranscriptionService.loadedWhisperKit()` →
  `WhisperKit.download(variant:)` → WhisperKit's vendored Hugging Face Hub client
  (`ArgmaxCore/External/Hub/HubApi.swift`, endpoint `https://huggingface.co`).
- **What it sends**: HTTPS GET requests for the "base" Whisper CoreML model files. Request
  content is only the model repo/file paths — no audio, no transcripts, no identifiers beyond
  what any HTTPS fetch carries.
- **What it receives**: model weights, cached locally; subsequent launches resolve against the
  cache and make no network calls.
- **When**: first transcription only (or after the cache is deleted).
- **Why permitted**: CLAUDE.md designates the one-time model download as the only allowed
  third-party network access. The model then runs entirely on-device.
- **Note**: the WhisperKit package also contains TTSKit and SpeakerKit modules with their own
  hub-download code paths. This app never invokes them; they are compiled but dead code, and
  they use the same huggingface.co endpoint if ever called.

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
- **When**: first speaker detection only. Unlike WhisperKit, FluidAudio makes **no** hub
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
- **swift-argument-parser** (WhisperKit transitive dependency): CLI parsing only, no network.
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

Re-run this audit when: bumping WhisperKit or FluidAudio (new versions could add telemetry),
adding CloudKit sync (phase 9), or adding any new dependency.
