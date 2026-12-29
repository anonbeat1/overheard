// Keep the raw text inside parseTranscript. Only known labels can reach a share card.
(() => {
  'use strict';
  const phrases = [
    ['Can you see my screen?', /\b(?:can you|can everyone) see my screen\b/g],
    ["You're on mute", /\byou(?:'re| are) (?:on mute|muted)\b/g],
    ['Can you hear me?', /\bcan you hear me\b/g],
    ['Quick question', /\bquick question\b/g],
    ['Quick call', /\bquick call\b/g],
    ['Circle back', /\bcircle back\b/g],
    ['Take this offline', /\btake (?:this|it) offline\b/g],
    ['Mi sentite?', /\bmi sentite\b/g],
    ['Vedete lo schermo?', /\bvedete (?:il mio |lo )schermo\b/g],
    ['Sei in muto', /\bsei (?:in (?:muto|mute)|mutato|mutata)\b/g],
    ['Una domanda veloce', /\buna domanda (?:veloce|al volo)\b/g],
    ['Ci aggiorniamo', /\bci aggiorniamo\b/g],
    ['Un attimo', /\bun attimo\b/g]
  ];

  function recordingDate(text, filename) {
    // Native Overheard header, Obsidian front matter or the innermost dated path.
    const header = text.match(/^(?:# Transcript [—-] |date:\s*)[^\r\n]*/im)?.[0];
    const pattern = /(?:^|[^0-9])(\d{4})-(\d{2})-(\d{2})(?!\d)(?:[_T ](\d{2})[.:]?(\d{2})(?:[.:]?(\d{2}))?)?/g;
    const match = header?.matchAll(pattern).next().value || Array.from(filename.matchAll(pattern)).pop();
    if (!match) return null;
    const [, y, m, d, h = '0', min = '0', s = '0'] = match;
    const date = new Date(+y, +m - 1, +d, +h, +min, +s);
    return date.getMonth() === +m - 1 && date.getDate() === +d ? date : null;
  }

  const seconds = stamp => stamp.replace(',', '.').split(':').reduce((n, x) => n * 60 + Number(x), 0);
  const stamp = '(?:\\d{1,2}:[0-5]\\d|\\d{1,3}):[0-5]\\d(?:[.,]\\d{1,3})?';
  const cue = new RegExp('^(' + stamp + ')\\s+-->\\s+(' + stamp + ')(?=\\s|$)');
  const turn = new RegExp('^(?:\\*\\*)?[[\\(]?(' + stamp + ')(?=\\s|\\]|\\)|$)');

  function parseTranscript(text, filename = '', year = 2026) {
    if (typeof text !== 'string' || !text.trim()) return null;
    const start = recordingDate(text, filename);
    if (start && start.getFullYear() !== year) return null;
    let last = 0, inCue = false, inTurn = false;
    const speech = [];
    for (const raw of text.split(/\r\n?|\n/)) {
      const line = raw.trim();
      if (!line) {
        inCue = inTurn = false;
        continue;
      }
      const range = line.match(cue);
      if (range) {
        const end = seconds(range[2]);
        inCue = end > seconds(range[1]);
        if (inCue) last = Math.max(last, end);
        continue;
      }
      if (inCue) {
        speech.push(line.replace(/<[^<>]*>/g, ''));
        continue;
      }
      const marker = line.match(turn);
      if (marker) {
        last = Math.max(last, seconds(marker[1]));
        speech.push(line.slice(marker[0].length).replace(/^[\])]?\s*(?:[^:]{1,80}:\*\*)?/, ''));
        inTurn = true;
      } else if (inTurn) {
        speech.push(line);
      }
    }
    if (!last || !speech.length) return null;
    const body = speech.join(' ').toLowerCase().replace(/’/g, "'").replace(/\s+/g, ' ');
    const counts = {};
    for (const [label, pattern] of phrases) {
      const hits = body.match(pattern);
      if (hits) counts[label] = hits.length;
    }
    return { start, minutes: last / 60, phrases: counts };
  }

  function persona(count, total, longest) {
    if (!count) return ['Off Grid', 'The calendar is quiet. Enjoy it.'];
    if (total / count < 15) return ['Speed Runner', 'You treat the end call button like a buzzer.'];
    if (longest >= 120) return ['Marathoner', 'At least one call deserved an intermission.'];
    if (total / count >= 45) return ['Deep Diver', 'You bring a packed lunch to a quick sync.'];
    if (count >= 100) return ['Slot Hunter', 'You can fit a call between two other calls.'];
    return ['Time Keeper', 'You still remember what a free afternoon looks like.'];
  }

  function meetingStats(records) {
    const visits = Array(7).fill(0);
    const counts = new Map(phrases.map(([label]) => [label, 0]));
    let count = 0, total = 0, longest = 0;
    for (const record of records) {
      if (!record || !Number.isFinite(record.minutes) || record.minutes <= 0) continue;
      count++;
      total += record.minutes;
      longest = Math.max(longest, record.minutes);
      if (record.start instanceof Date && Number.isFinite(record.start.getTime())) visits[record.start.getDay()]++;
      for (const [label, n] of Object.entries(record.phrases || {})) {
        if (counts.has(label) && Number.isSafeInteger(n) && n > 0) counts.set(label, counts.get(label) + n);
      }
    }
    let topPhrase = null, phraseCount = 0;
    for (const [label, n] of counts) {
      if (n > phraseCount) {
        topPhrase = label;
        phraseCount = n;
      }
    }
    return { ...summarizeWrapped(count,total,longest,visits), topPhrase, phraseCount };
  }

  function summarizeWrapped(count,total,longest,visits) {
    const days = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
    const peak = Math.max(...visits);
    const busiestDay = peak ? days[visits.indexOf(peak)] : null;
    const [personality, description] = persona(count, total, longest);
    return { weekdays: visits, count, hours: total / 60, longest, busiestDay, personality, description };
  }

  Object.assign(globalThis, { parseTranscript, meetingStats, summarizeWrapped });
})();
