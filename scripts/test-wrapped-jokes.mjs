import test from 'node:test';
import assert from 'node:assert/strict';
import '../docs/wrapped/story.js';

const cards = (seconds, longest) => wrappedJokes({hours:seconds/3600, longest:longest/60, count:192});
test('full plays only, longest event for music and total for film and naps', () => {
  const values = cards(406800, 9540);
  assert.deepEqual(values.filter(x => x.number).map(x => [x.art,x.number]),
    [['movie',67],['nap',339],['song',26]]);
  assert.equal(cards(6059,355).some(x=>x.art==='movie'),false);
  assert.equal(cards(6060,355)[0].number,1);
  assert.deepEqual(cards(1199,354).map(x=>x.art), ['speed','horror','award']);
  assert.deepEqual(cards(1200,355).filter(x=>x.number).map(x=>x.number),[1,1]);
});
