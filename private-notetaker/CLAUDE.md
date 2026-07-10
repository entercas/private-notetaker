# Project context for Claude Code

This file is read automatically by Claude Code at the start of sessions in this repo. Keep it
updated as decisions get made — it's the source of truth for "why did we do it this way."

## What this is

A private, self-hosted dictation + AI meeting-notes app for iPhone and Mac. Functionally similar
to Wispr Flow (dictation) and Granola (AI notetaker), built from scratch because the user cannot
send confidential corporate conversations through third-party SaaS tools.

Do not copy code, assets, or branding from Wispr Flow or Granola. This is an independent
implementation of the *category* of product (voice dictation + AI meeting notes), not a clone
of their codebase or trademarks.

## Non-negotiable architecture constraints

1. **Audio never leaves the device.** All ASR and diarization happen on-device. No audio file,
   audio stream, or audio-derived embedding is ever transmitted off-device.
2. **Only transcript text crosses the network**, and only to the user's own private VM.
3. **No public ingress to the VM.** The VM has no public IP exposed for the app traffic path —
   reachable only over Tailscale. SSH access is via GCP IAP tunneling, not a public IP either.
4. **No third-party AI APIs** for transcription or summarization. On-device Whisper (via
   WhisperKit) for ASR, self-hosted Ollama + Gemma for summarization.
5. **Secrets never get committed.** Tailscale auth keys, GCP credentials, and `.tfvars` files
   are gitignored. Terraform state should be stored in a private GCS backend, not committed.

## Stack decisions

- **iOS/macOS app**: SwiftUI, shared Swift Package for models/business logic across both targets.
- **ASR**: WhisperKit (CoreML Whisper port), on-device.
- **Diarization**: v1 is voice-activity segmentation + manual speaker labeling. On-device
  speaker-embedding clustering is a v2 stretch goal — do not add a cloud diarization API.
- **Local storage**: encrypted (`NSFileProtectionComplete`), synced via CloudKit private database
  or a custom sync layer — no third-party sync backend that reads plaintext.
- **Cloud summarizer**: GCP VM, Ollama + Gemma, FastAPI wrapper (see `services/summarizer/`).
- **Networking between app and VM**: Tailscale. The app authenticates to the tailnet, not to a
  public API gateway.
- **Infra as code**: Terraform (`infra/`) + cloud-init (`infra/cloud-init.yaml`).

## Current phase

Track progress against `docs/BUILD_PLAN.md`. Update the checklist in `README.md` as phases land.

## Conventions

- Prefer small, testable increments per Claude Code session — one phase at a time, not the
  whole app in one pass.
- When adding new cloud/network surface area, re-check it against the "non-negotiable
  architecture constraints" above before implementing.
- Terraform: all sensitive variables (`gcp_project_id`, `tailscale_auth_key`) are declared with
  `sensitive = true` and supplied via `terraform.tfvars` (gitignored) or `TF_VAR_*` env vars —
  never hardcoded.
