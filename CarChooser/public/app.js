// Car Chooser front end: a small single-page app with no build step.

const root = document.getElementById('app');
let S = null;                 // latest state from the server
const pending = new Map();    // AI requests in flight: key -> true | error text
let wizardAt = 0;

// ---------- helpers ----------

function h(tag, attrs = {}, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === false || v == null) continue;
    if (k === 'class') el.className = v;
    else if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k in el && k !== 'list') el[k] = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  for (const kid of kids.flat(Infinity)) {
    if (kid === false || kid == null) continue;
    el.append(kid.nodeType ? kid : document.createTextNode(String(kid)));
  }
  return el;
}

const money = (n) => `$${Number(n).toLocaleString('en-AU')}`;
const metres = (mm) => `${(mm / 1000).toFixed(2)} m`;
const yearsText = (r) => (r.yearFrom === r.yearTo ? `${r.yearFrom}` : `${r.yearFrom}–${r.yearTo}`);
const carName = (c) => (c.model.startsWith(c.make) ? c.model : `${c.make} ${c.model}`);
const ext = (label, url, cls = 'btn secondary') => h('a', { class: cls, href: url, target: '_blank', rel: 'noopener noreferrer' }, label);

async function api(method, url, body) {
  const res = await fetch(url, {
    method,
    headers: body ? { 'Content-Type': 'application/json' } : undefined,
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = await res.json().catch(() => ({}));
  if (res.status === 401 && url !== '/api/login') { S = null; renderLogin(); throw new Error('Please log in.'); }
  if (!res.ok) throw new Error(data.error || 'Something went wrong. Please try again.');
  return data;
}

// Markdown from the AI, rendered as text nodes only (no HTML passes through).
function markdown(src) {
  const out = h('div', { class: 'answer' });
  const inline = (text, into) => {
    const re = /\*\*(.+?)\*\*|\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)|(https?:\/\/[^\s)]+[^\s).,;:])/g;
    let last = 0, m;
    while ((m = re.exec(text))) {
      if (m.index > last) into.append(text.slice(last, m.index));
      if (m[1]) into.append(h('strong', {}, m[1]));
      else if (m[2]) into.append(ext(m[2], m[3], ''));
      else into.append(ext(new URL(m[4]).hostname.replace(/^www\./, ''), m[4], ''));
      last = re.lastIndex;
    }
    if (last < text.length) into.append(text.slice(last));
    return into;
  };
  let list = null;
  for (const raw of src.split('\n')) {
    const line = raw.trim();
    if (!line || /^-{3,}$/.test(line)) { list = null; continue; }
    const head = line.match(/^#{1,6}\s+(.*)$/);
    const bullet = line.match(/^[-*•]\s+(.*)$/);
    const num = line.match(/^\d+[.)]\s+(.*)$/);
    if (head) { list = null; out.append(inline(head[1].replace(/\*\*/g, ''), h('h4'))); }
    else if (bullet || num) {
      const tag = bullet ? 'ul' : 'ol';
      if (!list || list.tagName.toLowerCase() !== tag) { list = h(tag); out.append(list); }
      list.append(inline((bullet || num)[1], h('li')));
    } else { list = null; out.append(inline(line, h('p'))); }
  }
  return out;
}

function aiAnswer(result) {
  const box = markdown(result.text);
  if (result.sources?.length) {
    box.append(h('details', {}, h('summary', { class: 'small' }, `Sources (${result.sources.length})`),
      h('ul', { class: 'small' }, result.sources.map((s) => h('li', {}, ext(s.title, s.url, ''))))));
  }
  box.append(h('p', { class: 'muted small' }, `Written by AI on ${new Date(result.at).toLocaleDateString('en-AU', { day: 'numeric', month: 'short' })}. Check anything important before relying on it.`));
  return box;
}

// Start an AI job, then check back until it finishes.
async function runAi(kind, body, key) {
  pending.set(key, true);
  render();
  try {
    const { jobId } = await api('POST', `/api/ai/${kind}`, body);
    for (;;) {
      await new Promise((r) => setTimeout(r, 2500));
      const job = await api('GET', `/api/jobs/${jobId}`);
      if (job.status === 'done') { S = job.state; pending.delete(key); break; }
      if (job.status === 'error') throw new Error(job.error);
    }
  } catch (err) {
    pending.set(key, err.message);
  }
  render();
}

