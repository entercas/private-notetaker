# Architecture

## Design principle

Minimize what leaves the device, and control everything that does. Audio is the most sensitive
artifact in this system, so it never leaves the iPhone/Mac. Only text transcripts cross the
network, and only to infrastructure the user owns and reaches over a private mesh network —
never a public endpoint, never a third party.

## Components

### iPhone / Mac app
- SwiftUI, shared Swift Package for models and business logic across both targets.
- Single-tap record/stop (menu bar on Mac, main screen on iPhone).
- WhisperKit for on-device transcription (CoreML Whisper, runs on the Neural Engine).
- Diarization v1: voice-activity segmentation + manual speaker labeling. v2 stretch: on-device
  speaker-embedding clustering for automatic speaker ID — still fully on-device, no cloud
  diarization API.
- Local storage: SQLite or Core Data, encrypted with `NSFileProtectionComplete`.
- Sync: CloudKit private database (Apple can't read plaintext) or a custom sync layer if you'd
  rather not depend on Apple's infrastructure.

### Cloud summarizer (this repo's `infra/` + `services/summarizer/`)
- One GCP VM, no public IP. Reached only via Tailscale (or WireGuard if you prefer to self-host
  the mesh coordination too — Tailscale's coordination server never sees your traffic, only
  handles NAT traversal, but if you want zero third-party involvement at all, headscale is a
  self-hosted alternative to Tailscale's control plane).
- Ollama runs Gemma (2 9B by default; bump to 27B if the VM has GPU headroom and you want better
  note quality at the cost of latency).
- FastAPI wrapper exposes `POST /summarize` — takes transcript segments, returns
  `{ summary, key_points, action_items }`.
- SSH access only via GCP IAP tunneling (`gcloud compute ssh --tunnel-through-iap`), never a
  public IP.

### Data flow
1. User taps record → audio captured locally.
2. WhisperKit transcribes + segments speakers, entirely on-device.
3. Transcript saved to encrypted local store.
4. User (or an auto-trigger) requests notes → app sends transcript JSON over the Tailscale
   tunnel to the VM's `/summarize` endpoint.
5. VM's FastAPI service prompts Gemma via Ollama, returns structured notes.
6. App stores notes alongside the transcript, displays both, offers Markdown/PDF export and
   the native share sheet.

## Threat model notes

- **VM compromise**: worst case exposure is transcript text for meetings that have already been
  summarized — never audio, never voiceprints.
- **Network interception**: Tailscale traffic is WireGuard-encrypted end-to-end; there's no
  plaintext transcript on the wire even on an untrusted network.
- **Device loss**: local store is encrypted via iOS/macOS Data Protection; add a biometric lock
  on the app itself as an additional layer (see build plan, hardening phase).
- **Apple/CloudKit**: if using CloudKit private database for sync, Apple cannot read the
  plaintext content — but if that's not an acceptable trust boundary for a given deployment,
  swap in a self-hosted sync layer instead.
