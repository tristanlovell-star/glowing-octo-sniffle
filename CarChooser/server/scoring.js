// Turns her answers into a ranked shortlist. Pure functions, no I/O, so the
// same answers always give the same result and every line can be explained.

import { CARS } from './cars.js';

const clamp = (x, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, x));
const round = (n, to) => Math.round(n / to) * to;

const SIZE_LIMIT = { same: 4300, bit: 4500, any: Infinity };
const KONA_LENGTH = 4205;

// How well each port position suits each way of parking (0-1).
const PORT_FIT = {
  left: { 'rear-left': 1, 'front-left': 1, 'front-centre': 0.85, 'front-right': 0.3, 'rear-right': 0.25 },
  either: { 'front-centre': 1, 'rear-left': 0.7, 'front-left': 0.7, 'front-right': 0.7, 'rear-right': 0.7 },
  nose: { 'front-centre': 1, 'front-left': 1, 'front-right': 1, 'rear-left': 0.65, 'rear-right': 0.65 },
};

// Is living with an electric car realistic, given how she can charge?
export function chargingVerdict(a) {
  if (a.charging === 'elsewhere') {
    return { level: 'good', text: 'You have a regular place to charge, so an electric car should be easy to live with.' };
  }
  if (a.charging === 'home-kerb') {
    return { level: 'good', text: 'If your council allows kerbside charging from home, an electric car should be easy to live with. Confirm the council rules before you buy.' };
  }
  switch (a.publicNearby) {
    case 'walk':
      return { level: 'ok', text: 'A public charger within walking distance makes an electric car workable: plug in, walk home, collect it later.' };
    case 'drive':
      return { level: 'ok', text: 'Charging while you shop is workable, as long as you are there long enough or the charger is a fast one.' };
    case 'none':
      return { level: 'hard', text: 'With no charger at home and none nearby, an electric car would mean regular special trips to charge. A hybrid is likely to suit you better for now.' };
    default:
      return { level: 'unknown', text: 'Check the charger map for your street before settling on electric. It is the one thing that makes or breaks owning one without a driveway.' };
  }
}

// Indicative asking price for one model year: the low end of the range for
// the oldest year, rising to the high end for the newest.
export function priceForYear(car, year, now) {
  const last = car.to ?? now;
  const span = Math.max(1, last - car.from);
  const t = clamp((year - car.from) / span);
  const mid = car.price[0] + (car.price[1] - car.price[0]) * t;
  return { low: round(mid * 0.9, 500), high: round(mid * 1.1, 500) };
}

// Rough days between charges: 85% of the official range in real driving,
// using 70% of the battery between top-ups.
export function daysBetweenCharges(rangeKm, weeklyKm) {
  return Math.round((rangeKm * 0.85 * 0.7) / (weeklyKm / 7));
}

