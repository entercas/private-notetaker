# App Review notes — paste into the App Review Information "Notes" field

_Updated for the Guideline 2.1 "Information Needed" reply (2026-08-14). Items are
numbered to match Apple's request. A screen recording (item 1) is attached to the
reply separately._

---

1. SCREEN RECORDING: attached. Captured on iPhone 17 (iOS 26.5). It begins at app
launch and walks the full user flow: first-launch privacy welcome → tapping Record →
the microphone permission prompt (the only sensitive-capability prompt in the app) →
recording with live on-device transcription → pause/resume → stop → the finished
recording with automatic title, speaker-labeled transcript, and organization
(projects, pinning, archiving, search) → Markdown export via the share sheet →
Settings, including the optional Face ID App Lock toggle and the unconfigured
AI-notes state described below. There is no account registration or login, no paid
content, no subscriptions, no user-generated-content sharing, and no tracking — so
none of those flows exist to record.

2. TESTED ON: iPhone 17 (iOS 26.5, physical device — primary test hardware) and the
iOS Simulator across supported screen sizes. The app is iPhone-only.

3. WHAT THE APP IS: Private Notetaker is a voice recorder and meeting transcriber
for people who cannot let confidential conversations touch third-party servers —
consultants, lawyers, clinicians, engineers under NDA. The problem it solves:
mainstream transcription/AI-notes tools upload audio or transcripts to their own
cloud. Here, recording, speech-to-text (Apple's on-device speech frameworks), and
speaker identification all run entirely on the device; recordings and transcripts
are stored encrypted on the device only. Target audience: professionals handling
confidential meetings; general users who prefer private-by-design tools.

4. SETUP AND ACCESS: none required. No login, no account, no credentials, no sample
files. Install → grant microphone access → tap Record; transcription happens
automatically on-device. The one optional feature — AI-generated meeting notes — is
OFF until a user enters the URL of a server THEY host themselves (Settings →
Summarizer). Until then the app shows a brief explanation with a link to the
public setup documentation. Reviewers without such a server will see that
explanatory state; this is the intended behavior, not a broken feature. Everything
else in the app is fully functional without it.

5. EXTERNAL SERVICES: none for core functionality, and no developer-operated
backend of any kind. Complete list of network activity: (a) the operating system
downloads Apple's on-device speech model once via the system's AssetInventory
mechanism; (b) the app downloads on-device speaker-identification models once from
Hugging Face (~180 MB, public model files, no user data transmitted); (c) only if
the user configures their own self-hosted summarizer server, transcript text (never
audio) is sent to that user-owned server. There are no authentication services, no
payment processors, no analytics/tracking SDKs, and no third-party AI services. A
public line-by-line network audit is maintained in the app's open repository.

6. REGIONAL DIFFERENCES: none — the app functions identically in all regions.
Transcription language coverage follows Apple's on-device speech model locales;
where a device's language isn't supported on-device, transcription falls back to
English. No content or features vary by region.

7. REGULATED INDUSTRY / PROTECTED MATERIAL: not applicable. The app is a
general-purpose productivity tool; it contains no third-party protected content,
no medical/financial/legal advice functionality, and processes only content the
user records themselves.

PRIVACY SUMMARY: no data of any kind is collected by the developer (App Privacy:
"Data Not Collected"). The single purpose string in use is the microphone usage
description, which states that audio is recorded for on-device transcription and
never leaves the device.