// One AI feature: a button, a spinner while it runs, then the saved answer.
function aiSection({ key, saved, label, again, waitText, start }) {
  const state = pending.get(key);
  if (state === true) return h('div', { class: 'working' }, h('div', { class: 'spinner' }), waitText);
  const bits = [];
  if (typeof state === 'string') bits.push(h('p', { class: 'error' }, state));
  if (saved) bits.push(aiAnswer(saved));
  if (S.aiEnabled) {
    bits.push(h('button', { class: saved ? 'btn quiet' : 'btn', onclick: start }, saved ? again : label));
  }
  return h('div', {}, bits);
}

const aiKeyFor = (kind, carId) => Object.keys(S.ai).filter((k) => k.startsWith(`${kind}:${carId}:`)).pop();

// ---------- login ----------

function renderLogin(message = '') {
  const input = h('input', { type: 'password', id: 'passcode', autocomplete: 'current-password', required: true });
  const error = h('p', { class: 'error', role: 'alert' }, message);
  const form = h('form', {
    onsubmit: async (e) => {
      e.preventDefault();
      error.textContent = '';
      try {
        await api('POST', '/api/login', { passcode: input.value });
        await boot();
      } catch (err) { error.textContent = err.message; input.select(); }
    },
  }, h('label', { for: 'passcode' }, 'Passcode'), input, error, h('button', { class: 'btn block', type: 'submit' }, 'Log in'));
  root.replaceChildren(h('main', { class: 'login' },
    h('img', { src: '/icon.svg', alt: '' }),
    h('h1', {}, 'Car Chooser'),
    h('p', { class: 'muted' }, 'A few questions, a shortlist, and help finding the right one.'),
    form));
  input.focus();
}

// ---------- question steps ----------

async function saveAnswer(id, value, extra = {}) {
  S.answers[id] = value;
  S = await api('PUT', '/api/answers', { answers: { [id]: value }, ...extra });
}

function questionBody(q, onPick) {
  const current = S.answers[q.id];
  if (q.type === 'choice') {
    return q.options.map((o) => h('button', {
      class: 'option', type: 'button', 'aria-pressed': String(o.value === current),
      onclick: () => onPick(o.value),
    }, h('strong', {}, o.label), o.hint && h('span', {}, o.hint)));
  }
  if (q.type === 'money') {
    const show = h('output', {}, money(current));
    const slider = h('input', {
      type: 'range', min: q.min, max: q.max, step: q.step, value: current, 'aria-label': q.title,
      oninput: () => { show.textContent = money(slider.value); },
    });
    return [h('div', { class: 'money' }, show), slider,
      h('div', { class: 'row muted small' }, h('span', {}, money(q.min)), h('span', {}, money(q.max))),
      h('button', { class: 'btn block', type: 'button', onclick: () => onPick(Number(slider.value)) }, 'Next')];
  }
  const error = h('p', { class: 'error', role: 'alert' });
  const field = q.type === 'longtext'
    ? h('textarea', { 'aria-label': q.title, value: current || '', maxLength: 1000 })
    : h('input', { type: 'text', inputMode: 'numeric', 'aria-label': q.title, value: current || '', placeholder: q.placeholder || '' });
  return [h('form', {
    onsubmit: (e) => {
      e.preventDefault();
      const v = field.value.trim();
      if (q.pattern && !new RegExp(q.pattern).test(v)) { error.textContent = 'Enter a four-digit postcode.'; return; }
      onPick(v);
    },
  }, field, error, h('button', { class: 'btn block', type: 'submit' }, 'Next'))];
}

function questionIntro(q) {
  return [h('h1', {}, q.title), q.help && h('p', { class: 'muted' }, q.help), q.link && h('p', {}, ext(q.link.label, q.link.url, ''))];
}

function renderWizard() {
  const qs = S.questions;
  const q = qs[wizardAt];
  const lastStep = wizardAt === qs.length - 1;
  const next = async (value) => {
    await saveAnswer(q.id, value, lastStep ? { finished: true } : {});
    if (lastStep) { location.hash = '#/shortlist'; render(); } else { wizardAt += 1; render(); }
  };
  root.replaceChildren(h('main', {},
    h('div', { class: 'step-top' },
      h('button', { class: 'back', type: 'button', disabled: wizardAt === 0, onclick: () => { wizardAt -= 1; render(); } }, '‹ Back'),
      h('progress', { max: qs.length, value: wizardAt + 1, 'aria-label': 'Progress' }),
      h('span', { class: 'muted small' }, `${wizardAt + 1} of ${qs.length}`)),
    questionIntro(q),
    questionBody(q, next)));
  window.scrollTo(0, 0);
}

