# Private Notetaker — Full Handover Document

_Generated 2026-08-21. Covers every significant decision, exception, configuration,
and lesson from the full development history. Intended as a self-contained restart
reference — assume no prior context._

---

## 1. What This Is

A fully private, self-hosted dictation + AI meeting-notes app for iPhone and Mac.
Functionally equivalent to Wispr Flow (live dictation) + Granola (AI meeting notes),
but with one core constraint inverted: **no third party ever touches your content.**

Built for professionals — consultants, lawyers, engineers under NDA, clinicians —
whose employers or clients prohibit sending confidential conversations through
third-party SaaS tools.

**The two-part architecture:**
- **Part 1 (on-device):** Recording, transcription, speaker detection, storage.
  Audio never leaves the device. Ever.
- **Part 2 (self-hosted):** AI summarization on a VM you own, reachable only
  over your private Tailscale network. Transcript text (never audio) crosses
  the network only to this VM.

---

## 2. Repository & Project Structure

```
private-notetaker/              # github.com/entercas/private-notetaker
├── App/
│   ├── iOS/                    # Thin iOS app target (PrivateNotetakerApp.swift, assets, PrivacyInfo.xcprivacy)
│   ├── macOS/                  # Thin macOS app target (PrivateNotetakerApp.swift, entitlements)
│   ├── RecorderWidgets/        # Widget extension (Live Activity — Lock Screen + Dynamic Island)
│   └── Shared/                 # App icons
├── NotetakerKit/               # Swift Package — all business logic, shared across iOS + macOS
│   └── Sources/NotetakerKit/
│       ├── Audio/              # AudioRecorder.swift
│       ├── Diarization/        # Diarizer.swift, SpeakerDetector.swift (FluidAudio)
│       ├── Export/             # SessionExporter.swift (Markdown)
│       ├── Models/             # RecordingSession.swift, MeetingNotes.swift, TranscriptSegment.swift
│       ├── Security/           # AppLock.swift, KeychainKeyStore.swift
│       ├── Storage/            # SessionStore.swift (AES-GCM encrypted)
│       ├── Summarization/      # SummarizerClient.swift, NotesService.swift
│       ├── Transcription/      # SpeechEngine.swift, LiveTranscriber.swift,
│       │                       # TranscriptionService.swift, TitleSuggester.swift
│       └── Views/              # All SwiftUI views
├── infra/                      # Terraform for GCP VM
│   ├── main.tf
│   ├── cloud-init.yaml         # VM bootstrap script
│   └── terraform.tfvars.example
├── services/summarizer/        # FastAPI service running on the VM
│   ├── main.py
│   └── requirements.txt
├── docs/                       # Architecture, build plan, network audit, etc.
└── project.yml                 # XcodeGen spec — .xcodeproj is gitignored
```

**Key conventions:**
- `.xcodeproj` is gitignored; regenerate with `xcodegen generate --spec project.yml`
- `infra/terraform.tfvars`, `infra/*.tfstate*` are gitignored — never commit secrets
- All business logic lives in `NotetakerKit` (Swift Package), not the app targets
- `NotetakerActivityKit` is a sub-product of the package for sharing Live Activity
  types with the widget extension without linking the whole stack into it

---

## 3. App Identity & Build Config

| Field | Value |
|---|---|
| App Store name | Private Notetaker |
| iOS bundle ID | `com.rahultn.privatenotetaker` |
| Widget bundle ID | `com.rahultn.privatenotetaker.widgets` |
| macOS bundle ID | `com.rahultn.privatenotetaker.mac` |
| Apple Developer Team | `YQSS8GQ6Y4` (Rahul Ramachandran, Individual) |
| Minimum OS | iOS 26.0 / macOS 26.0 (raised from 17/14 when switching to SpeechAnalyzer) |
| Current version | 1.0.0, build 6 |
| Project generation | XcodeGen (`project.yml`) |
| Signing | Automatic (`CODE_SIGN_STYLE: Automatic`) |

**Build number history:**
- Build 1: First submission — rejected (missing orientation declarations, error 90474)
- Build 2: iPhone-only (`TARGETED_DEVICE_FAMILY: "1"`), dropped iPad requirement
- Build 3: Added `CFBundleDisplayName` to widget extension (error 90360); Live Activity
- Build 4: Switched transcription engine to Apple SpeechAnalyzer; raised OS floor to 26
- Build 5: `PrivacyInfo.xcprivacy`, app-switcher screenshot overlay, AI Summary view
- Build 6: Phone call interruption handling, engine config change, macOS audio fixes

