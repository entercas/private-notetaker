# Private Notetaker

A fully private, self-hosted alternative to Wispr Flow (dictation) + Granola (AI meeting notes).

Built because corporate/confidential conversations shouldn't be processed by a third-party SaaS.

## Why this exists

Off-the-shelf tools like Wispr Flow and Granola send audio or transcripts to their own cloud
infrastructure. That's a non-starter for confidential corporate conversations. This project
keeps every sensitive artifact under your own control:

- **Audio never leaves the device.** Transcription and speaker segmentation happen entirely
  on-device (iPhone/Mac), using WhisperKit on the Neural Engine.
- **Only text ever goes to the cloud**, and only to a VM you own, reachable exclusively over
  a private mesh network (Tailscale) — no public ingress, no third party in the loop.
- **Summarization runs on a model you control** (Gemma via Ollama), not a third-party API.

## AI notes require your own server

The app is fully functional standalone (recording, on-device transcription, speaker
detection, organization, export). The **AI notes feature is optional** and only works
against a summarizer server you host yourself — there is no developer-operated backend
and no third-party AI API, by design. Setup guide: [docs/SELF_HOSTING.md](docs/SELF_HOSTING.md).

## Architecture

```
iPhone / Mac app
  ├─ Tap to record
  ├─ WhisperKit: on-device transcription + speaker segmentation
  ├─ Encrypted local store (transcript + audio stay on-device)
  └─ Sends transcript TEXT ONLY, over Tailscale, to →

Your private GCP VM
  ├─ Tailscale (no public IP / no open ports)
  ├─ Ollama running Gemma
  └─ FastAPI wrapper: POST /summarize → { summary, key_points, action_items }

App displays transcript + notes together, exports to Markdown/PDF, native share sheet.
```

See `docs/ARCHITECTURE.md` for the full breakdown and `docs/BUILD_PLAN.md` for the phased
build sequence.

## Repo layout

```
/CLAUDE.md               — context file for Claude Code sessions working in this repo
/infra/                  — Terraform + cloud-init for the GCP VM
/services/summarizer/    — FastAPI wrapper around Ollama
/docs/                   — architecture notes and build plan
/app/                    — (not yet scaffolded) Xcode project — iOS + macOS targets
```

## Status

- [x] Xcode project scaffold (iOS + macOS shared package)
- [x] Recording UI
- [x] On-device transcription (WhisperKit)
- [x] Local encrypted storage
- [x] Speaker diarization v1
- [x] Speaker diarization v2 — on-device voice clustering (FluidAudio)
- [x] Cloud VM infra (Terraform + cloud-init) — starter version in this repo
- [x] Summarizer service (FastAPI + Ollama) — starter version in this repo
- [x] Networking client in app
- [x] Notes display + sharing UI
- [ ] iPhone ↔ Mac sync
- [ ] Security hardening pass

## Publishing to GitHub

This repo is safe to publish as-is — no secrets are committed. Before your first push, check:

1. `terraform.tfvars` (holds your GCP project ID and Tailscale auth key) is gitignored — never commit it.
2. Any `.env` files for local dev are gitignored.
3. If you rename this repo publicly, avoid naming it directly after the products it replaces
   (e.g. avoid "wisprflow-clone" as a repo name) — describe it by function instead.