// ---------- shortlist ----------

const VERDICT_TITLE = { good: 'Electric looks easy for you', ok: 'Electric looks workable', unknown: 'Check charging before you commit', hard: 'Electric would be hard work right now' };

function verdictBanner() {
  const v = S.shortlist.verdict;
  return h('div', { class: `banner ${v.level}` }, h('strong', {}, VERDICT_TITLE[v.level]), h('p', {}, v.text));
}

function carCard(r, rank) {
  const c = r.car;
  const points = [...r.pros.slice(0, 2).map((p) => ['pro', p]), ...r.cons.slice(0, 1).map((p) => ['con', p])];
  return h('button', { class: 'card', type: 'button', onclick: () => { location.hash = `#/car/${c.id}`; } },
    h('div', { class: 'car-head' },
      h('div', {},
        rank && h('div', { class: 'rank' }, rank),
        h('h3', {}, carName(c)),
        h('div', { class: 'muted small' }, `${c.body} · ${yearsText(r)} · about ${money(r.priceRange.low)}–${money(r.priceRange.high)}`)),
      h('div', { class: 'fit' }, r.score, h('small', {}, 'fit'))),
    h('ul', { class: 'points' }, points.map(([cls, text]) => h('li', { class: cls }, text))));
}

function renderShortlist() {
  const sl = S.shortlist;
  const ranks = ['Best fit', 'Second', 'Third', 'Fourth', 'Fifth'];
  return [
    h('h1', {}, 'Your shortlist'),
    h('p', { class: 'muted' }, `Ranked for a budget of ${money(S.answers.budget)}. Tap a car for the detail and where to find one.`),
    verdictBanner(),
    sl.top.length
      ? sl.top.map((r, i) => carCard(r, ranks[i]))
      : h('div', { class: 'card' }, h('p', {}, 'No electric car fits those answers. The usual cause is budget or age: try raising one of them under Answers.')),
    sl.hybrids.length > 0 && [h('h2', {}, 'Hybrids to consider'),
      h('p', { class: 'muted small' }, 'Petrol cars that use little fuel and never need plugging in.'),
      sl.hybrids.map((r) => carCard(r))],
    sl.others.length > 0 && h('details', {}, h('summary', {}, `Other electric cars that fit (${sl.others.length})`), sl.others.map((r) => carCard(r))),
    sl.excluded.length > 0 && h('details', {}, h('summary', {}, `Ruled out (${sl.excluded.length})`),
      h('div', { class: 'card' }, sl.excluded.map((r) => h('div', { class: 'row' },
        h('div', {}, h('strong', {}, `${carName(r.car)} `), h('span', { class: 'muted small' }, `${r.car.from}–${r.car.to ?? 'now'}`),
          h('div', { class: 'muted small' }, r.excluded)))))),
    h('p', { class: 'muted small' }, 'Prices are a rough guide to asking prices, not valuations. Use the RedBook link on each car before making an offer.'),
  ];
}

// ---------- one car ----------

function findResult(id) {
  const sl = S.shortlist;
  return [...sl.top, ...sl.others, ...sl.hybrids].find((r) => r.car.id === id);
}

function portPicture(car) {
  const NS = 'http://www.w3.org/2000/svg';
  const s = (tag, attrs, text) => {
    const el = document.createElementNS(NS, tag);
    for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, v);
    if (text) el.textContent = text;
    return el;
  };
  const at = { 'front-centre': [52, 16], 'front-left': [29, 40], 'front-right': [75, 40], 'rear-left': [29, 112], 'rear-right': [75, 112] }[car.port.side];
  const svg = s('svg', { viewBox: '0 0 96 150', role: 'img', 'aria-label': `Charge port position: ${car.port.side.replace('-', ' ')}` });
  if (S.answers.parking === 'left') {
    svg.append(s('rect', { class: 'kerb', x: 0, y: 0, width: 12, height: 150, rx: 2 }));
    svg.append(s('text', { x: 6, y: 78, 'text-anchor': 'middle', transform: 'rotate(-90 6 78)' }, 'kerb'));
  }
  svg.append(s('rect', { class: 'body', x: 29, y: 16, width: 46, height: 120, rx: 14 }));
  svg.append(s('rect', { class: 'glass', x: 35, y: 44, width: 34, height: 16, rx: 5 }));
  svg.append(s('rect', { class: 'glass', x: 36, y: 104, width: 32, height: 12, rx: 4 }));
  svg.append(s('text', { x: 52, y: 9, 'text-anchor': 'middle' }, 'front'));
  svg.append(s('circle', { class: 'ring', cx: at[0], cy: at[1], r: 9 }));
  svg.append(s('circle', { class: 'dot', cx: at[0], cy: at[1], r: 5 }));
  return svg;
}

