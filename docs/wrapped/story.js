(() => {
  // Keep the time bases in sync with WrappedJoke in the Mac app.
  globalThis.wrappedJokes = ({ hours, longest, count, personality, description }) => {
    const total = Math.round(hours * 3600000);
    const films = Math.floor(total / 6060000);
    const naps = Math.floor(total / 1200000);
    const plays = Math.floor(Math.round(longest * 60000) / 355000);
    const options = [];
    if (films)
      options.push({
        art: 'movie',
        number: films,
        title: 'Groundhog Day',
        line: 'Same day. Same meeting. At least the movie has an ending.',
      });
    if (naps)
      options.push({
        art: 'nap',
        number: naps,
        title: '20-minute naps',
        line: 'I could have woken up refreshed. I chose “Accept all.”',
      });
    if (plays)
      options.push({
        art: 'song',
        number: plays,
        title: 'Bohemian Rhapsody',
        line: 'Queen switched genres faster than we could share a screen.',
      });
    else
      options.push({
        art: 'speed',
        title: 'Speedrun',
        line: 'Over before I could finish asking “Can you hear me?”',
      });
    options.push({
      art: 'horror',
      title: count === 1 ? 'One invite' : count.toLocaleString('en-US') + ' invites',
      line: 'My calendar has a favorite genre. Horror.',
    });
    options.push({ art: 'award', title: personality, line: description });
    return options;
  };

  globalThis.showStory = (container, stats, mode, onExit, onShare, sharedVariant = null) => {
    const { count, hours, longest, busiestDay, topPhrase, phraseCount, personality, description } = stats;
    const scheduled = mode === 'calendar';
    const source = scheduled
      ? 'Calendar · scheduled'
      : mode === 'demo'
        ? 'Demo data'
        : 'Transcripts · estimated';
    const n = (value) => Number(value).toLocaleString('en-US', { maximumFractionDigits: 1 });
    const minutes = Math.round(longest);
    const duration =
      minutes >= 60
        ? Math.floor(minutes / 60) + 'h' + (minutes % 60 ? ' ' + (minutes % 60) + 'm' : '')
        : (minutes || '<1') + 'm';
    const options = wrappedJokes(stats);
    const find = (art) => options.find((option) => option.art === art);
    const film = find('movie'),
      song = find('song'),
      nap = find('nap');
    const slides = [
      [
        'clock',
        '#ffad61',
        scheduled ? 'Time booked' : 'Time in meetings',
        hours < 1 ? (Math.round(hours * 60) || '<1') + 'm' : n(hours) + 'h',
        hours >= 8
          ? `That’s ${n(hours / 8)} eight-hour workdays. I’d like to speak to whoever approved this.`
          : find('horror').line,
      ],
    ];
    if (film)
      slides.push([
        'movie',
        '#ff7552',
        'You could’ve watched Groundhog Day',
        n(film.number) + '×',
        film.line,
      ]);
    slides.push([
      'calendar',
      '#b694ff',
      scheduled ? 'Events on the books' : 'Calls on record',
      n(count),
      busiestDay
        ? `${busiestDay} was your busiest day. Maybe block out the next one.`
        : 'Your snooze button is proud of you.',
    ]);
    if (nap) slides.push(['nap', '#919aff', '20-minute naps you could’ve taken', n(nap.number), nap.line]);
    slides.push([
      'call',
      '#ff58b2',
      scheduled ? 'Longest booking' : 'Longest call',
      duration,
      song ? 'How many times could you play Bohemian Rhapsody in that time?' : find('speed').line,
    ]);
    if (song)
      slides.push(['song', '#ff649b', 'Bohemian Rhapsody, start to finish', n(song.number) + '×', song.line]);
    if (!scheduled && topPhrase && phraseCount) {
      slides.push([
        'quote',
        '#e59afe',
        'Most repeated catchphrase',
        '“' + topPhrase + '”',
        `Heard ${n(phraseCount)} ${phraseCount === 1 ? 'time' : 'times'}. ${topPhrase === 'Can you see my screen?' ? 'Yes. Including those 47 open tabs.' : 'Your unofficial office anthem.'}`,
      ]);
    }
    slides.push(['award', '#ff795f', 'Your meeting personality', personality, description]);

    const root = document.createElement('section');
    root.className = 'ws-root';
    root.setAttribute('aria-label', 'Meeting Wrapped ' + (stats.year ?? 2026));
    root.innerHTML = `
      <div class="ws-bar">
        <span class="ws-brand"><img src="../assets/icon-tile.svg" width="36" alt="">Overheard</span>
        <button class="ws-close" aria-label="Exit story">×</button>
      </div>
      <div class="ws-scroll" tabindex="0" aria-label="Scroll through your recap"></div>
      <div class="ws-nav">
        <button class="ws-prev" aria-label="Previous slide">↑</button>
        <span class="ws-index" aria-live="polite"></span>
        <div class="ws-steps"></div>
        <button class="ws-next"></button>
      </div>`;
    container.replaceChildren(root);
    const get = (selector) => root.querySelector(selector);
    const track = get('.ws-scroll'),
      next = get('.ws-next'),
      prev = get('.ws-prev');
    const reduced = matchMedia('(prefers-reduced-motion: reduce)');
    const cleanup = [];
    let index = -1,
      variant = sharedVariant ?? 0;
    const pages = slides.map(([art, color, label, title, caption], i) => {
      const section = document.createElement('section');
      section.className = 'ws-main';
      section.dataset.art = art;
      section.style.setProperty('--tone', color);
      section.innerHTML = `<div class="ws-copy"><div class="ws-meta"></div><div class="ws-label"></div><h2></h2><p></p></div>
        <canvas width="600" height="600" class="ws-art" aria-hidden="true"></canvas>`;
      const copy = section.firstElementChild,
        canvas = section.lastElementChild;
      copy.children[0].textContent = sharedVariant === null ? source : `Shared · ${stats.year} · ${source}`;
      copy.children[1].textContent = label;
      const heading = copy.children[2];
      heading.textContent = title;
      heading.style.fontSize =
        'min(' +
        Math.min(
          art === 'award' || art === 'quote' ? 16 : 30,
          140 / (art === 'call' ? title.length : Math.max(...title.split(' ').map((w) => w.length))),
        ) +
        'cqw,15svh)';
      copy.children[3].textContent = caption;
      track.append(section);
      if (art === 'award') {
        copy.insertAdjacentHTML(
          'beforeend',
          `<div class="ws-links">
          <button class="ws-remix">↻ Next joke</button>
          <a href="https://github.com/anonbeat1/overheard/releases/latest/download/Overheard-Mac.dmg">Get Overheard for Mac</a>
          <a href="https://github.com/anonbeat1/overheard" target="_blank" rel="noopener">GitHub ↗</a></div>`,
        );
        const redraw = () => drawWrappedCard(canvas, stats, mode, options[variant]);
        document.fonts.ready.then(redraw);
        copy.querySelector('button').onclick = () => {
          variant = (variant + 1) % options.length;
          redraw();
        };
        canvas.removeAttribute('aria-hidden');
      } else cleanup.push(wrappedArt.animate(canvas, art, stats));
      const dot = document.createElement('button');
      dot.setAttribute('aria-label', label);
      dot.onclick = () => go(i);
      get('.ws-steps').append(dot);
      return { section, dot, color };
    });
    function update(i) {
      if (index === i) return;
      index = i;
      root.style.setProperty('--accent', pages[i].color);
      pages.forEach(({ section, dot }, j) => {
        section.classList.toggle('is-current', i === j);
        dot.setAttribute('aria-current', String(i === j));
        section.inert = i !== j;
      });
      prev.disabled = i === 0;
      get('.ws-index').textContent = `0${i + 1}  /  0${pages.length}`;
      next.textContent = i === pages.length - 1 ? 'Share recap ↗' : 'Next ↓';
    }
    function go(i) {
      if (!pages[i]) return;
      track.scrollTo({
        top: pages[i].section.offsetTop - pages[0].section.offsetTop,
        behavior: reduced.matches ? 'instant' : 'smooth',
      });
    }
    // A trackpad fling can otherwise skip an entire comparison in Safari.
    // Leave zoom and taller-than-viewport content to the browser.
    let lastWheel = -Infinity,
      distance = 0,
      advanced = false;
    track.addEventListener(
      'wheel',
      (event) => {
        if (event.ctrlKey || event.metaKey || Math.abs(event.deltaX) >= Math.abs(event.deltaY)) return;
        if (pages[index].section.offsetHeight > track.clientHeight + 1) return;
        event.preventDefault();
        if (event.timeStamp - lastWheel > 170) {
          advanced = false;
          distance = 0;
        }
        lastWheel = event.timeStamp;
        if (advanced) return;
        distance += event.deltaY * (event.deltaMode === 0 ? 1 : 32);
        if (Math.abs(distance) >= 24) {
          advanced = true;
          go(index + Math.sign(distance));
        }
      },
      { passive: false },
    );
    track.onscroll = () => {
      const middle = track.getBoundingClientRect().top + track.clientHeight / 2;
      const found = pages.findIndex(({ section }) => section.getBoundingClientRect().bottom > middle);
      if (found !== -1) update(found);
    };
    const exit = () => {
      cleanup.forEach((stop) => stop());
      root.remove();
      onExit();
    };
    get('.ws-close').onclick = exit;
    if (sharedVariant !== null) {
      const create = document.createElement('button');
      create.className = 'ws-create';
      create.textContent = 'Get my Wrapped';
      create.onclick = exit;
      get('.ws-close').before(create);
    }
    next.onclick = () => (index === pages.length - 1 ? onShare(variant) : go(index + 1));
    prev.onclick = () => go(index - 1);
    root.onkeydown = (e) => {
      if (e.altKey || e.ctrlKey || e.metaKey || e.defaultPrevented) return;
      if (e.key === 'Escape') exit();
      else if (['ArrowRight', 'ArrowDown', 'PageDown'].includes(e.key)) go(index + 1);
      else if (['ArrowLeft', 'ArrowUp', 'PageUp'].includes(e.key)) go(index - 1);
      else return;
      e.preventDefault();
    };
    let start;
    track.ontouchstart = (e) => {
      start = e.touches.length === 1 ? e.touches[0] : null;
    };
    track.ontouchend = (e) => {
      if (!start || e.touches.length) return;
      const dx = e.changedTouches[0].clientX - start.clientX,
        dy = e.changedTouches[0].clientY - start.clientY;
      if (Math.abs(dx) > Math.max(45, Math.abs(dy) * 1.5)) go(index + (dx < 0 ? 1 : -1));
      start = null;
    };
    update(0);
    next.focus({ preventScroll: true });
  };
})();
