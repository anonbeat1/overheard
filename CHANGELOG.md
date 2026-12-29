# Changelog

What's new in each version of Overheard. `release.sh` puts the section of the version it publishes
in the update window and on the GitHub release, so write it for people who use the app.

## Unreleased

- WhatsApp, Telegram, FaceTime and Discord calls no longer start recording on their own, so voice messages are not recorded. A notification asks **Record** or **Don't record**, and goes away when the call ends.
- Voice messages that only use the microphone, in Slack, Teams or a browser, no longer start a recording: automatic recording waits for the app to play audio too.

## 0.6

- **Meeting Wrapped** turns your calendar into an interactive year in review. Open it from the menu bar and pick a year. It includes events synced to your Mac from before you installed Overheard.
- See how much time you booked, your busiest weekday and how many naps you could have taken. Totals reflect scheduled time, including overlapping events.
- Pick a joke and save a PNG or copy a link to the interactive recap. Anyone with the link can see the aggregate stats and joke. Event titles, attendee names and transcripts stay out of the link.

## 0.5.1

- **When Overheard is closed** works: in 0.5 it showed "Monitor unavailable" and could not start. If you had turned it on, it starts by itself after this update.

## 0.5

- **On-device transcription with Cohere Transcribe 2**: it misses fewer words than before, at the same speed, recognizes the language by itself and places each word with the right speaker. Pick **2B** (most accurate, ~2.5 GB) or **Nano** (~700 MB, good for Macs with 8 GB of memory) in Settings. If you already transcribe on your Mac, the new model downloads in the background once.
- **Clean transcript**, on by default: drops filler words and false starts. Turn it off in Settings for a word-for-word transcript, on your Mac or with ElevenLabs.
- **More calls start recording on their own**: the Zoom and Webex Mac apps. Optional and off by default: WhatsApp, Telegram, FaceTime and Discord calls, and noticing calls even when Overheard is closed. Thanks @Til0r!
- **Long recordings** are transcribed in blocks, so hours-long meetings no longer fail, and long silences are skipped. The player shows silences in red and the loudness on hover. Thanks @Til0r!
- See **transcription progress** as it happens. If a recording goes silent for two minutes, Overheard asks whether to keep going and stops it after five more. Thanks @Til0r!
- **Keyword alerts**, optional: get a notification and a bookmark when someone in the call says a word you chose. It listens on your Mac and saves nothing. Thanks @VitoSaulle!
- **Send action items to Apple Reminders** with one click, in an "Overheard" list; dates written in a task become due dates. Thanks @VitoSaulle!
- **Recurring meetings**: a Series view lists the other standups or weekly syncs, the action items still open, and asks the AI what changed. Thanks @VitoSaulle!
- When a transcription fails, **Send report…** shows exactly what would leave your Mac (never audio, transcripts or names) and opens a prefilled GitHub issue. Thanks @Til0r!

## 0.4

- **Cloud storage**, off until you turn it on: keep a copy of every meeting in Google Drive, Dropbox, OneDrive, iCloud Drive, a synced folder, WebDAV (Nextcloud, NAS…) or S3-compatible storage. Each copy is checked before anything is removed from your Mac. Thanks @Til0r!
- **Free up audio space**: once a meeting is transcribed and safely in the cloud, its audio can leave your Mac and come back with one click when you want to listen again. It can also happen automatically after 7, 30 or 90 days.
- Nothing is ever deleted for good: removed cloud copies go to the service's trash, and a meeting deleted on the cloud side is not uploaded again unless you choose to.
- **Sync conflict copies** (Syncthing, Dropbox, iCloud, Drive) show up in the library to review instead of appearing as new meetings.
- Uploads and downloads show size, speed and time left, with a Stop button. Guide: [getoverheard.dev/cloud-storage](https://getoverheard.dev/cloud-storage/).
- Overheard now speaks **ten more languages**: Arabic, Bengali, Chinese (Simplified), French, German, Hindi, Japanese, Portuguese, Russian and Spanish. It follows your Mac's language, or pick one in Settings. Thanks again @Til0r!
- Settings content no longer scrolls under the window buttons.

## 0.3.2

- Select several meetings in the library (checklist button or ⌘-click) and move them to the Trash with one confirmation. Thanks @VitoSaulle!
- **Tell participants** while recording: copies a short message to paste in the call chat, saying you are recording and that they can ask you to stop.

## 0.3.1

- New installs on macOS 15 transcribe **on your Mac** by default: no account and no API key. The models download during the introduction. If you already use ElevenLabs, nothing changes.
- Summaries with Claude Code run with no tools and no MCP servers, in an empty folder: whatever anyone says in a call stays text and is never run as a command.
- Updates now come from getoverheard.dev.

## 0.3

- **Apple Intelligence** for summaries and chat: everything on your Mac, no account and nothing to install (macOS 26, Apple Intelligence turned on).
- Pick the AI for summaries and chat in **Settings**: Claude Code, Codex or Apple Intelligence.
- Updates no longer interrupt you: during a call or a transcription Overheard waits, and shows a dot on the menu bar icon instead.
- New option: **Install updates automatically**.
- Signed and notarized by Apple: Overheard opens with a double click, no more "Open Anyway". Because the signature changes, macOS asks once more for microphone and system audio access after this update.

## 0.2.2

- Chat explains what to install when neither Claude Code nor Codex is found, instead of accepting questions it cannot answer.
- Shows which engine transcribed each meeting (ElevenLabs, on your Mac, or fallback).

## 0.2.1

- Fixed meetings showing "Recording interrupted" while the call was still being recorded.
- **Retry** button for failed transcriptions.

## 0.2

- Recordings interrupted by quitting or a crash are recovered and transcribed at the next launch.
- ElevenLabs key is checked as soon as you paste it, with a clear message if it is wrong or lacks the Speech to Text permission.
- Claude Code and Codex are found even when installed with nvm, npm or in `~/.zshrc`.
- Permissions are asked one by one in the introduction.

## 0.1

- First release: recording, transcription, summaries, chat, MCP server, automatic updates.
