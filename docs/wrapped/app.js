(() => {
  const $ = (selector) => document.querySelector(selector);
  const importer = $('#importer'),
    exporter = $('#exporter'),
    story = $('#story');
  const status = $('#status'),
    feedback = $('#feedback');
  const inputs = [...importer.querySelectorAll('input')];
  let run = 0;

  $('#open').onclick = () => importer.showModal();
  importer.onclose = () => {
    run++;
    status.textContent = '';
    for (const input of inputs) input.disabled = false;
  };
  $('#folderLabel').hidden = !('webkitdirectory' in $('#folder'));
  $('#demo').onclick = () => {
    // Match the native preview's distribution across weekdays.
    const demoDays = [0, 20, 90, 42, 30, 10, 0].flatMap((n, day) => Array(n).fill(day));
    const records = demoDays.map((day, i) => ({
      start: new Date(2026, 0, 4 + day + 7 * (i % 50)),
      minutes: i === 0 ? 159 : i === 1 ? 66 : 34.5,
      phrases: i < 87 ? { 'Can you see my screen?': 1 } : {},
    }));
    play(meetingStats(records), 'demo');
  };

  function play(stats, mode, sharedVariant = null) {
    const initialHash = location.hash;
    importer.close();
    $('#home').hidden = true;
    story.hidden = false;
    window.scrollTo(0, 0);
    showStory(
      story,
      stats,
      mode,
      () => {
        if (sharedVariant !== null) {
          if (location.hash === initialHash) history.replaceState(null, '', location.href.split('#')[0]);
          document.title = 'Meeting Wrapped 2026 · Overheard';
        }
        story.hidden = true;
        $('#home').hidden = false;
        $(mode === 'demo' ? '#demo' : '#open').focus({ preventScroll: true });
      },
      (variant) => exportCard(stats, mode, variant),
      sharedVariant,
    );
  }

  for (const input of inputs)
    input.onchange = async () => {
      const batch = ++run;
      const calendar = input.id === 'calendar';
      const files = Array.from(input.files).filter((file) =>
        input.id === 'folder'
          ? file.name === 'transcript.md'
          : calendar || /\.(md|txt|vtt|srt)$/i.test(file.name),
      );
      input.value = '';
      for (const other of inputs) other.disabled = true;
      const records = [];
      try {
        for (const [i, file] of files.entries()) {
          status.textContent = 'Reading on this device · ' + (i + 1) + ' / ' + files.length;
          if (file.size > 32 * 1024 * 1024) throw new RangeError();
          const text = await file.text();
          if (run !== batch) return;
          if (calendar) {
            playIfValid(parseCalendar(text), 'calendar');
            return;
          }
          const record = parseTranscript(text, file.webkitRelativePath || file.name);
          if (record) records.push(record);
        }
        playIfValid(records, 'transcripts');
      } catch (error) {
        status.textContent =
          error instanceof RangeError
            ? 'Try a smaller export (up to 32 MB per file) or fewer recurring events.'
            : 'Could not read the export. Check the file format and try again.';
      } finally {
        if (run === batch) for (const other of inputs) other.disabled = false;
      }
    };

  function playIfValid(records, mode) {
    const stats = meetingStats(records);
    if (stats.count) play(stats, mode);
    else
      status.textContent =
        mode === 'calendar'
          ? 'No timed events found in 2026. Choose an unzipped .ics calendar.'
          : 'No 2026 transcripts with a positive timestamp found. Look for [mm:ss] or subtitle cues.';
  }

  // Same-document navigation (including a second pasted link) must replace the old story.
  function openSnapshot() {
    const hash = location.hash;
    if (!hash.startsWith('#v')) {
      $('#link-error').hidden = true;
      if (story.querySelector('.ws-create')) {
        exporter.close();
        story.querySelector('.ws-close')?.click();
      }
      return;
    }
    if (exporter.open) exporter.close();
    if (importer.open) importer.close();
    run++;
    story.querySelector('.ws-close')?.click();
    const snapshot = wrappedShare.decode(hash);
    $('#link-error').hidden = !!snapshot;
    if (!snapshot) return;
    document.title = 'Shared Meeting Wrapped ' + snapshot.stats.year + ' · Overheard';
    play(snapshot.stats, snapshot.mode, snapshot.variant);
  }
  window.addEventListener('hashchange', openSnapshot);
  openSnapshot();

  let exportRevision = 0;
  exporter.onclose = () => {
    exportRevision++;
  };
  async function exportCard(stats, mode, variant = 0) {
    const revision = ++exportRevision;
    const options = wrappedJokes(stats);
    const joke = options[variant];
    const link = wrappedShare.encode(stats, mode, joke.art);
    const copy = $('#copy-link'),
      manual = $('#manual-link');
    manual.hidden = true;
    manual.value = '';
    copy.disabled = !link;
    copy.onclick = async () => {
      try {
        await navigator.clipboard.writeText(link);
        if (revision === exportRevision) feedback.textContent = 'Link copied';
      } catch {
        if (revision !== exportRevision) return;
        manual.value = link;
        manual.hidden = false;
        manual.select();
        feedback.textContent = 'Copy the selected link.';
      }
    };
    const remix = $('#remix');
    remix.disabled = true;
    remix.onclick = () => exportCard(stats, mode, (variant + 1) % options.length);
    const canvas = $('#exporter canvas');
    feedback.textContent = '';
    $('#share').hidden = true;
    $('#download').disabled = true;
    await document.fonts.ready;
    if (revision !== exportRevision) return;
    drawWrappedCard(canvas, stats, mode, joke);
    if (!exporter.open) exporter.showModal();
    canvas.toBlob((blob) => {
      if (revision !== exportRevision) return;
      remix.disabled = false;
      if (!blob) {
        feedback.textContent = 'Could not create an image.';
        return;
      }
      const file = new File([blob], 'meeting-wrapped-' + (stats.year ?? 2026) + '.png', {
        type: 'image/png',
      });
      $('#download').disabled = false;
      $('#download').onclick = () => {
        const a = document.createElement('a');
        a.download = file.name;
        a.href = URL.createObjectURL(file);
        a.click();
        setTimeout(() => URL.revokeObjectURL(a.href), 30000);
      };
      if (navigator.canShare?.({ files: [file] })) {
        $('#share').hidden = false;
        $('#share').onclick = async () => {
          try {
            await navigator.share({ files: [file], title: 'Meeting Wrapped ' + (stats.year ?? 2026) });
          } catch (error) {
            if (error.name !== 'AbortError') feedback.textContent = 'Save the PNG to share it manually.';
          }
        };
      }
    });
  }
})();