export function scoreCar(car, a, now = new Date().getFullYear()) {
  const pros = [];
  const cons = [];
  const budgetMax = a.budget * (a.budgetFlex === 'stretch' ? 1.1 : 1);

  // Years that are young enough and cheap enough.
  const last = car.to ?? now;
  const first = Math.max(car.from, now - a.maxAge);
  if (first > last) {
    return { car, excluded: `Last sold in ${last}, which is older than you want.` };
  }
  const years = [];
  for (let y = first; y <= last; y++) {
    if (priceForYear(car, y, now).low <= budgetMax) years.push(y);
  }
  if (!years.length) {
    const cheapest = priceForYear(car, first, now).low;
    return { car, excluded: `Starts around $${cheapest.toLocaleString('en-AU')} for the years you want, which is over budget.` };
  }
  const yearFrom = years[0];
  const yearTo = years[years.length - 1];
  const priceRange = { low: priceForYear(car, yearFrom, now).low, high: Math.min(priceForYear(car, yearTo, now).high, round(budgetMax, 500)) };
  const headroom = (budgetMax - priceRange.low) / budgetMax;
  const value = clamp(headroom / 0.3);
  if (headroom > 0.2) pros.push('Comfortably inside your budget.');
  else if (headroom < 0.05) cons.push('Right at the top of your budget, so there will be few to choose from.');
  if (yearTo < last) cons.push(`Only ${yearFrom === yearTo ? yearTo : `${yearFrom}–${yearTo}`} cars fit the budget; newer ones cost more.`);

  // Size.
  const limit = SIZE_LIMIT[a.size];
  if (car.lengthMm > limit + 250) {
    return { car, excluded: `At ${(car.lengthMm / 1000).toFixed(2)} m it is a lot longer than you want.` };
  }
  let size = car.lengthMm <= limit ? 1 - 0.2 * clamp((car.lengthMm - 4150) / 600) : 0.6 * (1 - (car.lengthMm - limit) / 250);
  const diffCm = Math.round((car.lengthMm - KONA_LENGTH) / 10);
  const sizeText = Math.abs(diffCm) <= 3 ? 'About the same length as your old Kona.'
    : diffCm > 0 ? `${diffCm} cm longer than your old Kona.` : `${-diffCm} cm shorter than your old Kona.`;
  if (car.lengthMm <= limit) { if (diffCm <= 10) pros.push(sizeText); }
  else cons.push(`${sizeText} That is over the size you asked for.`);
  if (a.parkTight === 'tight' && car.widthMm > 1830) {
    size -= 0.3 * clamp((car.widthMm - 1830) / 90);
    cons.push(`Wide for a tight street (${(car.widthMm / 1000).toFixed(2)} m across the body).`);
  }
  size = clamp(size);

  // Children and boot.
  const needRoom = { both: 4, one: 3, none: 2 }[a.rearFacing];
  const needBoot = { big: 380, compact: 300, none: 0 }[a.pram];
  const roomScore = car.rearRoom >= needRoom ? 1 : clamp(1 - (needRoom - car.rearRoom) * 0.35);
  const bootScore = car.bootL >= needBoot ? 1 : clamp(1 - (needBoot - car.bootL) / 150);
  const family = 0.6 * roomScore + 0.4 * bootScore;
  if (car.rearRoom >= 4) pros.push('Roomy back seat for two child seats.');
  else if (car.rearRoom < needRoom) cons.push(needRoom >= 3 ? 'Back seat is tight for rear-facing child seats. Try yours in it first.' : 'Back seat is tight. Try your child seats in it first.');
  if (needBoot && car.bootL < needBoot) cons.push(`Boot is small for ${a.pram === 'big' ? 'a full-size pram' : 'a stroller plus shopping'} (${car.bootL} L).`);
  else if (needBoot && car.bootL >= needBoot + 40) pros.push(`Good boot (${car.bootL} L).`);

  let score;
  let charge = null;
  if (car.powertrain === 'ev') {
    // Charge port against how she parks.
    const port = PORT_FIT[a.parking][car.port.side] ?? 0.5;
    if (port >= 0.85) pros.push(`Charge port suits how you park: ${car.port.note}`);
    else if (port < 0.5) cons.push(`Charge port is on the wrong side for how you park: ${car.port.note}`);

    // Range against her week.
    const days = car.rangeKm.map((r) => daysBetweenCharges(r, a.weeklyKm));
    const midDays = (days[0] + days[1]) / 2;
    const wantDays = a.charging === 'public' ? 10 : 5;
    let range = clamp(midDays / wantDays);
    const midRange = (car.rangeKm[0] + car.rangeKm[1]) / 2;
    if (a.trips === 'often' && midRange < 400) { range = clamp(range - 0.25); cons.push('Range is modest for regular long trips.'); }
    if (a.trips !== 'rarely' && car.dc === 'CHAdeMO') { range = clamp(range - 0.3); }
    if (days[0] < 5 && a.charging === 'public') cons.push('The smaller battery would need a public charge more than once a week.');
    else if (days[0] >= 10) pros.push('Goes well over a week between charges on your driving.');
    charge = {
      days,
      text: days[0] === days[1] ? `About ${days[0]} days between charges` : `About ${days[0]} to ${days[1]} days between charges, depending on the battery`,
    };
    score = 0.25 * family + 0.2 * size + 0.15 * port + 0.2 * range + 0.2 * value;
    // An outdated fast-charge plug matters most when public chargers are all she has.
    if (car.dc === 'CHAdeMO' && a.charging === 'public') score -= 0.1;
  } else {
    pros.push('No charging to organise.');
    score = 0.35 * family + 0.3 * size + 0.35 * value;
  }

  return {
    car,
    score: Math.round(score * 100),
    yearFrom, yearTo, priceRange,
    sizeText, charge,
    pros, cons: [...cons, ...car.watch],
  };
}

export function buildShortlist(a, now = new Date().getFullYear()) {
  const results = CARS.map((c) => scoreCar(c, a, now));
  const ranked = (kind) => results.filter((r) => !r.excluded && r.car.powertrain === kind).sort((x, y) => y.score - x.score);
  const verdict = chargingVerdict(a);
  const evs = ranked('ev');
  const hybrids = ranked('hybrid');
  const showHybrids = a.powertrain !== 'ev' || verdict.level === 'hard';
  return {
    verdict,
    showHybrids,
    top: evs.slice(0, 5),
    others: evs.slice(5),
    hybrids: showHybrids ? hybrids.slice(0, 3) : [],
    excluded: results.filter((r) => r.excluded && (r.car.powertrain === 'ev' || showHybrids)),
  };
}