---

## 4. Features (all shipped in 1.0)

### Recording
- One-tap record from session list; auto-starts on navigation (`autoStart: true`)
- Pause/resume — single file, engine-pause based (no separate file segments)
- Bluetooth microphones via `AVAudioSession` `.allowBluetooth` option (HFP profile)
- Mid-recording audio route change recovery with AVAudioConverter format bridging
- Background recording with screen off (`UIBackgroundModes: audio`)
- Lock Screen + Dynamic Island Live Activity with system-driven elapsed timer
- Input device name shown in UI (so wrong-mic situations are visible, not silent)

### Audio Exception Handling (AudioRecorder.swift)
All registered in `start()`, torn down in `stop()`:
- **`interruptionNotification`** (iOS only): phone calls, Siri, other apps stealing
  the session. On `.began` → clean `pause()`. On `.ended` → auto-resume if
  `.shouldResume` is set; otherwise leave paused for user to resume manually.
- **`routeChangeNotification`** (iOS only): AirPods/headphone connect/disconnect.
  Reinstalls tap in new hardware format using `AVAudioConverter`.
- **`AVAudioEngineConfigurationChange`** (iOS + macOS): hardware sample rate
  renegotiated independently of a route change. Engine stops automatically;
  tap is reinstalled in new format. Without this the engine goes silent but
  the UI shows it's still recording.
- **`mediaServicesWereLostNotification`** / **`mediaServicesWereResetNotification`**
  (iOS only): OS audio daemon crash. Stops cleanly and flushes the partial file
  with an informative message. Without this the app crashes or corrupts the file.

### Transcription
**Current engine: Apple SpeechAnalyzer** (iOS 26+/macOS 26+)
- Live transcription streams during recording at natural phrase boundaries (not
  fixed 25-second chunks — phrases finalize when the speaker pauses)
- Post-hoc full-file transcription via `analyzeSequence` for recordings captured
  without live transcription
- Single OS-managed system model via `AssetInventory` — no model picker, no
  battery warnings, no cache management
- `SpeechTranscriber` runs entirely on-device on the Neural Engine; no audio
  leaves the process

**Previous engine: WhisperKit** (preserved at git tag `whisperkit-baseline`)
- Reasons switched: SpeechAnalyzer is simpler (no model management), faster,
  and eliminates the 30-minute timeout bug caused by fixed-chunk post-hoc
  transcription
- If you need to revert: `git checkout whisperkit-baseline` or use the
  `revert-to-whisperkit.sh` script at the repo root
- WhisperKit lessons (still relevant if you revert):
  - `download()` always calls Hugging Face even when the model is fully cached —
    bypass with `modelFolder:` pointing to the local cache for offline support
  - `.mlmodelc` directory existence ≠ a usable model (interrupted downloads leave
    shells that pass naive checks); check marker files and self-heal
  - Whisper `medium` exceeds the iOS per-app memory limit (jetsam); default to
    `small` on iPhone
  - Model sizes: base (~150MB), small (~500MB), medium (~1.5GB), large-v3-turbo (~3GB)

**How to swap back to WhisperKit (or any other ASR engine):**
1. Add WhisperKit back to `NotetakerKit/Package.swift`
2. Replace `SpeechEngine.swift` with WhisperKit calls
3. Replace `LiveTranscriber.swift` with the WhisperKit streaming path
4. Lower `deploymentTarget` in `Package.swift` and `project.yml` if needed
5. The rest of the stack (`TranscriptionService`, `SessionStore`, views) is
   engine-agnostic — it only sees `[TranscriptSegment]`

### Speaker Detection
- **v1** (gap-based): turn splits when speaker pauses > threshold or speaker label changes.
  Manual labeling / rename in `TranscriptView`.
- **v2** (FluidAudio): pyannote-style CoreML diarization pipeline on the Neural Engine.
  Voice-clusters the audio, maps time ranges onto transcript segments, assigns
  "Speaker N" labels automatically. Models: ~180 MB from Hugging Face (one-time).
  `ModelHub.offlineMode = true` once cached — any unexpected network attempt throws.
