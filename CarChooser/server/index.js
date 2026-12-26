import crypto from 'node:crypto';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import express from 'express';

import { QUESTIONS, cleanAnswers } from './questions.js';
import { buildShortlist, scoreCar } from './scoring.js';
import { linksFor } from './links.js';
import { carById } from './cars.js';
import * as store from './store.js';
import { aiEnabled, runTask, friendlyError, AI_KINDS } from './ai.js';

const here = path.dirname(fileURLToPath(import.meta.url));
const PROD = process.env.NODE_ENV === 'production';
const PASSCODE = process.env.APP_PASSCODE;
if (!PASSCODE) {
  console.error('Set APP_PASSCODE to the passcode she will log in with.');
  process.exit(1);
}
const SECRET = process.env.SESSION_SECRET || crypto.createHash('sha256').update(`car-chooser:${PASSCODE}`).digest('hex');
const SESSION_DAYS = 60;
const COOKIE = 'cc_session';

// ---------- sessions: a signed expiry time in a cookie ----------

const sign = (value) => crypto.createHmac('sha256', SECRET).update(value).digest('base64url');
const sameString = (a, b) => {
  const x = crypto.createHash('sha256').update(String(a)).digest();
  const y = crypto.createHash('sha256').update(String(b)).digest();
  return crypto.timingSafeEqual(x, y);
};

function hasSession(req) {
  const raw = (req.headers.cookie || '').split(';').map((s) => s.trim()).find((s) => s.startsWith(`${COOKIE}=`));
  if (!raw) return false;
  const [expires, mac] = raw.slice(COOKIE.length + 1).split('.');
  return Boolean(expires && mac) && sameString(mac, sign(expires)) && Number(expires) > Date.now();
}

function setSession(res, on) {
  const expires = Date.now() + SESSION_DAYS * 86400e3;
  const value = on ? `${expires}.${sign(String(expires))}` : '';
  const attrs = ['Path=/', 'HttpOnly', 'SameSite=Lax', `Max-Age=${on ? SESSION_DAYS * 86400 : 0}`];
  if (PROD) attrs.push('Secure');
  res.setHeader('Set-Cookie', `${COOKIE}=${value}; ${attrs.join('; ')}`);
}

// Slow down passcode guessing: 8 wrong tries per address per 15 minutes.
const attempts = new Map();
function tooManyAttempts(ip) {
  const now = Date.now();
  const recent = (attempts.get(ip) || []).filter((t) => now - t < 15 * 60e3);
  attempts.set(ip, recent);
  return recent.length >= 8;
}

// ---------- app ----------

const app = express();
app.disable('x-powered-by');
app.set('trust proxy', true);
app.use(express.json({ limit: '200kb' }));
app.use((req, res, next) => {
  res.setHeader('Content-Security-Policy', "default-src 'self'; img-src 'self' data:; frame-ancestors 'none'; base-uri 'none'; form-action 'self'");
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Referrer-Policy', 'no-referrer');
  res.setHeader('X-Robots-Tag', 'noindex, nofollow');
  next();
});

app.get('/healthz', (req, res) => res.send('ok'));
app.use(express.static(path.join(here, '..', 'public'), { maxAge: PROD ? '5m' : 0 }));

app.post('/api/login', (req, res) => {
  const ip = req.headers['fly-client-ip'] || req.ip;
  if (tooManyAttempts(ip)) return res.status(429).json({ error: 'Too many tries. Wait 15 minutes and try again.' });
  if (!sameString(String(req.body?.passcode ?? '').trim(), PASSCODE)) {
    attempts.get(ip).push(Date.now());
    return res.status(401).json({ error: 'That passcode is not right.' });
  }
  setSession(res, true);
  res.json({ ok: true });
});

app.post('/api/logout', (req, res) => { setSession(res, false); res.json({ ok: true }); });

app.use('/api', (req, res, next) => (hasSession(req) ? next() : res.status(401).json({ error: 'Please log in.' })));

// Everything the screens need, in one call.
function snapshot() {
  const s = store.load();
  const shortlist = buildShortlist(s.answers);
  const withLinks = (r) => ({ ...r, links: linksFor(r, s.answers) });
  return {
    questions: QUESTIONS,
    answers: s.answers,
    finished: s.finished,
    aiEnabled: aiEnabled(),
    shortlist: {
      ...shortlist,
      top: shortlist.top.map(withLinks),
      others: shortlist.others.map(withLinks),
      hybrids: shortlist.hybrids.map(withLinks),
    },
    listings: s.listings,
    ai: s.ai,
  };
}

app.get('/api/state', (req, res) => res.json(snapshot()));

app.put('/api/answers', (req, res) => {
  const s = store.load();
  s.answers = cleanAnswers({ ...s.answers, ...req.body?.answers });
  if (req.body?.finished !== undefined) s.finished = Boolean(req.body.finished);
  store.save();
  res.json(snapshot());
});

app.post('/api/reset', (req, res) => { store.reset(); res.json(snapshot()); });

// ---------- saved listings ----------

const STATUSES = ['new', 'contacted', 'seen', 'ruled-out'];
const safeUrl = (u) => {
  try { const p = new URL(String(u).trim()); return ['http:', 'https:'].includes(p.protocol) ? p.href : ''; } catch { return ''; }
};