function renderCar(id) {
  const r = findResult(id);
  if (!r) return [h('button', { class: 'back', onclick: () => { location.hash = '#/shortlist'; } }, '‹ Shortlist'),
    h('p', {}, 'That car is not on your shortlist with your current answers.')];
  const c = r.car;
  const ev = c.powertrain === 'ev';
  const ai = (kind, opts) => {
    const key = `${kind}:${c.id}`;
    return aiSection({ key, saved: S.ai[aiKeyFor(kind, c.id)], start: () => runAi(kind, { carId: c.id }, key), ...opts });
  };
  return [
    h('button', { class: 'back', onclick: () => { location.hash = '#/shortlist'; } }, '‹ Shortlist'),
    h('div', { class: 'car-head' },
      h('div', {}, h('h1', {}, carName(c)), h('p', { class: 'muted' }, `${c.body} · ${ev ? 'Electric' : 'Petrol hybrid'} · ${c.gen}, sold ${c.from}–${c.to ?? 'now'}`)),
      h('div', { class: 'fit' }, r.score, h('small', {}, 'fit'))),

    h('div', { class: 'card' },
      h('strong', {}, `Look for ${yearsText(r)}, about ${money(r.priceRange.low)}–${money(r.priceRange.high)}`),
      h('ul', { class: 'points' }, r.pros.map((p) => h('li', { class: 'pro' }, p)), r.cons.map((p) => h('li', { class: 'con' }, p)))),

    h('dl', { class: 'facts' },
      h('div', {}, h('dt', {}, 'Length'), h('dd', {}, metres(c.lengthMm)), h('div', { class: 'muted small' }, r.sizeText)),
      h('div', {}, h('dt', {}, 'Width'), h('dd', {}, metres(c.widthMm))),
      h('div', {}, h('dt', {}, 'Boot'), h('dd', {}, `${c.bootL} L`)),
      ev && h('div', {}, h('dt', {}, 'Official range'), h('dd', {}, c.rangeKm[0] === c.rangeKm[1] ? `${c.rangeKm[0]} km` : `${c.rangeKm[0]}–${c.rangeKm[1]} km`)),
      ev && h('div', {}, h('dt', {}, 'On your driving'), h('dd', {}, r.charge.text)),
      h('div', {}, h('dt', {}, ev ? 'Battery warranty from new' : 'Hybrid battery warranty'), h('dd', {}, c.batteryWarranty))),

    ev && [h('h2', {}, 'Charge port'),
      h('div', { class: 'card port' }, portPicture(c), h('div', {}, h('p', {}, c.port.note),
        h('p', { class: 'muted small' }, `Fast-charge plug: ${c.dc}, up to about ${c.dcKw} kW.`)))],

    S.aiEnabled && [h('h2', {}, 'Would it suit you?'),
      ai('summary', { label: 'Give me an honest summary', again: 'Write it again', waitText: 'Thinking it over…' })],

    h('h2', {}, 'Which year to buy'),
    h('div', { class: 'card' }, h('ul', { class: 'points' }, c.yearNotes.map((n) => h('li', { class: 'pro' }, n)))),
    ai('years', { label: 'Write me a year-by-year buying guide', again: 'Rewrite the guide', waitText: 'Researching the model years. This can take a minute or two.' }),

    h('h2', {}, 'Used one versus a new one'),
    h('div', { class: 'card' }, h('p', {}, c.vsNew),
      ext(`Find ${c.make} dealers for a test drive`, r.links.testDriveMap, 'btn secondary block')),

    h('h2', {}, 'Find one for sale'),
    h('p', { class: 'muted small' }, `Each button opens a search already set to: ${r.links.filters}. If a site shows everything, set those filters by hand.`),
    h('div', { class: 'btn-row' },
      ext('carsales', r.links.carsales), ext('Facebook Marketplace', r.links.marketplace),
      ext('Dealers near you', r.links.dealers), ext('RedBook value', r.links.redbook)),
    ai('dealers', { label: 'Search dealer stock for me', again: 'Search again', waitText: 'Searching dealer websites. This can take a couple of minutes.' }),

    h('h2', {}, 'Found one?'),
    h('p', { class: 'muted' }, 'Save the ad and get a second opinion before you call the seller.'),
    h('a', { class: 'btn block', href: `#/found/${c.id}` }, 'Check an ad for this car'),
  ];
}