// Same square, type hierarchy and weekday plot as WrappedPoster on macOS.
function drawWrappedCard(canvas, stats, mode, joke) {
  canvas.width = canvas.height = 1080;
  const c = canvas.getContext('2d');
  const bg = c.createRadialGradient(1080, 0, 0, 1080, 0, 996);
  bg.addColorStop(0, '#531b22');
  bg.addColorStop(1, '#000');
  c.fillStyle = bg;
  c.fillRect(0, 0, 1080, 1080);
  function line(s, x, y, size, weight = 700, max = 940, color = '#fff') {
    c.font = weight + ' ' + size + 'px Geist, sans-serif';
    c.letterSpacing = -size * 0.035 + 'px';
    c.fillStyle = color;
    c.fillText(s, x, y, max);
  }
  const peach = '#ffad61',
    pale = '#c5bcc0';
  line('Meeting Wrapped', 70, 115, 53);
  line(String(stats.year ?? 2026), 885, 115, 44, 750, 128, peach);
  const label =
    mode === 'calendar'
      ? 'Time booked'
      : mode === 'demo'
        ? 'Demo data · Time in meetings'
        : 'Time in meetings · Estimated';
  line(label, 70, 222, 34, 600, 620, pale);
  const flame = c.createLinearGradient(64, 244, 510, 384);
  flame.addColorStop(0, peach);
  flame.addColorStop(0.52, '#ff6165');
  flame.addColorStop(1, '#ff559a');
  function duration(m) {
    const n = Math.round(m);
    return n < 60
      ? (n || '<1') + ' min'
      : Math.floor(n / 60) + ' h' + (n % 60 ? ' ' + (n % 60) + ' min' : '');
  }
  line(duration(stats.hours * 60), 62, 380, 156, 900, 640, flame);
  c.save();
  c.translate(739, 112);
  c.scale(0.49, 0.49);
  wrappedArt.paint(c, 'cover', 0);
  c.restore();
  const heading = joke.title + (joke.number ? ' × ' + joke.number.toLocaleString('en-US') : '');
  if (joke.art === 'song')
    line(
      mode === 'calendar' ? 'During the longest event' : 'During the longest call',
      70,
      433,
      28,
      600,
      850,
      pale,
    );
  line(heading, 70, 496, 50, 800, 940, peach);
  const words = joke.line.split(' ');
  let first = '';
  while (words.length && (first + ' ' + words[0]).length < 49) first += (first ? ' ' : '') + words.shift();
  line(first, 70, 554, 38, 580);
  if (words.length) line(words.join(' '), 70, 601, 38, 580);
  if (stats.busiestDay) {
    c.save();
    c.translate(65, 599);
    c.scale(0.71, 0.71);
    wrappedArt.paint(c, 'calendar', 0, stats);
    c.restore();
  } else {
    c.save();
    c.translate(105, 636);
    c.scale(0.48, 0.48);
    wrappedArt.paint(c, 'clock', 0);
    c.restore();
  }
  const calendar = mode === 'calendar';
  const rows = [
    [calendar ? 'Calendar events' : 'Calls on record', stats.count.toLocaleString('en-US')],
    [calendar ? 'Longest event' : 'Longest call', duration(stats.longest)],
    ['Busiest weekday', stats.busiestDay || 'Unknown'],
  ];
  rows.forEach(([key, value], i) => {
    line(key, 557, 679 + i * 96, 29, 550, 450, pale);
    line(value, 557, 725 + i * 96, 41, 750, 450);
  });
  line('Overheard  /  getoverheard.dev', 70, 1010, 34);
  canvas.setAttribute('aria-label', [label, duration(stats.hours * 60), heading, joke.line].join('. '));
}
