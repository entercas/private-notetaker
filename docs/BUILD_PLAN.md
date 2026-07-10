# Build plan

Work through these as separate Claude Code sessions. Each phase should produce something
testable before moving to the next — don't try to do the whole app in one pass.

1. **Scaffold** — Xcode multiplatform project (iOS + macOS targets), shared Swift Package for
   models/business logic, basic navigation shell.
2. **Recording UI** — single-tap record/stop, waveform indicator, local audio buffer capture
   (AVAudioEngine).
3. **On-device transcription** — integrate WhisperKit, wire it to the recording pipeline,
   display live/near-live transcript text.
4. **Local storage layer** — encrypted persistence for transcripts and metadata (speaker
   segments, timestamps).
5. **Diarization v1** — voice-activity segmentation, basic speaker separation, UI to relabel
   "Speaker 1" → real names.
6. **Cloud VM** — done (starter version): `infra/main.tf` + `infra/cloud-init.yaml`. Provision
   with `terraform apply`, confirm `tailscale status` shows the VM, confirm
   `curl http://<tailscale-ip>:8787/health` responds once the summarizer service is deployed.
7. **Networking client** — app-side client that authenticates to the tailnet and posts
   transcript text to the VM's `/summarize` endpoint, handles retries/offline queuing.
8. **Notes display + sharing** — UI showing transcript and generated notes side by side,
   Markdown/PDF export, native share sheet.
9. **Sync between iPhone and Mac** — CloudKit private database or custom sync.
10. **Hardening pass** — audit that audio truly never leaves the device, verify Tailscale ACLs
    restrict which devices can reach the VM, add local biometric lock on the app itself,
    TestFlight distribution to yourself.

## Getting the VM running (phase 6, right now)

```bash
cd infra
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars with your real GCP project ID and a Tailscale auth key
terraform init
terraform apply
```

After it's up: SSH in via `terraform output ssh_command`, copy
`services/summarizer/main.py` and `requirements.txt` to `/opt/summarizer/` on the VM (or clone
your GitHub repo there once it's published), then:

```bash
sudo systemctl start summarizer
curl http://localhost:8787/health
```

From another device on your tailnet: `curl http://<vm-tailscale-ip>:8787/health`.