// ---------- test drives ----------

const CHECKLIST = [
  'Take both child seats and fit them. Sit in the front seat ahead of a rear-facing one.',
  'Take the pram and put it in the boot with the parcel shelf in place.',
  'Find the charge port, open it, and picture your street.',
  'Parallel park it, ideally in a gap like the ones at home.',
  'Lift a child-sized weight into the back seat: check the door opening and roof height.',
  'Drive on a rough road and a freeway. Listen for noise and feel the ride.',
  'Try the reversing camera and sensors.',
  'Use the screen: change the temperature and the radio without looking for long.',
  'Ask what a used or demonstrator one is going for, and what warranty carries over.',
];

function renderTestDrives() {
  const sl = S.shortlist;
  const picks = [...sl.top.slice(0, 3), ...sl.hybrids.slice(0, 1)];
  const done = JSON.parse(localStorage.getItem('cc-checks') || '{}');
  return [
    h('h1', {}, 'Test drives'),
    h('p', { class: 'muted' }, 'Driving a new one at a dealer is free and tells you what a model is like, even if you plan to buy an older one. Here is what to drive and what differs from the used car you would buy.'),
    picks.length ? picks.map((r) => h('div', { class: 'card' },
      h('h3', {}, carName(r.car)),
      h('p', { class: 'muted small' }, `You would buy: ${yearsText(r)} (${r.car.gen}).`),
      h('p', {}, r.car.vsNew),
      h('div', { class: 'btn-row' },
        ext(`${r.car.make} dealers near you`, r.links.testDriveMap),
        h('a', { class: 'btn quiet', href: `#/car/${r.car.id}` }, 'Car details'))))
      : h('div', { class: 'card' }, h('p', {}, 'Nothing on the shortlist yet. Adjust your answers first.')),
    h('h2', {}, 'What to do on every test drive'),
    h('div', { class: 'card' }, CHECKLIST.map((text, i) => h('label', { class: 'check' },
      h('input', { type: 'checkbox', checked: Boolean(done[i]), onchange: (e) => { done[i] = e.target.checked; localStorage.setItem('cc-checks', JSON.stringify(done)); } }),
      h('span', {}, text)))),
  ];
}

// ---------- cars she has found ----------

const STATUS = { new: 'Just saved', contacted: 'Contacted seller', seen: 'Seen it', 'ruled-out': 'Ruled out' };

function renderFound(presetCarId) {
  const sl = S.shortlist;
  const choices = [...sl.top, ...sl.hybrids, ...sl.others];
  const select = h('select', { id: 'f-car' }, h('option', { value: '' }, 'Not sure / something else'),
    choices.map((r) => h('option', { value: r.car.id, selected: r.car.id === presetCarId }, carName(r.car))));
  const url = h('input', { type: 'url', id: 'f-url', placeholder: 'https://', inputMode: 'url' });
  const text = h('textarea', { id: 'f-text', placeholder: 'Copy everything in the ad and paste it here.' });
  const error = h('p', { class: 'error', role: 'alert' });
  const form = h('form', {
    class: 'card',
    onsubmit: async (e) => {
      e.preventDefault();
      error.textContent = '';
      try {
        const { listing, state } = await api('POST', '/api/listings', { carId: select.value, url: url.value, text: text.value });
        S = state;
        location.hash = '#/found';
        if (S.aiEnabled) runAi('listing', { listingId: listing.id }, `listing:${listing.id}`); else render();
      } catch (err) { error.textContent = err.message; }
    },
  },
  h('label', { for: 'f-car' }, 'Which car is it?'), select,
  h('label', { for: 'f-url' }, 'Link to the ad'), url,
  h('label', { for: 'f-text' }, 'What the ad says ', h('span', { class: 'muted' }, '(best for carsales and Facebook, which block outside readers)')), text,
  error, h('button', { class: 'btn block', type: 'submit' }, S.aiEnabled ? 'Save and check it' : 'Save it'));

  return [
    h('h1', {}, 'Cars I have found'),
    h('p', { class: 'muted' }, 'Paste an ad to keep it here and get a second opinion on the price, the warranty left and what to ask.'),
    form,
    S.listings.map((l) => {
      const key = `listing:${l.id}`;
      const patch = async (body) => { S = await api('PATCH', `/api/listings/${l.id}`, body); };
      return h('div', { class: 'card' },
        h('div', { class: 'car-head' }, h('h3', {}, l.title), h('span', { class: 'pill' }, STATUS[l.status])),
        l.url && h('p', { class: 'small' }, ext('Open the ad', l.url, '')),
        aiSection({ key, saved: l.assessment, label: 'Check this ad', again: 'Check it again', waitText: 'Reading the ad and checking prices. This can take a minute or two.', start: () => runAi('listing', { listingId: l.id }, key) }),
        h('label', { for: `s-${l.id}` }, 'Where it is up to'),
        h('select', { id: `s-${l.id}`, onchange: async (e) => { await patch({ status: e.target.value }); render(); } },
          Object.entries(STATUS).map(([v, label]) => h('option', { value: v, selected: v === l.status }, label))),
        h('label', { for: `n-${l.id}` }, 'My notes'),
        h('textarea', { id: `n-${l.id}`, value: l.note, onchange: (e) => patch({ note: e.target.value }) }),
        h('div', { class: 'btn-row' }, h('button', {
          class: 'btn danger', type: 'button',
          onclick: async () => { if (confirm('Remove this car from your list?')) { S = await api('DELETE', `/api/listings/${l.id}`); render(); } },
        }, 'Remove')));
    }),
  ];
}

