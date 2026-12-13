# Error reports

When transcription fails, Overheard writes a technical report to `~/Library/Application Support/Overheard/Reports/<id>.json` (the last 50 are kept).
Settings → *Apri cartella segnalazioni* opens that folder.

A report holds only: error kind, user-facing message, redacted tool stderr, app version, macOS version, Mac model, engine, and the duration and format
of the audio tracks. It never holds audio, transcripts, titles, participants or the meeting folder name. Home paths, meeting folder names
and e-mail addresses are redacted before saving (`ErrorReports.redact`).

## Sending

- **Manual:** *Invia segnalazione…* next to *Riprova* shows exactly what would leave the Mac. From there: open a prefilled GitHub issue, copy the text,
  or send it to the configured server.
- **Automatic (off by default):** Settings → *Invia automaticamente gli errori*. Needs a server (below). Throttled: the same signature is sent at most
  once every 24 hours, and at most 10 reports a day.

## Server

Set `OVERHEARD_REPORT_ENDPOINT` (https) in `.env.local`; `build.sh` writes it to Info.plist as `OverheardReportEndpoint`
(`defaults write … reports.endpoint` overrides it for testing). With no endpoint, automatic sending does nothing.

The app `POST`s JSON (`Content-Type: application/json`, header `X-Overheard-Signature: <signature>`) and expects any 2xx:

```json
{ "id": "…", "date": "2026-12-13T10:00:00Z", "kind": "transcription", "signature": "a1b2c3d4e5f6",
  "message": "…", "detail": "…", "app": "0.4 (1)", "os": "…", "hardware": "Mac15,9",
  "context": { "engine": "local", "recording.seconds": "16791", "recording.format": "48000Hz/2ch" } }
```

The server, not the app, should hold any GitHub token and create the issue: search for an open issue whose title or body has the `signature`,
comment on it if found, otherwise open a new one. Never put a token in the app: it is distributed publicly.
