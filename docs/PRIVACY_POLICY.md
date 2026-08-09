# PrivateNotetaker Privacy Policy

_Last updated: 2026-08-08_

PrivateNotetaker is built on one principle: **your recordings are yours.**

## What we collect

Nothing. PrivateNotetaker has no accounts, no analytics, no telemetry, no
crash reporting, and no servers operated by the developer. We never see your
audio, transcripts, notes, or any information about you.

## Where your data lives

- **Audio recordings, transcripts, and notes** are stored only on your device,
  encrypted at rest. Deleting a recording deletes it permanently.
- **Transcription and speaker detection** run entirely on your device using
  locally downloaded machine-learning models. Audio never leaves your device.
- **Optional biometric App Lock** uses the system's Face ID / Touch ID; biometric
  data is handled by the operating system and never accessible to the app.

## Network access

The app makes network connections in exactly three situations:

1. **One-time ML model downloads** from Hugging Face (speech-recognition and
   speaker-detection models). These requests contain no personal data or audio.
2. **Optional AI notes**: if — and only if — you configure your own self-hosted
   summarizer server, the app sends transcript text (never audio) to that
   server. You own and operate that server; the developer has no access to it.
3. Nothing else. There are no other endpoints.

A full network audit is published in the project repository
(`docs/NETWORK_AUDIT.md`).

## Third parties

There are no third-party SDKs for analytics, advertising, or tracking. The app's
open-source dependencies (WhisperKit, FluidAudio) run entirely on-device.

## Changes

If this policy ever changes, the updated version will be published at this URL
with a revised date. Given the app's architecture — no data collection of any
kind — material changes are not anticipated.

## Contact

Questions: entercras@gmail.com