// ---------- answers ----------

function answerLabel(q) {
  const v = S.answers[q.id];
  if (q.type === 'choice') return q.options.find((o) => o.value === v)?.label ?? '';
  if (q.type === 'money') return money(v);
  return v || '—';
}

function renderAnswers() {
  return [
    h('h1', {}, 'Your answers'),
    h('p', { class: 'muted' }, 'Tap any answer to change it. The shortlist updates straight away.'),
    h('div', { class: 'card' }, S.questions.map((q) => h('button', {
      class: 'row option-row', type: 'button', onclick: () => { location.hash = `#/q/${q.id}`; },
    }, h('span', {}, q.title), h('strong', {}, answerLabel(q))))),
    h('div', { class: 'btn-row' },
      h('button', { class: 'btn quiet', onclick: async () => { await api('POST', '/api/logout'); S = null; renderLogin(); } }, 'Log out'),
      h('button', {
        class: 'btn danger',
        onclick: async () => {
          if (!confirm('Start again? This clears your answers, saved cars and AI answers.')) return;
          S = await api('POST', '/api/reset'); wizardAt = 0; location.hash = ''; render();
        },
      }, 'Start again')),
  ];
}

function renderEditQuestion(id) {
  const q = S.questions.find((x) => x.id === id);
  if (!q) return renderAnswers();
  return [
    h('button', { class: 'back', onclick: () => { location.hash = '#/answers'; } }, '‹ Your answers'),
    questionIntro(q),
    questionBody(q, async (value) => { await saveAnswer(q.id, value); location.hash = '#/answers'; }),
  ];
}

// ---------- shell ----------

const TABS = [
  ['#/shortlist', '★', 'Shortlist'],
  ['#/testdrive', '⚑', 'Test drives'],
  ['#/found', '♥', 'Found cars'],
  ['#/answers', '✎', 'Answers'],
];

function render() {
  if (!S) return;
  if (!S.finished) return renderWizard();
  const [, page = 'shortlist', arg] = location.hash.split('/');
  const view = { shortlist: renderShortlist, car: () => renderCar(arg), testdrive: renderTestDrives, found: () => renderFound(arg), answers: renderAnswers, q: () => renderEditQuestion(arg) }[page] || renderShortlist;
  const tab = { car: 'shortlist', q: 'answers' }[page] || page;
  const y = window.scrollY;
  root.replaceChildren(
    h('main', {}, view()),
    h('nav', { class: 'tabs', 'aria-label': 'Sections' }, TABS.map(([href, icon, label]) =>
      h('a', { href, 'aria-current': href === `#/${tab}` ? 'page' : null }, h('span', { 'aria-hidden': 'true' }, icon), label))));
  window.scrollTo(0, render.last === location.hash ? y : 0);
  render.last = location.hash;
}

async function boot() {
  try {
    S = await api('GET', '/api/state');
    wizardAt = 0;
    render();
  } catch { /* api() has already shown the login screen */ }
}

window.addEventListener('hashchange', render);
window.addEventListener('unhandledrejection', (e) => { if (S) alert(e.reason?.message || 'Something went wrong. Please try again.'); });
boot();
