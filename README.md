<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="Overheard icon">
</p>

<h1 align="center">Overheard</h1>

<p align="center">
  <b>The free, open-source alternative to Granola for Mac</b><br>
  Record calls without a bot. Transcribe on your Mac. Keep the audio and Markdown notes in your own folders.<br>
  No account, no 30-day history limit. Ask Claude or Codex about any meeting.<br>
  <sub><a href="https://getoverheard.dev/compare/granola/">Overheard vs Granola, including where Granola is better</a></sub>
</p>

<p align="center">
  <strong><a href="https://github.com/anonbeat1/overheard/releases/latest/download/Overheard-Mac.dmg">Download for Mac (.dmg)</a></strong> ·
  <a href="https://getoverheard.dev/#film">Watch the demo</a> ·
  <a href="#install">Setup</a> ·
  <a href="../../releases/latest">Release notes</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.2%2B-111?logo=apple&logoColor=white" alt="macOS 14.2+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-only-111" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-native-FF6A5F?logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/MCP-Claude%20%C2%B7%20Codex-FF6A5F" alt="MCP">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-111" alt="MIT"></a>
</p>

<p align="center">
  <a href="https://getoverheard.dev/#film"><img src="docs/demo.gif" width="800" alt="Overheard demo: a call becomes a transcript, a summary with action items, and an answer in Claude Code"></a><br>
  <sub><a href="https://getoverheard.dev">getoverheard.dev</a> · <a href="https://getoverheard.dev/#film">▶ Watch with sound</a></sub>
</p>

---

**Overheard** lives in the Mac menu bar. It records Zoom, Google Meet, Teams, Webex and Slack calls and saves the audio and transcripts in `~/Meetings`. Recording and local transcription need no account or API key. Tell everyone and get permission before recording.

```sh
brew install --cask anonbeat1/tap/overheard
```

Apple Silicon · macOS 14.2+ for recording · macOS 15+ for local transcription.

