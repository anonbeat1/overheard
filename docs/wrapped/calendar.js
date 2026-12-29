// Local iCalendar reader for the recap. No titles, attendees or descriptions leave the parser.
(() => {
  'use strict';
  const day = 86400000;
  const weekdays = ['SU','MO','TU','WE','TH','FR','SA'];
  const windowsZones = {
    'W. Europe Standard Time':'Europe/Berlin', 'Central Europe Standard Time':'Europe/Budapest',
    'Romance Standard Time':'Europe/Paris', 'GMT Standard Time':'Europe/London',
    'Eastern Standard Time':'America/New_York', 'Central Standard Time':'America/Chicago',
    'Mountain Standard Time':'America/Denver', 'Pacific Standard Time':'America/Los_Angeles',
    'India Standard Time':'Asia/Kolkata', 'Tokyo Standard Time':'Asia/Tokyo',
    'China Standard Time':'Asia/Shanghai', 'AUS Eastern Standard Time':'Australia/Sydney'
  };

  function* events(text) {
    let event, nested = 0;
    for (const line of text.replace(/\r?\n[ \t]/g, '').split(/\r\n?|\n/)) {
      if (/^BEGIN:VEVENT$/i.test(line)) {
        event = Object.create(null);
        nested = 0;
      } else if (event && /^END:VEVENT$/i.test(line)) {
        yield event;
        event = null;
      } else if (event && /^BEGIN:/i.test(line)) nested++;
      else if (event && /^END:/i.test(line)) nested--;
      else if (event && !nested) {
        const match = /^(DTSTART|DTEND|DURATION|STATUS|TRANSP|UID|RRULE|EXDATE|RDATE|RECURRENCE-ID|SEQUENCE|X-MICROSOFT-CDO-BUSYSTATUS)((?:;(?:"[^"]*"|[^":;])*)*):(.+)$/i.exec(line);
        if (!match) continue;
        const key = match[1].toUpperCase();
        const tz = /;TZID=(?:"([^"]+)"|([^;]+))/i.exec(match[2]);
        const field = { value: match[3].trim(), zone: tz?.[1] || tz?.[2] };
        if (key === 'RDATE' || key === 'EXDATE') (event[key] ||= []).push(field);
        else event[key] = field;
      }
    }
  }

  // Keep the civil time in UTC fields while expanding recurrences, then apply
  // the offset on each occurrence's date so weekly meetings survive DST.
  function civil(field, fallback) {
    const m = /^(\d{4})(\d\d)(\d\d)T(\d\d)(\d\d)(\d\d)?(Z?)$/i.exec(field?.value);
    if (!m) return null;
    const time = Date.UTC(+m[1], m[2]-1, +m[3], +m[4], +m[5], +(m[6] || 0));
    if (new Date(time).getUTCDate() !== +m[3] || m[2]<1 || m[2]>12 || m[5]>59 || m[6]>59) return null;
    return { time, zone: m[7] ? 'UTC' : field.zone || fallback };
  }

  function clock() {
    const formatters = new Map();
    return function instant({time, zone}) {
      if (zone === 'UTC') return time;
      if (!zone) {
        const d = new Date(time);
        return new Date(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate(),
          d.getUTCHours(), d.getUTCMinutes(), d.getUTCSeconds()).getTime();
      }
      const id = Object.hasOwn(windowsZones, zone) ? windowsZones[zone] : zone;
      if (!formatters.has(id)) {
        if (formatters.size >= 128) throw new RangeError('Too many calendar time zones');
        try {
          formatters.set(id, new Intl.DateTimeFormat('en-GB', {timeZone:id,
            year:'numeric', month:'numeric', day:'numeric', hour:'numeric',
            minute:'numeric', second:'numeric', hourCycle:'h23'}));
        } catch { formatters.set(id, null); }
      }
      const fmt = formatters.get(id);
      if (!fmt) return NaN; // Unknown custom TZID
      let guess = time;
      for (let i=0; i<3; i++) {
        const p = {};
        for (const {type,value} of fmt.formatToParts(guess)) p[type] = Number(value);
        const delta = time - Date.UTC(p.year,p.month-1,p.day,p.hour,p.minute,p.second);
        if (!delta) break;
        guess += delta;
      }
      return guess;
    };
  }

  function length(event, start, instant) {
    const end = civil(event.DTEND, start.zone);
    if (end) return instant(end) - instant(start);
    const d = /^P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$/i.exec(event.DURATION?.value);
    if (!d) return 0;
    const [weeks,days,hours,minutes,seconds] = d.slice(1).map(v => Number(v || 0));
    return (7*weeks+days)*day + ((hours*60+minutes)*60+seconds)*1000;
  }

  function* recurrence(value, start, year, instant, budget) {
    yield start.time;
    if (!value) return;
    const rule = Object.fromEntries(value.toUpperCase().split(';').map(pair => pair.split('=')));
    if (!['DAILY','WEEKLY','MONTHLY','YEARLY'].includes(rule.FREQ)) return;
    if (Object.keys(rule).some(k => !['FREQ','COUNT','INTERVAL','UNTIL','BYDAY','BYMONTHDAY','BYMONTH','WKST','BYSETPOS'].includes(k))) return;
    const interval = Number(rule.INTERVAL || 1);
    const count = Number(rule.COUNT || Infinity);
    const until = civil({value:rule.UNTIL},start.zone);
    const limit = until ? instant(until) : Infinity;
    const lastDate = until ? limit + 2*day : civil({value:rule.UNTIL+'T235959'})?.time ?? Infinity;
    if (lastDate<Date.UTC(year,0,1)-2*day || !Number.isInteger(interval) || interval<1) return;
    const first = new Date(start.time);
    const offset = (first.getUTCDay()-weekdays.indexOf(rule.WKST || 'MO')+7)%7;
    const months = rule.BYMONTH?.split(',').map(Number);
    const monthDays = rule.BYMONTHDAY?.split(',').map(Number);
    const days = rule.BYDAY?.split(',');
    const positions = rule.BYSETPOS?.split(',').map(Number);
    if (positions && !['MONTHLY'].includes(rule.FREQ)) return;
    const min = Date.UTC(year,0,1)-2*day;
    const max = Math.min(lastDate,Date.UTC(year+1,0,1)+2*day);
    let seen = 1;
    const initial = rule.COUNT ? 1 : Math.max(1,Math.floor((min-start.time)/day));
    for (let n=initial; seen<count && start.time+n*day<=max; n++) {
      if (--budget.days < 0) throw new RangeError('Calendar recurrence limit reached');
      const time = start.time+n*day;
      const date = new Date(time);
      const y = date.getUTCFullYear(), m = date.getUTCMonth(), d = date.getUTCDate();
      const years = y-first.getUTCFullYear();
      if (months && !months.includes(m+1)) continue;
      if (rule.FREQ==='DAILY' && n%interval) continue;
      if (rule.FREQ==='WEEKLY' && (Math.floor((n+offset)/7)%interval || (!days && n%7))) continue;
      if (rule.FREQ==='MONTHLY' && (years*12+m-first.getUTCMonth())%interval) continue;
      if (rule.FREQ==='YEARLY' && (years%interval || (!months && m!==first.getUTCMonth()))) continue;
      if (['MONTHLY','YEARLY'].includes(rule.FREQ) && !days && !monthDays && d!==first.getUTCDate()) continue;
      const size = new Date(Date.UTC(y,m+1,0)).getUTCDate();
      function matches(i) {
        if (monthDays && !(monthDays.includes(i) || monthDays.includes(i-size-1))) return false;
        const wd = weekdays[(date.getUTCDay()+i-d+35)%7];
        return !days || days.includes(wd) || days.includes(Math.ceil(i/7)+wd) || days.includes(-Math.ceil((size-i+1)/7)+wd);
      }
      if (!matches(d)) continue;
      if (positions) {
        const set = Array.from({length:size}, (_,i)=>i+1).filter(matches);
        if (!positions.some(pos => set.at(pos>0 ? pos-1 : pos)===d)) continue;
      }
      if (until && instant({time,zone:start.zone})>limit) break;
      seen++;
      if (time>=min) yield time;
    }
  }

  globalThis.parseCalendar = function parseCalendar(text, year=2026) {
    if (/^METHOD:CANCEL\s*$/im.test(text)) return [];
    const instant = clock();
    const groups = new Map(), result = [];
    const budget = {days:3000000};
    for (const e of events(text)) {
      const uid = e.UID?.value || Symbol();
      if (!groups.has(uid)) groups.set(uid,new Map());
      const group = groups.get(uid);
      const key = e['RECURRENCE-ID']?.value || '';
      const previous = group.get(key);
      if (!previous || +(e.SEQUENCE?.value || 0)>=+(previous.SEQUENCE?.value || 0)) group.set(key,e);
    }
    for (const group of groups.values()) {
      const master = group.get('');
      if (master?.STATUS?.value.toUpperCase()==='CANCELLED') continue;
      const excluded = new Set();
      for (const [id,e] of group) {
        if (!id) continue;
        const original = civil(e['RECURRENCE-ID'],master?.DTSTART?.zone);
        if (original) excluded.add(instant(original));
      }
      for (const [id,e] of group) {
        if (e.STATUS?.value.toUpperCase()==='CANCELLED' || e.TRANSP?.value.toUpperCase()==='TRANSPARENT'
          || e['X-MICROSOFT-CDO-BUSYSTATUS']?.value.toUpperCase()==='FREE') continue;
        const start = civil(e.DTSTART);
        if (!start) continue;
        const duration = length(e,start,instant);
        if (!(duration>0 && Number.isFinite(duration))) continue;
        const times = new Set();
        for (const [fields,target] of [[e.EXDATE,excluded],[e.RDATE,times]]) {
          for (const field of fields || []) {
            for (const value of field.value.split(',')) {
              const point = civil({value,zone:field.zone},start.zone);
              if (point) target.add(instant(point));
            }
          }
        }
        for (const time of recurrence(e.RRULE?.value,start,year,instant,budget))
          times.add(instant({time,zone:start.zone}));
        for (const t of times) {
          if (!id && excluded.has(t)) continue;
          const date = new Date(t);
          if (date.getFullYear()===year) result.push({start:date,minutes:duration/60000});
        }
      }
    }
    return result.sort((a,b)=>a.start-b.start);
  };
})();
