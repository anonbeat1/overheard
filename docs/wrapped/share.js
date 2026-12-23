// Public, self-contained snapshots. Only allow numeric aggregates and known IDs.
// Keep this v1 contract compatible with WrappedStats.shareURL on macOS.
(() => {
  const sources = { c: 'calendar', t: 'transcripts', d: 'demo' };
  const base = 'https://getoverheard.dev/wrapped/';
  function decode(hash) {
    if (typeof hash !== 'string' || hash.length > 180) return null;
    const parts = hash.split('.');
    if (parts.length !== 14 || parts[0] !== '#v1' || !Object.hasOwn(sources, parts[1])) return null;
    const mode = sources[parts[1]],
      art = parts[2];
    if (!parts.slice(3).every((s) => /^(0|[1-9][0-9]{0,13})$/.test(s))) return null;
    const [year, count, totalMs, longestMs, ...weekdays] = parts.slice(3).map(Number);
    const dated = weekdays.reduce((a, b) => a + b, 0);
    if (
      year < 1900 ||
      year > 9999 ||
      !count ||
      count > 10000000 ||
      !longestMs ||
      longestMs > 366 * 86400000 ||
      longestMs > totalMs ||
      totalMs / count > longestMs ||
      dated > count ||
      (mode === 'calendar' && dated !== count)
    )
      return null;
    const stats = { ...summarizeWrapped(count, totalMs / 60000, longestMs / 60000, weekdays), year };
    const variant = wrappedJokes(stats).findIndex((joke) => joke.art === art);
    return variant < 0 ? null : { stats, mode, variant };
  }
  function encode(stats, mode, art) {
    const source = Object.keys(sources).find((k) => sources[k] === mode);
    const hash = [
      '#v1',
      source,
      art,
      stats.year ?? 2026,
      stats.count,
      Math.round(stats.hours * 3600000),
      Math.round(stats.longest * 60000),
      ...stats.weekdays,
    ].join('.');
    return decode(hash) ? base + hash : null;
  }
  globalThis.wrappedShare = { encode, decode };
})();
