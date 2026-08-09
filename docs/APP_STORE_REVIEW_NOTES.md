# App Review notes (paste into App Store Connect "Notes" field)

PrivateNotetaker is a privacy-focused voice recorder and meeting transcriber.
All core functionality is fully testable without any account, server, or
special setup:

- Record audio (grant microphone permission)
- Automatic on-device transcription (a speech model downloads on first use)
- Automatic on-device speaker detection and labeling
- Notes organization: projects, pinning, archiving, Markdown export/share

ARCHITECTURE NOTE — the "AI notes" feature: this app is designed for users who
cannot send confidential audio or text to third-party AI services. Therefore the
optional AI-summary feature works exclusively against a server that the USER
hosts themselves (documentation is included in the app's repository). There is
no developer-operated backend, no account system, and no third-party AI API.

Until a user enters their own server URL in Settings, the AI-notes feature is
not offered in the UI — the app instead shows a brief explanation that it is
optional and requires a self-hosted server. Reviewers without such a server will
see that explanatory state, which is the intended behavior, not a broken
feature.

No login is required anywhere in the app. Privacy: the app collects no data of
any kind (see privacy policy).