- Auto-runs after every transcription if `SpeakerDetector.isEnabled` (on by default).
- "Detect Speakers" toolbar button in `TranscriptView` appears only when all segments
  are unlabeled (i.e., diarization hasn't run yet). Used as a manual re-run escape hatch.

### Titles
- On-device `TitleSuggester`: first 4 non-filler words from transcript, assigned
  immediately after transcription (before notes are generated)
- Filler words skipped: "um", "uh", "okay", "so", "well", "yeah", "hi", "hey", etc.
- Server-generated contextual title (from `/summarize` response) replaces the
  on-device title when notes are generated — unless the user renamed manually
  (`userRenamed = true` flag on `RecordingSession`)

### AI Notes (self-hosted)
- Gated entirely until the user configures a server URL in Settings
- No baked-in endpoint in the binary
- `POST /summarize` sends transcript text, speaker labels, timings, and meeting title
- Returns: `summary`, `key_points`, `action_items`, `title`
- `NotesService`: offline queue with persisted `notesPending` flag + exponential backoff
  (2.5s, 5s, 10s… capped at 5 min). Queue resumes on app launch and foreground.
- Cancel/restart controls on every in-flight state
- Stuck-generation detection: if a request runs >300s (the timeout), a "retry" button
  surfaces
- `AINotesView`: full-page view — summary paragraph, key points (dot-bulleted),
  action items (arrow-marked), Copy toolbar button. Linked as "View AI Summary"
  in `SessionDetailView` parallel to "View Transcript"
- 2-line summary preview shown inline in `SessionDetailView`
- 1-line summary shown in `SessionListView` rows (`lineLimit(1)`)

### Storage & Security
- `SessionStore`: AES-GCM encrypted (CryptoKit), key in Keychain
  (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` — survives reboot for background
  recording, device-bound, not backed up)
- `NSFileProtectionComplete` on finalized audio files and the encrypted session index
- macOS: no per-file Data Protection API for third-party apps; FileVault is the
  equivalent (documented in code)
- Legacy plaintext `sessions.json` migrated to `sessions.enc` on first launch;
  plaintext deleted only after successful encrypted write
- Optional Face ID / Touch ID app lock (`AppLock.swift`):
  - Policy: `deviceOwnerAuthentication` (biometric with passcode fallback)
  - Re-locks after >60s in background
  - If no passcode is set on the device, lock is a no-op (can't brick the app)
  - **App-switcher screenshot protection**: opaque `Rectangle().fill(.background)`
    overlay applied at `scenePhase != .active` (fires on `.inactive`, before iOS
    takes the switcher snapshot). iOS-only via `#if os(iOS)`.
- No analytics, no crash reporters, no telemetry of any kind

### Organization & Search
- Projects (single group per recording), pinning, archiving (collapsed bucket)
- Full-text on-device search: titles, projects, notes (summary + key points +
  action items), transcript text, speaker names; archived sessions included
- Match context shown in search results (which segment or note bullet matched)

### Output & Export
- Chat-style `TranscriptView`: speaker avatars (initials), per-speaker colors,
  bubble layout, speaker rename/reassign menus
- `AINotesView`: full structured notes page
- Markdown export via `ShareLink` (native share sheet)
- "Copy Transcript" and "Copy Notes" toolbar buttons

### Privacy Manifest
- `App/iOS/PrivacyInfo.xcprivacy`: `NSPrivacyAccessedAPICategoryUserDefaults`,
  reason `CA92.1` (app-managed settings)
- `App/RecorderWidgets/PrivacyInfo.xcprivacy`: same, for the widget extension
- Required by App Store since 2024; without it, upload validation flags the build
- `ITSAppUsesNonExemptEncryption: NO` — uses only HTTPS (exempt) and CryptoKit
  AES-GCM (standard exemption). Suppresses export compliance questionnaire.

---

## 5. Connectivity Architecture

### Design principle
The app communicates only with infrastructure the user owns, via a private mesh
network. There is no public ingress, no developer-operated backend.

### Tailscale (current implementation)
- **App side**: the Tailscale client on the user's iPhone/Mac joins the tailnet.
  The summarizer URL is the VM's MagicDNS hostname, which resolves only inside
  the tailnet. TLS is terminated by `tailscale serve` on the VM using a
  Tailscale-managed certificate.
- **VM side**: `tailscale serve` proxies HTTPS:443 → `localhost:8787` (FastAPI).
  The FastAPI service binds to `127.0.0.1` only — nothing can reach it directly.
- **Current MagicDNS hostname**: `private-notetaker-summarizer.taile0c028.ts.net`
- **ACLs**: default-deny tailnet. User's devices → VM:443, admin → VM:22 (SSH).
  No other traffic permitted.
- **Admin SSH**: `tailscale ssh private-notetaker-summarizer` (Tailscale SSH,
  enabled with `--ssh` flag at join time). IAP SSH also configured but currently
  broken (key rejected server-side — known rainy-day fix needed).

### How to replace Tailscale with another VPN
The connectivity layer is intentionally thin. `SummarizerClient.swift` only knows
a base URL (stored in UserDefaults, entered by the user in Settings). To swap:
1. Replace Tailscale with WireGuard, Headscale, ZeroTier, or a corporate VPN
2. The user enters the new hostname or IP in Settings → Summarizer
3. If using plain http (e.g., a raw VPN IP), `NSAllowsArbitraryLoads` must be
   set in the iOS Info.plist — but prefer HTTPS
4. **Note**: raw IP addresses are NOT ATS-exempt on iOS/macOS even on private
   networks — `NSAllowsArbitraryLoads` is required for plain http to any IP.
   This was the original problem before the move to HTTPS/MagicDNS.

**For Headscale (self-hosted Tailscale control plane):**
- Run Headscale on your own server
- Point `tailscale up --login-server=https://your-headscale-host`
- Rest of the architecture is identical; MagicDNS hostnames work the same way

---

## 6. GCP VM — Terraform & Cloud-Init

### What gets provisioned
- `e2-standard-4` (4 vCPU, 16 GB RAM) on Debian 12, `us-west1-b`
- 100 GB SSD boot disk (Ollama model cache needs headroom)
- No public IP — `network_interface` block has no `access_config`
- Egress only via Cloud NAT (for package installs, Tailscale join, Ollama model pull)
- GCP IAP SSH firewall rule (source `35.235.240.0/20` → port 22)
- Optional NVIDIA L4 GPU: set `use_gpu = true` and `machine_type = "g2-standard-4"`

### Terraform variables (terraform.tfvars — never commit)
```hcl
gcp_project_id     = "your-gcp-project-id"
tailscale_auth_key = "tskey-auth-..."   # ephemeral, reusable key from login.tailscale.com
gemma_model        = "gemma3:4b"        # or gemma3:9b, gemma2:9b, etc.
machine_type       = "e2-standard-4"    # or g2-standard-4 for GPU
use_gpu            = false
gcp_region         = "us-west1"
gcp_zone           = "us-west1-b"
disk_size_gb       = 100
```

### Provision
```bash
cd infra
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars
terraform init
terraform apply
```

### Cloud-init bootstrap sequence
1. Reads `tailscale-auth-key` and `gemma-model` from GCP instance metadata
2. Installs Tailscale, joins tailnet with `--ssh --hostname=private-notetaker-summarizer`
3. Installs Ollama, enables as systemd service, waits for daemon, pulls the Gemma model
4. Installs Python 3, creates venv at `/opt/summarizer/`
5. Installs FastAPI dependencies: `fastapi`, `uvicorn[standard]`, `httpx`, `pydantic`
6. Writes `/etc/systemd/system/summarizer.service` (see below)
7. Does NOT auto-start summarizer — you must copy `services/summarizer/main.py`
   to `/opt/summarizer/` first, then `sudo systemctl start summarizer`

### Deploying / updating the summarizer
```bash
# First deploy
scp services/summarizer/main.py rahul@private-notetaker-summarizer:/opt/summarizer/
scp services/summarizer/requirements.txt rahul@private-notetaker-summarizer:/opt/summarizer/
ssh rahul@private-notetaker-summarizer
sudo systemctl start summarizer

# Update after prompt/code changes
scp services/summarizer/main.py rahul@private-notetaker-summarizer:/opt/summarizer/
ssh rahul@private-notetaker-summarizer "sudo systemctl restart summarizer"
```

### Systemd service config
```ini
[Unit]
Description=Private Notetaker summarizer API
After=network.target ollama.service

[Service]
WorkingDirectory=/opt/summarizer
ExecStart=/opt/summarizer/venv/bin/uvicorn main:app --host 0.0.0.0 --port 8787
Restart=always
Environment=OLLAMA_HOST=http://localhost:11434
Environment=GEMMA_MODEL=gemma3:4b

[Install]
WantedBy=multi-user.target
```

### Setting up HTTPS (tailscale serve)
```bash
# On the VM — run once after joining the tailnet
sudo tailscale serve --bg https / http://localhost:8787
# Verify
curl https://private-notetaker-summarizer.taile0c028.ts.net/health
```

### VM maintenance commands
```bash
# Check service status
sudo systemctl status summarizer
sudo systemctl status ollama

# View logs
sudo journalctl -u summarizer -f
sudo journalctl -u ollama -f

# Restart after prompt update
sudo systemctl restart summarizer

# Check Tailscale
tailscale status
tailscale ip -4

# Check model is loaded (warm)
curl http://localhost:11434/api/tags
```

### Model selection rationale
| Model | Speed (6-min meeting) | Quality | Decision |
|---|---|---|---|
| `gemma2:9b` | ~3-5 min (timeouts) | Better | Rejected — too slow on CPU |
| `gemma3:4b` | ~40s warm | Good enough | **Current default** |
| `gemma3:9b` | ~90-120s | Better | Use with GPU (`g2-standard-4`) |
| `gemma3:27b` | N/A on e2 | Best | GPU only, requires quota increase |

`keep_alive: 24h` is set in every Ollama API call to keep the model hot in RAM
between requests — a cold load on CPU can take 1-2 minutes alone.

---

## 7. Summarizer Service — FastAPI

### API contract
```
POST /summarize
Content-Type: application/json

{
  "transcript": [
    { "speaker": "Rahul", "text": "...", "start_seconds": 0.0, "end_seconds": 5.2 },
    ...
  ],
  "meeting_title": "Q3 Budget Review"
}

→ 200 OK
{
  "summary": "...",
  "key_points": ["...", "..."],
  "action_items": ["...", "..."],
  "title": "Q3 Budget Review"
}
```

### Current prompt (in `services/summarizer/main.py`)
```python
PROMPT_TEMPLATE = """You are a professional meeting note-taker. Read the full transcript
below and produce detailed, high-quality meeting notes.

Meeting title: {title}

Transcript:
{transcript_text}

Respond ONLY with valid JSON, no preamble, no markdown fences, in exactly this shape:
{{
  "title": "A specific 2-4 word title capturing the exact topic. Not generic —
            'Q3 Budget Review' not 'Team Meeting', 'iOS Launch Retro' not 'Project Discussion'.",
  "summary": "A thorough summary written in full paragraphs. Cover what was discussed,
              the key decisions made, important context, and any open questions. Write enough
              that someone who missed the meeting is fully caught up.",
  "key_points": [
    "Each bullet is a complete, self-contained point with enough detail to stand alone.
     Include context, not just topics.",
    "Example: 'The team agreed to delay the v2 launch by two weeks to allow time for
     load testing.' not just 'Launch delay.'"
  ],
  "action_items": [
    "Format: 'Owner: specific action they committed to, with any deadline or dependency mentioned.'",
    "If no owner was stated, write 'Team: action.' Only include items explicitly committed to."
  ]
}}
"""
```

**Prompt evolution history:**
- v1: "2-4 sentence summary" + "short bullet" → produced thin, generic output
- v2 (current): detailed paragraph summary + self-contained bullets + specific title
- The prompt examples in `key_points` and `action_items` are intentional — they
  steer the model toward the format without being prescriptive enough to parrot back

### Ollama API call settings
```python
{
    "model": GEMMA_MODEL,
    "prompt": prompt,
    "stream": False,
    "format": "json",    # enforces JSON output mode
    "keep_alive": "24h"  # keeps model hot between requests
}
```

### Timeout configuration
- Ollama internal: 280s (set in FastAPI's httpx client)
- App client: 300s (URLSession `timeoutIntervalForRequest`)
- 20s gap ensures a slow generation surfaces as a clean HTTP error rather than
  a client-side timeout with no server response

---

## 8. App Store — Review History & Responses

### Submission history
| Build | Date | Status | Issue |
|---|---|---|---|
| 1 | 2026-08 | Rejected | Missing orientation declarations (error 90474) |
| 2 | 2026-08 | Rejected | Widget `CFBundleDisplayName` missing (error 90360) |
| 3 | 2026-08-12 | Guideline 2.1 | Information needed |
| 4 | 2026-08-14 | Guideline 4.3(a) | Spam / similar app |
| 5 | — | Not submitted | Build prepared |
| 6 | 2026-08-21 | Current | Ready to archive |

### Guideline 2.1 — Information Needed (build 3/4)
Apple asked for: screen recording, test device, what the app is, setup instructions,
external services description, regional differences, regulated industry.

**Reply sent (in `docs/APP_STORE_REVIEW_NOTES.md`):**
- Screen recording attached (captured on iPhone 17, iOS 26.5)
- Explained on-device ASR (no cloud transcription), self-hosted AI notes, zero
  developer backend, no login/account required
- Clarified that the unconfigured AI notes state is intended behavior, not broken

### Guideline 4.3(a) — Spam (build 5)
Apple flagged it as "similar binary or concept" to existing apps.

**Reply drafted:**
The app was written entirely from scratch (public repo for inspection). Key
differentiators from every App Store competitor:
1. Audio never leaves the device (all competitors upload audio to their cloud)
2. No developer-operated backend of any kind
3. The AI notes feature only activates when the user supplies their own server URL
4. Target user literally cannot use existing apps (confidential/NDA scenarios)
This is not a UI difference — it is a fundamentally different trust model requiring
a different technical implementation.

### App Store validation lessons
- **Error 90474**: Must declare `UISupportedInterfaceOrientations_iPhone` and `_iPad`
  explicitly, even if you only support portrait
- **Error 90360**: Every embedded extension needs `CFBundleDisplayName`
- **iPad screenshots**: Required if `TARGETED_DEVICE_FAMILY` includes iPad.
  Solution: go iPhone-only (`TARGETED_DEVICE_FAMILY: "1"`)
- **`PrivacyInfo.xcprivacy`**: Required for any app using UserDefaults API since 2024.
  Each target (app + extensions) needs its own manifest.
- **Save + hard refresh** in ASC before "Add for Review" button enables
- **Schemes in XcodeGen**: must be declared explicitly in `project.yml` or only
  some targets appear in Xcode's scheme dropdown

---

## 9. Key Architecture Decisions & Tradeoffs

### No public backend
Every competitor has a backend they control. This app has none. Consequence: the AI
notes feature requires user setup (self-hosted VM). This is a feature, not a bug —
it's the entire point of the app.

### Tailscale over raw WireGuard
Tailscale handles NAT traversal, key distribution, and MagicDNS automatically.
Raw WireGuard requires a public relay or static IPs. Headscale is the self-hosted
control plane alternative if you want zero Tailscale dependency.

### SwiftUI + Swift Package (not separate frameworks)
All logic in `NotetakerKit` (Swift Package), thin app targets. XcodeGen manages
the project file so git doesn't track it. This means:
- Business logic is testable without a simulator
- iOS and macOS share 100% of the logic layer
- Adding a new target (watchOS, widget) only requires `project.yml` changes

### SpeechAnalyzer over WhisperKit
SpeechAnalyzer eliminated: model management complexity, offline cache bugs, memory
limits on iPhone, fixed-chunk transcription artifacts, and the 30-minute timeout bug.
Cost: OS floor raised to iOS 26/macOS 26. If you need older OS support, revert to
WhisperKit (see section 4).

### FluidAudio for diarization
pyannote-style on-device CoreML pipeline. Alternatives considered:
- Cloud diarization APIs (Pyannote cloud, AWS Transcribe): rejected — audio upload
- On-device speaker embedding (custom model): v2 stretch goal, not implemented
- Gap-based v1 still ships as manual fallback when FluidAudio hasn't run

### AES-GCM encrypted store
CryptoKit AES-GCM. Key in Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.
Considered: SQLite with SQLCipher (rejected — extra dependency), Core Data with encryption
(rejected — harder to audit). The current approach is ~150 lines and fully auditable.

### gemma3:4b over gemma2:9b
gemma2:9b took 3-5 minutes per meeting-length transcript on a CPU-only `e2-standard-4`,
consistently causing HTTP 500 timeouts. gemma3:4b does the same in ~40 seconds warm.
The quality difference is acceptable for structured meeting notes (bullet points,
not essays). Use 9b or 27b if you add a GPU.

---

## 10. Network Surface (full audit)

Three and only three app-side network touchpoints:

| # | What | When | Why permitted |
|---|---|---|---|
| 1 | Apple SpeechAnalyzer model (via OS `AssetInventory`) | Once, on first transcription | OS-managed asset, same as system dictation; app only requests it |
| 2 | `POST /summarize` to user's own VM over Tailscale HTTPS | On user action ("Generate Notes") | Transcript text to user-owned VM; never audio |
| 3 | FluidAudio diarization models from Hugging Face (~180MB) | Once, on first speaker detection | One-time model provisioning; inference is local; `offlineMode=true` after |

No telemetry, no analytics, no crash reporters, no third-party AI APIs.

---

## 11. iOS/macOS Entitlements

### iOS (automatic signing, no explicit entitlements file)
Standard capabilities only: microphone, background audio, Live Activities.

### macOS (`App/macOS/PrivateNotetaker.entitlements`)
```xml
com.apple.security.app-sandbox: true       <!-- required for Mac App Store -->
com.apple.security.device.audio-input: true <!-- microphone -->
com.apple.security.network.client: true    <!-- outbound for Tailscale summarizer + model downloads -->
```

No `network.server`, no `files.*`, no `disable-executable-page-protection`.

---

## 12. Remaining Roadmap

- **App Store**: Submit build 6 with Guideline 4.3(a) spam appeal reply
- **iPhone ↔ Mac sync**: CloudKit private DB (phase 9, deliberately deferred)
- **Personal/Work workspace split**: per-workspace summarizer URL; work VM over
  corporate Tailscale
- **Chunked summarization**: server-side chunking for long meetings that exceed
  single-shot context window
- **Developer ID notarized Mac build**: for distribution outside the Mac App Store
- **IAP SSH repair**: GCP IAP SSH is configured but currently broken (key rejected
  server-side)
- **Headscale**: replace Tailscale control plane with self-hosted Headscale for
  zero third-party dependency
- **GPU VM option**: `g2-standard-4` + L4 GPU for gemma3:9b/27b quality at
  reasonable latency

---

## 13. Hard-Won Lessons

1. **Raw IPs are not ATS-exempt** on iOS/macOS — plain http to any IP (including
   Tailscale IPs) requires `NSAllowsArbitraryLoads`. Move to HTTPS via MagicDNS instead.

2. **WhisperKit's `download()` always phones Hugging Face** even when fully cached.
   Bypass with `modelFolder:` pointing to the local cache directory.

3. **`.mlmodelc` directory existence ≠ usable model** — interrupted downloads leave
   directory shells that pass `fileExists` checks but fail CoreML parsing.
   Check marker files; implement wipe-and-redownload self-healing.

4. **Whisper `medium` is jetsam bait on iPhone** — the CoreML load spike exceeds the
   per-app memory limit. Always default to `small` on iPhone.

5. **Model size vs CPU inference is a product decision** — `gemma2:9b` was "better"
   and produced timeouts. `gemma3:4b` is the right tradeoff on CPU-only hardware.

6. **Baked-in server URLs don't work for distributed apps** — the URL must be user-
   configurable; UI must use `@AppStorage` (not raw UserDefaults reads) or dependent
   views won't update reactively.

7. **`PrivacyInfo.xcprivacy` is required** for any use of UserDefaults, File timestamps,
   and other "required reason APIs" — every target (including extensions) needs its own.

8. **iOS app-switcher screenshots fire at `.inactive`, not `.background`** — apply
   the privacy overlay at `.inactive` or the system captures live content.

9. **AVAudioEngine interruption handling is essential for a recording app:**
   - Phone calls fire `interruptionNotification`, not `routeChangeNotification`
   - `AVAudioEngineConfigurationChange` fires when sample rate changes without a
     route change — without handling it, the engine goes silent with no error
   - `mediaServicesWereLost/Reset` require a clean stop; the engine is invalid
     after these and cannot be resumed

10. **XcodeGen schemes must be explicit** — without a `schemes:` block, some targets
    may not appear in Xcode's scheme dropdown after project regeneration.

11. **`CFBundleDisplayName` is required on every embedded extension** (App Store
    error 90360) — add it to the extension's `info.properties` in `project.yml`.

12. **Guideline 4.3(a) spam rejections** are common for apps in populated categories.
    The appeal must articulate a specific technical differentiator, not just claim
    uniqueness — "audio never leaves the device and there is no developer backend"
    is a provable architectural claim, not marketing.
