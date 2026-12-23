import test from 'node:test';
import assert from 'node:assert/strict';
import '../docs/wrapped/transcripts.js';

test('Overheard Markdown uses header date and final turn, excludes names and metadata', () => {
  const turn = parseTranscript('# Transcript — 2026-03-02_093501\nTitle: Quick question\nBookmarks: [09:02:30]\n\n**[00:00] Quick question:** Mi sentite?\n\n**[1:09:30] PrivateName:** MI SENTITE?');
  assert.deepEqual(turn, { start: new Date(2026, 2, 2, 9, 35, 1), minutes: 69.5, phrases: { 'Mi sentite?': 2 } });
});

test('folder and Obsidian dates are local, dated records outside the selected year are skipped', () => {
  const text = '[61:32] quick question';
  const file = 'Meetings/2026-01-02_1723/transcript.md';
  assert.equal(parseTranscript(text, file).start.getTime(), new Date(2026, 0, 2, 17, 23).getTime());
  assert.equal(parseTranscript(text, file, 2025), null);
  assert.equal(parseTranscript(text, 'client_2025-01-20.txt'), null);
  assert.equal(parseTranscript('---\ndate: 2025-10-01T10:00\n---\n' + text, file), null);
  assert.equal(parseTranscript(text).minutes, 61 + 32/60);
});

test('SRT and WebVTT use cue ends and match multilingual phrases across subtitle wraps', () => {
  const srt = parseTranscript('1\r\n00:00:00,000 --> 00:01:01,500\r\nYOU’RE ON MUTE!\r\n');
  assert.deepEqual(srt, { start: null, minutes: 1.025, phrases: { "You're on mute": 1 } });
  const vtt = parseTranscript('WEBVTT\n\n00:01.100 --> 02:00.000 align:start\n<v PrivateName>Vedete lo\nschermo?</v>\n');
  assert.deepEqual(vtt, { start: null, minutes: 2, phrases: { 'Vedete lo schermo?': 1 } });
});

test('timestamped text, insufficient data and impossible ranges', () => {
  assert.deepEqual(parseTranscript('00:00 hello\n(02:30) Can you see my screen?'), {
    start: null, minutes: 2.5, phrases: { 'Can you see my screen?': 1 }
  });
  for (const text of ['', 'Hello!', '[00:00] hi', '[10:69] hi', '00:20.000 --> 00:01.000\nline']) {
    assert.equal(parseTranscript(text), null);
  }
});

test('aggregate weekday by call count, reject arbitrary phrase labels and ignore invalid durations', () => {
  const stats = meetingStats([
    parseTranscript('[10:00] QUICK QUESTION', '2026-03-02.txt'),
    parseTranscript('00:20:00 quick question', '2026-03-09.txt'),
    { start: new Date(2026, 2, 3), minutes: 90, phrases: { PrivateName: 1000 } },
    { minutes: -2 }, null
  ]);
  assert.deepEqual([stats.count, stats.hours, stats.longest, stats.busiestDay, stats.topPhrase, stats.phraseCount],
    [3, 2, 90, 'Monday', 'Quick question', 2]);
  assert.ok(!JSON.stringify(stats).includes('PrivateName'));
  assert.equal(meetingStats([]).topPhrase, null);
  assert.equal(meetingStats([{ minutes: 12 }]).busiestDay, null);
});
