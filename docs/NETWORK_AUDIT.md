# Network audit

Hardening-pass audit of every network touchpoint in the codebase, checked against the
non-negotiable constraints in `CLAUDE.md` (audio never leaves the device; only transcript text
crosses the network, and only to the user's own VM).

Audited: 2026-07-12, at WhisperKit 1.0.0 (`NotetakerKit/Package.resolved`).
Method: grep of all Swift sources (app + resolved package checkouts) for `URLSession`,
`URLRequest`, `NWConnection`, socket APIs, data/download/upload tasks, and hardcoded URLs;
plus a scan of WhisperKit internals for telemetry/analytics frameworks (none found).

**Verdict: exactly two app-side network touchpoints exist, both permitted. No third-party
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
  `URLSession.data(for:)` against `http://100.72.218.7:8787/summarize` (user-editable base URL,
  `summarizerBaseURL` in UserDefaults).
- **What it sends**: JSON containing transcript text, speaker labels, segment timings, and the
  meeting title. Never audio, never audio-derived embeddings, never file paths.
- **What it receives**: `{summary, key_points, action_items, title}`; stored in the encrypted
  session store.
- **When**: only on explicit user action ("Generate Notes" / "Retry"), plus automatic retries
  of a user-initiated request that hasn't succeeded yet (offline queue).
- **Why permitted**: transcript text to the user's own VM is the designed data flow. The VM has
  no public ingress; the address is reachable only inside the user's WireGuard-encrypted
  Tailscale tailnet, which is also why plain http + `NSAllowsArbitraryLoads` is acceptable
  (see project.yml; migrating to MagicDNS + Tailscale HTTPS certs is a remaining hardening
  item).

## Confirmed non-touchpoints

- **AudioRecorder / SessionStore / TranscriptionService (inference) / Diarizer /
  SessionExporter / AppLock**: no network APIs at all. Audio is captured and read only from
  local files; diarization is a pure timing heuristic; export builds a local string.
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

Re-run this audit when: bumping WhisperKit (new versions could add telemetry), adding CloudKit
sync (phase 9), or adding any new dependency.
