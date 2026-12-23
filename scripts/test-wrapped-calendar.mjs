import assert from 'node:assert/strict';
import test from 'node:test';
import '../docs/wrapped/calendar.js';

const parse = (...entries) => globalThis.parseCalendar(['BEGIN:VCALENDAR',
  ...entries.map(body=>'BEGIN:VEVENT\n'+body+'\nEND:VEVENT'), 'END:VCALENDAR'].join('\n').replaceAll('\n','\r\n'));
const iso = data => data.map(r => [r.start.toISOString(), r.minutes]);

test('recurrences use civil time across DST; remove cancelled and moved dates', () => {
  const events = parse(`UID:test
DTSTART;TZID="Europe/Rome":20260323T090000
DTEND;TZID=Europe/Rome:20260323T093000
RRULE:FREQ=WEEKLY;COUNT=6;BYDAY=MO,
 WE
EXDATE;TZID=Europe/Rome:20260325T090000
RDATE:20260410T070000Z,20260410T070000Z`,
  `UID:test
RECURRENCE-ID:20260401T070000Z
DTSTART:20260401T110000Z
DURATION:PT1H15M`,
  `UID:test
RECURRENCE-ID;TZID=Europe/Rome:20260406T090000
STATUS:CANCELLED`);
  assert.deepEqual(iso(events), [
    ['2026-03-23T08:00:00.000Z',30],
    ['2026-03-30T07:00:00.000Z',30],
    ['2026-04-01T11:00:00.000Z',75],
    ['2026-04-08T07:00:00.000Z',30],
    ['2026-04-10T07:00:00.000Z',30]
  ]);
});

test('filter free, invalid, all-day and outdated events, nested alarm, duplicate UID', () => {
  const one = 'DTSTART:20260723T130000Z\nDURATION:PT15M';
  const events = parse(one+'\nSTATUS:CANCELLED', one+'\nTRANSP:TRANSPARENT',
    'DTSTART;VALUE=DATE:20260101\nDURATION:P1D', 'DTSTART:20260230T090000Z\nDURATION:PT30M',
    'DTSTART:20251110T100000Z\nDURATION:PT30M', one+'\nUID:1\nSEQUENCE:2\nBEGIN:VALARM\nDURATION:PT5M\nEND:VALARM',
    one+'\nUID:1\nSEQUENCE:1\nSTATUS:CANCELLED');
  assert.deepEqual(iso(events),[['2026-07-23T13:00:00.000Z',15]]);
  assert.deepEqual(parseCalendar('not a calendar'), []);
});

test('monthly last weekday, inclusive UNTIL, negative day of month and floating time', () => {
  const local = parse('DTSTART:20260130T090000\nDURATION:PT1H\nRRULE:FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;UNTIL=20260331T090000');
  assert.deepEqual(local.map(r=>[r.start.getDate(),r.start.getHours()]), [[30,9],[27,9],[31,9]]);
  const last = parse('DTSTART:20260131T090000\nDURATION:PT1H\nRRULE:FREQ=MONTHLY;BYMONTHDAY=-1;COUNT=3');
  assert.deepEqual(last.map(r=>r.start.getDate()), [31,28,31]);
});

test('series starting before the year and Windows timezone', () => {
  const past = parse('DTSTART;TZID=Eastern Standard Time:20251222T090000\nDURATION:PT1H\nRRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=3');
  assert.deepEqual(iso(past), [['2026-01-05T14:00:00.000Z',60],['2026-01-19T14:00:00.000Z',60]]);
});

test('cancel calendar, daily intervals and ordinal weekdays', () => {
  const invite = 'DTSTART:20260601T090000\nDURATION:PT1H';
  assert.deepEqual(parseCalendar('BEGIN:VCALENDAR\nMETHOD:CANCEL\nBEGIN:VEVENT\n'+invite+'\nEND:VEVENT\nEND:VCALENDAR'), []);
  assert.deepEqual(parse(invite+'\nRRULE:FREQ=DAILY;INTERVAL=2;UNTIL=20260605').map(r=>r.start.getDate()), [1,3,5]);
  assert.deepEqual(parse(invite+'\nRRULE:FREQ=MONTHLY;BYDAY=1MO;COUNT=3').map(r=>r.start.getDate()), [1,6,3]);
});
