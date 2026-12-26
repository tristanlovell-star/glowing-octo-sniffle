import test from 'node:test';
import assert from 'node:assert/strict';
import { CARS } from '../server/cars.js';
import { QUESTIONS, defaultAnswers, cleanAnswers } from '../server/questions.js';
import { buildShortlist, scoreCar, priceForYear, chargingVerdict } from '../server/scoring.js';
import { linksFor } from '../server/links.js';

const NOW = 2026;
const PORTS = ['front-centre', 'front-left', 'front-right', 'rear-left', 'rear-right'];

test('every car has the fields the app relies on', () => {
  const ids = new Set();
  for (const c of CARS) {
    assert.ok(!ids.has(c.id), `duplicate id ${c.id}`);
    ids.add(c.id);
    assert.ok(c.from >= 2015 && (c.to === null || c.to >= c.from), c.id);
    assert.ok(c.price[0] < c.price[1], c.id);
    assert.ok(c.lengthMm > 3500 && c.lengthMm < 5200 && c.widthMm > 1600 && c.widthMm < 2000, c.id);
    assert.ok(c.rearRoom >= 1 && c.rearRoom <= 5, c.id);
    assert.ok(c.yearNotes.length && c.vsNew && c.search.carsalesSlug && c.search.redbookModel, c.id);
    if (c.powertrain === 'ev') {
      assert.ok(PORTS.includes(c.port.side), c.id);
      assert.ok(c.rangeKm[0] <= c.rangeKm[1], c.id);
    }
  }
});

test('answers are cleaned to known values', () => {
  const a = cleanAnswers({ budget: 9e9, size: 'huge', postcode: 'abc', weeklyKm: '375', extra: 1 });
  assert.equal(a.budget, 80000);
  assert.equal(a.size, 'bit');
  assert.equal(a.postcode, '3000');
  assert.equal(a.weeklyKm, 375);
  assert.equal(a.extra, undefined);
  assert.equal(Object.keys(a).length, QUESTIONS.length);
});

test('prices rise with model year', () => {
  const car = CARS.find((c) => c.id === 'kona-ev-1');
  assert.ok(priceForYear(car, 2019, NOW).low < priceForYear(car, 2023, NOW).low);
});

test('a firm budget rules out cars that start above it', () => {
  const a = { ...defaultAnswers(), budget: 20000, maxAge: 2 };
  const sl = buildShortlist(a, NOW);
  for (const r of [...sl.top, ...sl.others, ...sl.hybrids]) assert.ok(r.priceRange.low <= 20000, r.car.id);
});

test('the age limit sets the years to search', () => {
  const a = { ...defaultAnswers(), budget: 60000, maxAge: 2 };
  for (const r of buildShortlist(a, NOW).top) assert.ok(r.yearFrom >= NOW - 2, r.car.id);
  const old = scoreCar(CARS.find((c) => c.id === 'ioniq-electric'), a, NOW);
  assert.match(old.excluded, /older than you want/);
});

test('kerb-side ports beat traffic-side ports when parking on the left', () => {
  const a = { ...defaultAnswers(), budget: 60000, maxAge: 99, size: 'any', parkTight: 'normal' };
  const mg4 = scoreCar(CARS.find((c) => c.id === 'mg4'), a, NOW);
  const born = scoreCar(CARS.find((c) => c.id === 'cupra-born'), a, NOW);
  assert.ok(mg4.pros.some((p) => p.includes('Charge port suits')));
  assert.ok(born.cons.some((p) => p.includes('wrong side')));
});

test('big cars are ruled out when she wants Kona size', () => {
  const a = { ...defaultAnswers(), budget: 60000, size: 'same' };
  const y = scoreCar(CARS.find((c) => c.id === 'tesla-modely'), a, NOW);
  assert.match(y.excluded, /longer than you want/);
});

test('hybrids appear when charging looks hard, even if she asked for electric only', () => {
  const a = { ...defaultAnswers(), powertrain: 'ev', charging: 'public', publicNearby: 'none' };
  assert.equal(chargingVerdict(a).level, 'hard');
  assert.ok(buildShortlist(a, NOW).hybrids.length > 0);
  assert.equal(buildShortlist({ ...a, publicNearby: 'walk' }, NOW).hybrids.length, 0);
});

test('search links carry the model, price and state', () => {
  const a = defaultAnswers();
  const r = buildShortlist(a, NOW).top[0];
  const l = linksFor(r, a);
  assert.ok(l.carsales.startsWith(`https://www.carsales.com.au/cars/`) && l.carsales.includes(r.car.search.carsalesSlug));
  assert.ok(l.carsales.includes('victoria-state') && l.carsales.endsWith('under-35000/'));
  assert.ok(new URL(l.marketplace).searchParams.get('maxPrice') === '35000');
  for (const u of [l.carsales, l.marketplace, l.redbook, l.dealers, l.testDriveMap]) assert.doesNotThrow(() => new URL(u));
});