- **Choosing a meeting recorder?** Compare [Granola](https://getoverheard.dev/compare/granola/), [Anarlog](https://getoverheard.dev/compare/anarlog/), [Meetily](https://getoverheard.dev/compare/meetily/) and [other alternatives](https://getoverheard.dev/compare/).
- **Trying it out?** [Record a test call](https://getoverheard.dev/blog/record-zoom-meeting-on-mac/), [export to Obsidian](https://getoverheard.dev/blog/obsidian-meeting-notes/) or [connect Claude and Codex via MCP](https://getoverheard.dev/blog/ask-claude-about-your-meetings/).
- **Running local models?** [Compare Cohere Transcribe 2 Nano and 2B on a Mac](https://getoverheard.dev/blog/cohere-transcribe-2-nano-vs-2b-mac/) or [repeat the benchmark](scripts/benchmark-transcription.py).

## How it works

<table>
  <tr>
    <td width="50%"><img src="docs/menubar.jpg" alt="The Overheard panel in the menu bar while recording"></td>
    <td width="50%"><img src="docs/transcript.jpg" alt="A transcript with speakers and timestamps"></td>
  </tr>
  <tr>
    <td><b>1 · Record.</b> It starts when Meet, Teams, Slack, Webex or Zoom grab the mic. Bookmark moments with <b>⌃⌥M</b>.</td>
    <td><b>2 · Transcribe.</b> Every word, with speakers and timestamps — in the cloud or fully on your Mac.</td>
  </tr>
  <tr>
    <td><img src="docs/summary.jpg" alt="A summary with decisions and checkable action items"></td>
    <td><img src="docs/claude.jpg" alt="Claude Code answering a question using the Overheard MCP server"></td>
  </tr>
  <tr>
    <td><b>3 · Summarize.</b> Decisions and action items you can tick off.</td>
    <td><b>4 · Ask Claude.</b> <i>"What did we decide about the Acme launch?"</i> — answered from your meetings, with timestamps.</td>
  </tr>
</table>


## Why Overheard

- **Your meetings, inside Claude.** Overheard ships an MCP server: ask Claude Code, Claude Desktop or Codex *"what did we decide in yesterday's standup?"* or *"draft the follow-up email for the Acme call"* and it reads your transcripts.
- **No extra API keys for the AI.** Use Apple Intelligence on supported Macs or your existing Claude Code or Codex setup. External assistants can send transcript text to their providers. [Data handling](https://getoverheard.dev/privacy/).
- **Separate audio tracks.** System audio is captured with Core Audio process taps (macOS 14.2+), your voice from the microphone on a separate track. Works with Google Meet, Microsoft Teams, Slack huddles, and anything else that plays audio.
- **Cloud or fully local transcription.** ElevenLabs Scribe for cloud transcription, or Cohere Transcribe 2 (2B and Nano 450M) running locally on your Mac's GPU with automatic language detection, clean/verbatim modes, and word-level timestamps if audio must never leave the machine.
- **Keep every meeting, free up your Mac.** Optional backup to your own Dropbox or Google Drive in one click. Audio leaves your Mac only after the upload is verified, and comes back with one click. [How it works](https://getoverheard.dev/cloud-storage/).

## Cloud storage

Recordings take up space. Overheard can keep a copy of your meetings in your own cloud storage and remove the audio from your Mac, while transcripts and summaries stay on your Mac for reading and search.

1. **Settings → Cloud storage → Connect Dropbox** (or Google Drive), and approve in the browser.
2. Turn on **Sync meetings**. Each meeting is uploaded to its own folder and checked against the copy on your Mac.
3. Free up space by hand, after 7–90 days, or above a storage limit. Only audio verified in the cloud is ever removed, and **Download audio** brings it back.

Nextcloud/WebDAV and S3-compatible storage (Amazon S3, Cloudflare R2, Backblaze B2, Wasabi, MinIO) are available as advanced options. Cloud storage is off by default, and goes only to the account you choose.

If `~/Meetings` lives in Dropbox, iCloud Drive or Syncthing, the library also flags their conflict copies for review instead of showing them as new meetings. You choose which version to keep; nothing is deleted for you.

Deleting a meeting sends its cloud copies to the service's trash (Drive Trash, Dropbox deleted files, OneDrive recycle bin, `.overheard-trash` on WebDAV, `.trash` on S3), where you can restore them; Overheard never empties it. When two Macs change the same file, both versions are kept as a conflict copy. The progress bar counts real bytes, and with iCloud Drive the sync stays in progress until macOS has uploaded every file. The guide lists [what is and isn't included](https://getoverheard.dev/cloud-storage/).

Cloud destination changes now offer Copy or Move, recover missing local files from the original provider, and verify the destination before removing any originals. Sync now also repairs missing remote files; see [cloud sync](docs/cloud-sync.md#destination-changes-and-reconciliation). The transcript’s share and folder menus include account-only cloud folder links when enabled.

**[Read the guide: how cloud storage works →](https://getoverheard.dev/cloud-storage/)** Developers and self-hosters: [technical reference](docs/cloud-sync.md).

## Features

**Recording**
- Starts automatically when Meet, Teams, Slack, Webex or Zoom start using the microphone (or with one click, or `overheard://toggle`)
- In **Settings → When Overheard is closed**, enable notifications or automatic recording for calls in apps and browsers that use audio input and output together. macOS may ask you to allow Overheard under **Login Items**. Use `overheard://record` to start recording without stopping a recording already in progress.
- Bookmark important moments while recording with **⌃⌥M** from any app
- Optional keyword alerts: when someone in the call says a word you chose (your name, "deadline"…), you get a notification and the moment is bookmarked. Off by default, recognised on your Mac, nothing saved
- Your microphone is leveled to match the call, with optional echo reduction for people who use speakers
- Calendar integration: meetings get the event title and attendees
- **Meeting Wrapped** in the menu bar panel builds a year in review from calendars synced to your Mac, including events from before installation. Choose a year, then save a PNG or share a link with aggregate stats and a joke. [Try the web demo](https://getoverheard.dev/wrapped/). Calendar access is separate from adding titles to recordings. Totals reflect scheduled time through today, including overlapping events and personal blocks. Free, declined, cancelled and all-day events are excluded.
- Survives device changes (AirPods connecting mid-call, sample rate switches)

**Transcripts**
- Speaker diarization; your own voice is labelled with your name
- Rename speakers, edit lines, click any line to play it back
- Talk-time per speaker, search with highlighting, export audio sections as `.m4a`
- Import audio/video files or links (YouTube, podcasts — via `yt-dlp`) and transcribe them too

**AI**
- Automatic summary with decisions, action items (checkable) and bookmarked moments
- Send action items to Apple Reminders with one click (an "Overheard" list; deadlines in the text become due dates)
- Recurring meetings: a "Series" view lists the other standups or weekly syncs, their action items still open, and asks the AI what changed
- Chat across all your meetings or a single one
- MCP server with `list_meetings`, `search_meetings`, `get_meeting`, `list_action_items` and, if you allow it, actions like starting a recording or checking off a task

**Sharing**
- PDF export, copy summary/transcript, markdown notes with frontmatter for Obsidian, Logseq or Notion

**Storage**
- Optional backup to Dropbox, Google Drive or OneDrive in one click, or iCloud Drive with no sign-in; synced folders (Aruba Drive, Synology Drive), pCloud, Koofr, kDrive, Nextcloud and S3-compatible storage too
- Free up local audio by hand, after 7–90 days or above a storage limit, only once the upload is verified; download it back with one click
- Audio goes to the cloud compressed without loss, about 4 times smaller, and comes back identical to the original (or about 14 times smaller with the optional maximum-savings format)
- Interrupted uploads resume where they stopped; sync pauses on hotspots and Low Data Mode
- Flags Dropbox, iCloud and Syncthing conflict copies for review

The interface is available in English, Italian, Spanish, French, German, Portuguese, Simplified Chinese, Hindi, Arabic, Japanese, Russian, and Bengali.

Choose the app language in Settings, then quit and reopen Overheard to apply it. Select System language to follow macOS. This setting is separate from the meeting transcription language.

The additional translations are machine-assisted drafts with an editorial review. They still need native-speaker review; see [translation sources and review scope](docs/localization-review.md). Run `python3 scripts/check-localizations.py` on macOS to check the localization files.

## Install

Requires an **Apple Silicon** Mac with **macOS 14.2** or later (on-device transcription needs **macOS 15**).

1. Download the latest `.dmg` from [Releases](../../releases/latest) and drag **Overheard** to Applications — or `brew install --cask anonbeat1/tap/overheard`. It is signed and notarized by Apple, so it opens with a double click.
2. Open it: the icon appears in the menu bar. Grant microphone and audio recording access on the first recording.
3. Transcription runs *On this Mac* by default on macOS 15 using Cohere Transcribe 2 (~2.5 GB for 2B, or ~700 MB for the lightweight Nano model, no account). You can also switch to ElevenLabs in **Settings → Transcription** and paste an API key with the *Speech to Text* permission.
4. Optional: install [Claude Code](https://claude.com/claude-code) or Codex for summaries and chat, then click **Connect to Claude** in Settings to enable the MCP server.

### Claude Code plugin

Instead of **Connect to Claude**, Claude Code users can install the plugin: the same MCP server plus three skills.

```
/plugin marketplace add anonbeat1/overheard
/plugin install overheard@overheard
```

- `/overheard:recap` — decisions, action items and open questions of a meeting, with the minute of each
- `/overheard:followup` — a ready-to-send follow-up email
- `/overheard:todo` — your open action items across meetings

It expects the app in `/Applications`. Use one or the other: with both, Claude sees the tools twice.

### Build from source

```bash
git clone https://github.com/anonbeat1/overheard.git
cd overheard
./build.sh        # builds the app and the local transcriber, installs to ~/Applications
./package.sh      # optional: creates dist/Overheard-<version>.dmg
```

Needs Xcode 16 or later. The first build downloads and compiles the on-device transcription stack (MLX), which takes a few minutes.

## Where your data lives

Everything stays in `~/Meetings`, one folder per meeting:

```
~/Meetings/2026-10-14_113035/
  recording.wav   call audio
  mic.wav         your microphone
  transcript.md   **[mm:ss] Speaker:** text
  summary.md      summary, decisions, action items
  bookmarks.txt   bookmarked moments (seconds)
```

Plain files, so other tools can read them. Audio is sent to ElevenLabs only if you choose it as the engine; summaries and chat send transcript text to the AI CLI you use. Old meetings can be moved to the Trash automatically after 7–365 days.

## Automation

| URL | Action |
|---|---|
| `overheard://toggle` | start / stop recording |
| `overheard://bookmark` | bookmark the current moment |
| `overheard://meetings` | open the meeting library |
| `overheard://import?url=<link or file>` | import and transcribe |

```bash
open -g overheard://toggle
```

## FAQ

**Is Overheard free?** Yes. MIT licensed, no account, no subscription. ElevenLabs bills you for cloud transcription only if you choose it; on-device transcription costs nothing.

**Does a bot join the meeting?** No. Overheard records the call from your Mac with Core Audio process taps, so nothing appears in the participant list.

**Does it work with Zoom or Webex?** Yes, it records anything that plays audio on your Mac. It starts automatically for Meet, Teams, Slack, and the Webex and Zoom Mac apps; for other apps, start it with one click.

**Does it run on Intel Macs or Windows?** No. It needs an Apple Silicon Mac with macOS 14.2 or later (macOS 15 for on-device transcription).

**Do I need Claude?** No. Recording and transcription work on their own; summaries and chat use Claude Code, Codex or Apple Intelligence, and the MCP server is for asking from Claude.

## Please record responsibly

Recording people may require their consent, depending on where you and they are. Tell participants you are recording. You are responsible for complying with the laws that apply to you.

## Credits

- [speech-swift](https://github.com/soniqo/speech-swift) (Apache 2.0) for on-device inference
- [Cohere Transcribe 2](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) and [Cohere Transcribe 2 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) (Apache 2.0), MLX conversions by aufklarer ([2B](https://huggingface.co/aufklarer/Cohere-Transcribe-2-2B-MLX-8bit), [Nano](https://huggingface.co/aufklarer/Cohere-Transcribe-2-Nano-MLX-8bit))
- [pyannote speaker-diarization-community-1](https://huggingface.co/pyannote/speaker-diarization-community-1) (CC-BY-4.0) and [segmentation-3.0](https://huggingface.co/pyannote/segmentation-3.0) (MIT) by pyannote, Core ML / MLX conversions by aufklarer
- [ElevenLabs Scribe](https://elevenlabs.io/speech-to-text) for cloud transcription

Not affiliated with Anthropic, OpenAI, Google, Microsoft, Slack or ElevenLabs.

## License

[MIT](LICENSE) © 2026 Gabriele Spilotri Cavaiola
