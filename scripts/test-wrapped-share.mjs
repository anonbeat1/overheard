import test from 'node:test';
import assert from 'node:assert/strict';
import '../docs/wrapped/transcripts.js';
import '../docs/wrapped/story.js';
import '../docs/wrapped/share.js';

const native = '#v1.c.song.2025.192.406800000.9540000.0.20.90.42.30.10.0';
test('Mac shared link restores year, selected joke, time and weekday chart', () => {
  const { stats, mode, variant } = wrappedShare.decode(native);
  assert.equal(stats.year, 2025);
  assert.equal(mode, 'calendar');
  assert.equal(stats.hours, 113);
  assert.equal(stats.busiestDay, 'Tuesday');
  assert.equal(wrappedJokes(stats)[variant].number, 26);
  assert.equal(wrappedShare.encode(stats, mode, 'song'), 'https://getoverheard.dev/wrapped/' + native);
});
test('undated transcripts share totals without personal content or catchphrases', () => {
  const stats = meetingStats([parseTranscript('[15:00] PrivateName: Quick question', 'private.md')]);
  const url = wrappedShare.encode(stats, 'transcripts', 'song');
  assert.equal(url, 'https://getoverheard.dev/wrapped/#v1.t.song.2026.1.900000.900000.0.0.0.0.0.0.0');
  const snapshot = wrappedShare.decode(new URL(url).hash);
  assert.equal(snapshot.stats.busiestDay, null);
  assert.equal(snapshot.stats.topPhrase, undefined);
});
test('invalid or inconsistent values and unknown joke IDs are rejected', () => {
  for (const hash of [
    native + '.extra',
    native.replace('song', 'unknown'),
    native.replace('192', '1'),
    native.replace('9540000', '1040000000'),
    native.replace('2025', '<img>'),
    native.replace('20', '-20'),
    native.replace('.c.', '.x.'),
    native.replace('v1', 'v2'),
    '#v1.c',
    'x'.repeat(10000),
  ]) {
    assert.equal(wrappedShare.decode(hash), null);
  }
});
