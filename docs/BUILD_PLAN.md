# Build plan

Work through these as separate Claude Code sessions. Each phase should produce something
testable before moving to the next — don't try to do the whole app in one pass.

1. **Scaffold** — Xcode multiplatform project (iOS + macOS targets), shared Swift Package for
   models/business logic, basic navigation shell. ✅
2. **Recording UI** — single-tap record/stop, waveform indicator, local audio buffer capture
   (AVAudioEngine). ✅
3. **On-device transcription** — Apple SpeechAnalyzer (iOS 26+/macOS 26+); live streaming
   during recording at natural phrase boundaries; post-hoc full-file analysis. ✅
   _(Was WhisperKit; switched to SpeechAnalyzer in build 4 — eliminates model management,
   offline caching complexity, and memory limits.)_
4. **Local storage layer** — encrypted persistence for transcripts and metadata (speaker
   segments, timestamps). ✅
5. **Diarization v1** — FluidAudio (on-device CoreML), auto-runs after transcription;
   manual speaker labeling + rename in TranscriptView; "Detect Speakers" toolbar button
   shown only when segments are unlabeled. ✅
6. **Cloud VM** — GCP `e2-standard-4`, Terraform (`infra/`) + cloud-init; no public IP;
   Tailscale-only access; `tailscale serve` for HTTPS on MagicDNS hostname. ✅
7. **Networking client** — app-side `SummarizerClient` POSTs transcript text to the VM's
   `/summarize` endpoint; offline queue with exponential backoff; gated until user
   configures a server URL. ✅
8. **Notes display + sharing** — full-page `AINotesView` (summary, key points, action
   items); "View AI Summary" link in session detail; one-line preview in list rows;
   Markdown export via share sheet; Copy Notes / Copy Transcript. ✅
9. **Sync between iPhone and Mac** — CloudKit private database or custom sync. ⬜ (deferred)
10. **Hardening pass** — Face ID/Touch ID app lock; app-switcher screenshot overlay;
    `PrivacyInfo.xcprivacy`; security audit. ✅

## Getting the VM running (phase 6)

```bash
cd infra
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars with your GCP project ID and a Tailscale auth key
terraform init
terraform apply
```

After it's up: SSH in via Tailscale (`tailscale ssh private-notetaker-summarizer`),
clone the repo or copy `services/summarizer/` to `/opt/summarizer/`, then:

```bash
sudo systemctl start summarizer
curl http://localhost:8787/health
```

From another device on your tailnet:
`curl https://private-notetaker-summarizer.taile0c028.ts.net/health`

The endpoint is HTTPS via `tailscale serve` — plain http to the raw IP no longer works.

## Restarting the summarizer after a prompt change

```bash
sudo systemctl restart summarizer
```

Changes to `services/summarizer/main.py` (prompt, model, timeout) take effect on restart.
The model stays warm in memory between requests (`keep_alive 24h`).