app.post('/api/listings', (req, res) => {
  const b = req.body || {};
  const url = safeUrl(b.url);
  const text = String(b.text || '').slice(0, 20000).trim();
  if (!url && !text) return res.status(400).json({ error: 'Paste a link to the ad, the text of the ad, or both.' });
  const car = carById(b.carId);
  const listing = {
    id: crypto.randomUUID(),
    carId: car?.id ?? null,
    url, text,
    title: car ? `${car.make} ${car.model}` : 'Car I found',
    note: '', status: 'new', assessment: null,
    createdAt: new Date().toISOString(),
  };
  const s = store.load();
  s.listings.unshift(listing);
  store.save();
  res.json({ listing, state: snapshot() });
});

app.patch('/api/listings/:id', (req, res) => {
  const s = store.load();
  const l = s.listings.find((x) => x.id === req.params.id);
  if (!l) return res.status(404).json({ error: 'That saved car no longer exists.' });
  const b = req.body || {};
  if (STATUSES.includes(b.status)) l.status = b.status;
  if (typeof b.note === 'string') l.note = b.note.slice(0, 2000);
  if (typeof b.title === 'string' && b.title.trim()) l.title = b.title.trim().slice(0, 120);
  store.save();
  res.json(snapshot());
});

app.delete('/api/listings/:id', (req, res) => {
  const s = store.load();
  s.listings = s.listings.filter((x) => x.id !== req.params.id);
  store.save();
  res.json(snapshot());
});

// ---------- AI jobs ----------
// A web search can take a minute or two, longer than a phone connection likes
// to wait, so the browser starts a job and checks back for the result.

const jobs = new Map();
const answersKey = (a) => crypto.createHash('sha256').update(JSON.stringify(a)).digest('hex').slice(0, 12);

app.post('/api/ai/:kind', (req, res) => {
  const { kind } = req.params;
  if (!AI_KINDS.includes(kind)) return res.status(404).json({ error: 'Unknown request.' });
  if (!aiEnabled()) return res.status(503).json({ error: 'The AI features are switched off at the moment.' });
  const running = [...jobs.values()].filter((j) => j.status === 'running').length;
  if (running >= 3) return res.status(429).json({ error: 'A few requests are already running. Wait for one to finish.' });

  const s = store.load();
  const answers = s.answers;
  const input = { answers };
  let cacheKey = null;
  let listing = null;

  if (kind === 'listing') {
    listing = s.listings.find((x) => x.id === req.body?.listingId);
    if (!listing) return res.status(404).json({ error: 'That saved car no longer exists.' });
    input.listing = listing;
    const car = carById(listing.carId);
    if (car) { const r = scoreCar(car, answers); input.result = r.excluded ? { car } : r; }
  } else {
    const car = carById(req.body?.carId);
    if (!car) return res.status(404).json({ error: 'Unknown car.' });
    const r = scoreCar(car, answers);
    if (r.excluded) return res.status(400).json({ error: 'That car is no longer on your shortlist.' });
    input.result = r;
    cacheKey = `${kind}:${car.id}:${answersKey(answers)}`;
  }

  const id = crypto.randomUUID();
  const job = { status: 'running', startedAt: Date.now() };
  jobs.set(id, job);
  runTask(kind, input).then((out) => {
    const result = { ...out, at: new Date().toISOString() };
    const now = store.load();
    if (listing) {
      const l = now.listings.find((x) => x.id === listing.id);
      if (l) {
        const title = out.text.match(/^\**Title:\**\s*(.+)$/m);
        if (title) { l.title = title[1].replace(/\*+/g, '').trim().slice(0, 120); result.text = out.text.replace(title[0], '').trim(); }
        l.assessment = result;
      }
    } else {
      now.ai[cacheKey] = result;
      // Keep the saved file small: drop the oldest answers beyond 40.
      const keys = Object.keys(now.ai);
      for (const k of keys.slice(0, Math.max(0, keys.length - 40))) delete now.ai[k];
    }
    store.save();
    Object.assign(job, { status: 'done', result, cacheKey });
  }).catch((err) => {
    console.error(`AI ${kind} failed:`, err);
    Object.assign(job, { status: 'error', error: friendlyError(err) });
  });
  res.status(202).json({ jobId: id });
});

app.get('/api/jobs/:id', (req, res) => {
  const job = jobs.get(req.params.id);
  if (!job) return res.status(404).json({ error: 'That request was lost, probably because the app restarted. Please try again.' });
  if (job.status !== 'running') jobs.delete(req.params.id);
  res.json(job.status === 'done' ? { ...job, state: snapshot() } : job);
});

setInterval(() => {
  for (const [id, j] of jobs) if (Date.now() - j.startedAt > 15 * 60e3) jobs.delete(id);
}, 60e3).unref();

app.use('/api', (req, res) => res.status(404).json({ error: 'Not found.' }));
app.use((err, req, res, next) => {
  console.error(err);
  res.status(err.status || 500).json({ error: err.status === 400 ? 'That request could not be read.' : 'Something went wrong on the server.' });
});

const port = Number(process.env.PORT) || 8080;
app.listen(port, () => console.log(`Car Chooser listening on ${port}${aiEnabled() ? '' : ' (AI features off: no ANTHROPIC_API_KEY)'}`));
