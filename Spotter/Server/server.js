// Spotter family server. No dependencies: plain Node.
//
// Three jobs:
//   1. Lets family members who can't use TestFlight (children under 13) install the app straight
//      from a web page, after entering the family code. The app file never has a guessable address:
//      its download path contains a token derived from the family code.
//   2. Family sharing: who's in the family, each person's daily progress, and cheers.
//   3. Relays AI requests to Claude with a key that stays on the server, and counts each person's usage.
//   4. Screen time coach: keeps each kid's settings, daily group totals and requests to their parents,
//      and passes a parent's answers back to the kid's devices. Never app names: only totals and counts.
//
// Configuration (environment):
//   FAMILY_CODE  the passphrase the family shares (set from the SPOTTER_FAMILY_CODE GitHub secret)
//   PORT         defaults to 8080
//   DIST_DIR     where the uploaded Spotter.ipa and meta.json live (defaults to DATA_DIR/dist)
//   DATA_DIR     where family data is kept (a fly.io volume in production; defaults to ./data)
//   CLAUDE_KEY   the Claude API key used for relayed AI requests
//   AI_LIMIT_ADULT, AI_LIMIT_KID  monthly allowance per person in US dollars (defaults 20 and 5)
//   APNS_KEY_ID, APNS_KEY_B64, APNS_TEAM_ID, APNS_TOPIC  for push notifications (optional)

const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");

const PORT = Number(process.env.PORT || 8080);
const FAMILY_CODE = (process.env.FAMILY_CODE || "").trim();
// The signed app is uploaded by the Install workflow and kept on the data disk.
const DIST = process.env.DIST_DIR || path.join(process.env.DATA_DIR || path.join(__dirname, "data"), "dist");
const IPA = path.join(DIST, "Spotter.ipa");

function meta() {
  try {
    return JSON.parse(fs.readFileSync(path.join(DIST, "meta.json"), "utf8"));
  } catch {
    return {};
  }
}

/** The download token: unguessable without the family code, and changes if the code changes. */
function downloadToken() {
  return crypto.createHmac("sha256", FAMILY_CODE).update("spotter-install").digest("hex").slice(0, 32);
}

/** What the Install workflow must present to upload a build. Derived from the family code, like the download token. */
function uploadToken() {
  return crypto.createHmac("sha256", FAMILY_CODE).update("spotter-upload").digest("hex");
}

/** Saves an uploaded build to the data disk, replacing the previous one only once it has fully arrived. */
function receiveBuild(req, res, url) {
  const header = String(req.headers.authorization || "");
  if (!header.startsWith("Bearer ") || !sameText(header.slice(7).trim(), uploadToken())) {
    return send(res, 403, "text/plain", "Forbidden");
  }
  fs.mkdirSync(DIST, { recursive: true });
  const partial = IPA + ".uploading";
  const out = fs.createWriteStream(partial);
  let size = 0;
  let failed = false;
  req.on("data", (chunk) => {
    size += chunk.length;
    if (size > 400 * 1024 * 1024 && !failed) {
      failed = true;
      req.destroy();
      out.destroy();
    }
  });
  req.pipe(out);
  out.on("error", () => {
    if (!res.headersSent) send(res, 500, "text/plain", "Couldn't save the build");
  });
  out.on("finish", () => {
    if (failed || size < 1024) {
      fs.rmSync(partial, { force: true });
      return send(res, 400, "text/plain", "That doesn't look like a build");
    }
    fs.renameSync(partial, IPA);
    const info = {
      bundleId: String(url.searchParams.get("bundleId") || "").slice(0, 100),
      version: String(url.searchParams.get("version") || "").slice(0, 20),
      build: String(url.searchParams.get("build") || "").slice(0, 20),
      builtAt: new Date().toISOString(),
    };
    fs.writeFileSync(path.join(DIST, "meta.json"), JSON.stringify(info));
    send(res, 200, "application/json", JSON.stringify({ ok: true, bytes: size }));
  });
}

function sameText(a, b) {
  const x = crypto.createHash("sha256").update(String(a)).digest();
  const y = crypto.createHash("sha256").update(String(b)).digest();
  return crypto.timingSafeEqual(x, y);
}

function normalise(code) {
  return String(code || "").trim().toLowerCase().replace(/\s+/g, " ");
}

// Five wrong codes from one address locks it out for ten minutes.
const attempts = new Map();
function blocked(ip) {
  const entry = attempts.get(ip);
  return Boolean(entry && entry.count >= 5 && Date.now() - entry.first < 10 * 60 * 1000);
}
function recordFailure(ip) {
  const now = Date.now();
  const entry = attempts.get(ip);
  if (!entry || now - entry.first > 10 * 60 * 1000) attempts.set(ip, { count: 1, first: now });
  else entry.count += 1;
  if (attempts.size > 5000) attempts.clear();
}

function escapeHtml(text) {
  return String(text).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

function page(title, body) {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>${escapeHtml(title)}</title>
<style>
  :root { color-scheme: light dark; }
  body { font: 17px/1.45 -apple-system, system-ui, sans-serif; margin: 0; padding: 24px 20px 48px; max-width: 520px; margin-inline: auto; }
  h1 { font-size: 30px; margin: 20px 0 6px; }
  p { margin: 10px 0; }
  .muted { opacity: .65; font-size: 15px; }
  .card { background: color-mix(in srgb, currentColor 7%, transparent); border-radius: 16px; padding: 16px; margin: 18px 0; }
  input { font: inherit; width: 100%; box-sizing: border-box; padding: 13px; border-radius: 12px; border: 1px solid color-mix(in srgb, currentColor 25%, transparent); background: transparent; color: inherit; }
  .button { display: block; text-align: center; text-decoration: none; font-weight: 600; width: 100%; box-sizing: border-box; border: 0; padding: 15px; margin-top: 12px; border-radius: 14px; background: #ff9500; color: #fff; font-size: 17px; }
  .error { color: #d70015; font-weight: 600; }
  ol { padding-left: 22px; } li { margin: 6px 0; }
</style>
</head>
<body>
${body}
</body>
</html>`;
}

function codeForm(message) {
  return page("Install Spotter", `
<h1>Spotter</h1>
<p>Enter the family code to install the app on this iPhone.</p>
${message ? `<p class="error">${escapeHtml(message)}</p>` : ""}
<form method="post" action="/install">
  <input name="code" type="password" autocomplete="off" autocapitalize="none" placeholder="Family code" required>
  <button class="button" type="submit">Continue</button>
</form>
<p class="muted">Open this page in Safari on the iPhone you want to install on.</p>`);
}

function installPage(host) {
  const info = meta();
  const manifest = `https://${host}/d/${downloadToken()}/manifest.plist`;
  const link = `itms-services://?action=download-manifest&url=${encodeURIComponent(manifest)}`;
  const version = info.version ? `Version ${escapeHtml(info.version)} (${escapeHtml(info.build || "")})` : "";
  const built = info.builtAt ? ` · built ${escapeHtml(String(info.builtAt).slice(0, 10))}` : "";
  return page("Install Spotter", `
<h1>Spotter</h1>
<p class="muted">${version}${built}</p>
${fs.existsSync(IPA) ? `<a class="button" href="${escapeHtml(link)}">Install on this iPhone</a>` : `<p class="error">No build has been published yet.</p>`}
<div class="card">
<ol>
  <li>Tap <b>Install on this iPhone</b>, then <b>Install</b>.</li>
  <li>Go to the Home Screen. Spotter appears and finishes downloading in a minute or so.</li>
  <li>Open it and choose <b>Set up for a kid</b>, or <b>Get started</b> for a grown-up.</li>
</ol>
</div>
<p class="muted">To update later, come back to this page and tap Install again. Your data is kept.</p>
<p class="muted">If it says "Unable to install", this iPhone hasn't been registered for the app yet, or Screen Time is blocking app installs.</p>`);
}

function manifestPlist(host) {
  const info = meta();
  const url = `https://${host}/d/${downloadToken()}/Spotter.ipa`;
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>items</key>
  <array>
    <dict>
      <key>assets</key>
      <array>
        <dict>
          <key>kind</key><string>software-package</string>
          <key>url</key><string>${escapeHtml(url)}</string>
        </dict>
      </array>
      <key>metadata</key>
      <dict>
        <key>bundle-identifier</key><string>${escapeHtml(info.bundleId || "")}</string>
        <key>bundle-version</key><string>${escapeHtml(info.version || "1.0")}</string>
        <key>kind</key><string>software</string>
        <key>title</key><string>Spotter</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>
`;
}

function readBody(req, limit = 4096) {
  return new Promise((resolve, reject) => {
    let size = 0;
    const chunks = [];
    req.on("data", (chunk) => {
      size += chunk.length;
      if (size > limit) {
        reject(new Error("too large"));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => resolve(Buffer.concat(chunks).toString("utf8")));
    req.on("error", reject);
  });
}

function send(res, status, type, body, extra = {}) {
  res.writeHead(status, {
    "Content-Type": type,
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
    ...extra,
  });
  res.end(body);
}


// ---------------------------------------------------------------------------------------------
// Family sharing and the AI relay
//
// Everything a family shares lives in one small JSON file on the server's disk. Phones join with
// the family code and get their own token; after that the code is never sent again.
// What's shared is deliberately limited to activity and encouragement: daily progress against
// each person's own goal, steps, active minutes, kids' points, and cheers. No weight, body fat
// or food detail ever comes here.
// Kids' phones also send how their quests, points and pocket money are going. Only the grown-ups
// in the family are given that; brothers and sisters don't see each other's.
// ---------------------------------------------------------------------------------------------

const DATA_DIR = process.env.DATA_DIR || path.join(__dirname, "data");
const STORE = path.join(DATA_DIR, "family.json");
const CLAUDE_KEY = (process.env.CLAUDE_KEY || "").trim();
const ANTHROPIC_URL = process.env.ANTHROPIC_URL || "https://api.anthropic.com/v1/messages";
const AI_LIMIT = { adult: Number(process.env.AI_LIMIT_ADULT || 20), kid: Number(process.env.AI_LIMIT_KID || 5) };
const ALLOWED_MODELS = new Set(["claude-opus-5-5"]);

let db = { members: [], days: {}, cheers: [], usage: [], quest: null, kids: {}, challenges: [], payouts: {}, screen: {}, links: [] };
try {
  db = { ...db, ...JSON.parse(fs.readFileSync(STORE, "utf8")) };
} catch {
  // First run: nothing saved yet.
}

let saveTimer = null;
function save() {
  if (saveTimer) return;
  saveTimer = setTimeout(() => {
    saveTimer = null;
    try {
      fs.mkdirSync(DATA_DIR, { recursive: true });
      fs.writeFileSync(STORE + ".tmp", JSON.stringify(db));
      fs.renameSync(STORE + ".tmp", STORE);
    } catch (error) {
      console.error("Couldn't save family data:", error.message);
    }
  }, 200);
}

function json(res, status, body) {
  return send(res, status, "application/json; charset=utf-8", JSON.stringify(body));
}

function fail(res, status, message) {
  return json(res, status, { error: { message } });
}

function clean(text, max) {
  return String(text || "").replace(/[\u0000-\u001f]/g, " ").trim().slice(0, max);
}

function hashToken(token) {
  return crypto.createHash("sha256").update(token).digest("hex");
}

function memberFor(req) {
  const header = String(req.headers.authorization || "");
  if (!header.startsWith("Bearer ")) return null;
  const hashed = hashToken(header.slice(7).trim());
  // A second device (an iPad) signs in as the same person with its own token.
  return db.members.find((m) => m.tokenHash === hashed || (m.extraTokens || []).includes(hashed)) || null;
}

function publicMember(m) {
  return { id: m.id, name: m.name, role: m.role, avatar: m.avatar, lastSeen: m.lastSeen };
}

function validDay(day) {
  return /^\d{4}-\d{2}-\d{2}$/.test(day);
}

function monthOf(date) {
  return new Date(date).toISOString().slice(0, 7);
}

/** US dollars at Claude Opus 5.5 list prices: $4 per million tokens in, $20 out. */
function cost(entry) {
  return (entry.input * 4 + entry.output * 20) / 1_000_000;
}

function spentThisMonth(memberId) {
  const month = monthOf(Date.now());
  return db.usage.filter((u) => u.member === memberId && monthOf(u.at) === month).reduce((sum, u) => sum + cost(u), 0);
}

function number(value, min, max) {
  const n = Number(value);
  return Number.isFinite(n) ? Math.min(Math.max(Math.round(n), min), max) : 0;
}

function fraction(value) {
  const n = Number(value);
  return Number.isFinite(n) ? Math.round(Math.min(Math.max(n, 0), 1) * 100) / 100 : 0;
}

function money(value) {
  const n = Number(value);
  return Number.isFinite(n) ? Math.round(Math.min(Math.max(n, 0), 1000) * 100) / 100 : 0;
}

function adults() {
  return db.members.filter((m) => m.role === "adult");
}

/** What a kid's phone says about how their game is going, tidied up before it's kept. */
function kidSummary(body, previous) {
  const quests = (Array.isArray(body.quests) ? body.quests : []).slice(0, 12).map((q) => ({
    id: clean(q && q.id, 20), title: clean(q && q.title, 40), emoji: clean(q && q.emoji, 8), detail: clean(q && q.detail, 80),
    earned: number(q && q.earned, 0, 100), points: number(q && q.points, 0, 100), progress: fraction(q && q.progress),
  }));
  const badges = (Array.isArray(body.badges) ? body.badges : []).slice(0, 40).map((b) => ({
    id: clean(b && b.id, 20), emoji: clean(b && b.emoji, 8), title: clean(b && b.title, 40), earned: Boolean(b && b.earned),
  }));
  const goals = body.goals || {};
  const sleep = Number(body.sleepHours);
  return {
    day: validDay(body.day) ? body.day : new Date().toISOString().slice(0, 10),
    quests, badges,
    pointsToday: number(body.pointsToday, 0, 1000),
    bonusToday: number(body.bonusToday, 0, 100),
    weekStart: validDay(body.weekStart) ? body.weekStart : "",
    weekPoints: number(body.weekPoints, 0, 10000),
    weekDollars: money(body.weekDollars),
    weekDays: (Array.isArray(body.weekDays) ? body.weekDays : []).slice(0, 7).map((n) => number(n, 0, 1000)),
    capDollars: money(body.capDollars),
    dollarsPer100: money(body.dollarsPer100),
    lastWeekStart: validDay(body.lastWeekStart) ? body.lastWeekStart : "",
    lastWeekPoints: number(body.lastWeekPoints, 0, 10000),
    lastWeekDollars: money(body.lastWeekDollars),
    lastWeekPaid: Boolean(body.lastWeekPaid),
    level: number(body.level, 1, 100000),
    levelInto: number(body.levelInto, 0, 100000),
    levelSize: number(body.levelSize, 1, 100000),
    totalPoints: number(body.totalPoints, 0, 10000000),
    streak: number(body.streak, 0, 10000),
    stickers: number(body.stickers, 0, 10000),
    hasWatch: Boolean(body.hasWatch),
    sleepHours: Number.isFinite(sleep) && sleep > 0 ? Math.round(Math.min(sleep, 24) * 10) / 10 : null,
    water: number(body.water, 0, 100),
    goals: {
      steps: number(goals.steps, 0, 200000), activeMinutes: number(goals.activeMinutes, 0, 1440),
      sleepHours: Number.isFinite(Number(goals.sleepHours)) ? Math.round(Math.min(Math.max(Number(goals.sleepHours), 0), 24) * 10) / 10 : 0,
      water: number(goals.water, 0, 100),
    },
    // Wins the grown-ups have already been told about today, so each is announced once.
    told: previous && previous.day === body.day && Array.isArray(previous.told) ? previous.told : [],
    updatedAt: Date.now(),
  };
}

/** Tells the grown-ups when a kid hits one of the day's big wins, once each. */
function announceWins(kid, summary) {
  const done = new Set(summary.quests.filter((q) => q.points > 0 && q.earned >= q.points).map((q) => q.id));
  const wins = [];
  if (done.has("active")) wins.push(["active", "🏃", `${kid.name} hit their active minutes goal`]);
  if (done.has("steps")) wins.push(["steps", "👟", `${kid.name} reached their steps goal`]);
  if (summary.quests.length > 0 && done.size === summary.quests.length) wins.push(["perfect", "🏆", `${kid.name} finished every quest today`]);
  if (summary.level > 1) wins.push([`level${summary.level}`, "🚀", `${kid.name} reached level ${summary.level}`]);
  for (const [id, emoji, text] of wins) {
    if (summary.told.includes(id)) continue;
    summary.told.push(id);
    // A level that was reached before the grown-ups could be told isn't news.
    if (id.startsWith("level") && !summary.levelIsNew) continue;
    for (const adult of adults()) push(adult, `${emoji} ${text}`, "Open Spotter to send a cheer.");
  }
}

/** Challenges from the last few weeks; older ones are dropped. */
function recentChallenges() {
  const since = new Date(Date.now() - 21 * 86400000).toISOString().slice(0, 10);
  db.challenges = db.challenges.filter((c) => c.day >= since && db.members.some((m) => m.id === c.to)).slice(-200);
  return db.challenges;
}

/** Average walking stride across a family of adults and kids, in km per step. */
const KM_PER_STEP = 0.0007;

/** The family's own goal, with everyone's steps since it started added up. Null when none is set. */
function questProgress() {
  const quest = db.quest;
  if (!quest) return null;
  const byMember = {};
  let steps = 0;
  for (const m of db.members) {
    const mine = Object.entries(db.days[m.id] || {}).filter(([day]) => day >= quest.startDay).reduce((sum, [, d]) => sum + (d.steps || 0), 0);
    byMember[m.id] = mine;
    steps += mine;
  }
  const kmDone = Math.min(steps * KM_PER_STEP, quest.km);
  if (!quest.completedAt && kmDone >= quest.km) {
    quest.completedAt = Date.now();
    save();
    for (const m of db.members) push(m, `${quest.emoji} You made it!`, `The family finished "${quest.title}". ${quest.km} km together.`);
  }
  return { ...quest, steps, kmDone: Math.round(kmDone * 10) / 10, byMember };
}

// ---------------------------------------------------------------------------------------------
// Push notifications (Apple Push Notification service)
//
// Needs an APNs key from the Apple developer account: APNS_KEY_ID, APNS_KEY_B64 (the .p8 file,
// base64-encoded), APNS_TEAM_ID and APNS_TOPIC (the app's bundle ID). Without them, nothing is sent.
// ---------------------------------------------------------------------------------------------

const http2 = require("node:http2");
const APNS = {
  keyId: (process.env.APNS_KEY_ID || "").trim(),
  key: process.env.APNS_KEY_B64 ? Buffer.from(process.env.APNS_KEY_B64, "base64").toString("utf8") : "",
  team: (process.env.APNS_TEAM_ID || "").trim(),
  topic: (process.env.APNS_TOPIC || "").trim(),
  host: process.env.APNS_HOST || "https://api.push.apple.com",
};
let apnsToken = { value: "", made: 0 };

function b64url(input) {
  return Buffer.from(input).toString("base64url");
}

/** Apple asks for a signed token that's reused for up to an hour. */
function apnsAuth() {
  if (apnsToken.value && Date.now() - apnsToken.made < 40 * 60 * 1000) return apnsToken.value;
  const signing = b64url(JSON.stringify({ alg: "ES256", kid: APNS.keyId })) + "." + b64url(JSON.stringify({ iss: APNS.team, iat: Math.floor(Date.now() / 1000) }));
  const signature = crypto.sign("sha256", Buffer.from(signing), { key: APNS.key, dsaEncoding: "ieee-p1363" });
  apnsToken = { value: signing + "." + signature.toString("base64url"), made: Date.now() };
  return apnsToken.value;
}

/** Every address a person's devices have given us. */
function pushTokens(member) {
  const all = new Set(Object.values((member && member.pushTokens) || {}));
  if (member && member.pushToken) all.add(member.pushToken);
  return [...all];
}

function forgetPushToken(member, token) {
  if (member.pushToken === token) delete member.pushToken;
  for (const [device, value] of Object.entries(member.pushTokens || {})) {
    if (value === token) delete member.pushTokens[device];
  }
  save();
}

/** Sends one payload to one device. Never throws: a failed push must not break the request that caused it. */
function deliver(member, token, type, payload) {
  try {
    const client = http2.connect(APNS.host);
    client.on("error", () => {});
    const request = client.request({
      ":method": "POST",
      ":path": `/3/device/${token}`,
      authorization: `bearer ${apnsAuth()}`,
      "apns-topic": APNS.topic,
      "apns-push-type": type,
      "apns-priority": type === "background" ? "5" : "10",
      "content-type": "application/json",
    });
    let status = 0;
    let reply = "";
    request.on("response", (headers) => { status = Number(headers[":status"]); });
    request.on("data", (chunk) => { reply += chunk; });
    request.on("end", () => {
      // Apple says the device no longer accepts this address (app removed, or a new one issued).
      if (status === 410 || /BadDeviceToken|Unregistered/.test(reply)) {
        forgetPushToken(member, token);
      } else if (status !== 200) {
        console.error("Push not accepted:", status, reply.slice(0, 200));
      }
      client.close();
    });
    request.on("error", () => client.close());
    request.setTimeout(10000, () => { request.close(); client.close(); });
    request.end(JSON.stringify(payload));
  } catch (error) {
    console.error("Push failed:", error.message);
  }
}

function canPush(member) {
  return Boolean(member && APNS.keyId && APNS.key && APNS.team && APNS.topic);
}

/** A notification to all of a person's devices. `extra` can add a category and data for the app. */
function push(member, title, body, extra = {}) {
  if (!canPush(member)) return;
  const { category, wake, ...data } = extra;
  const aps = { alert: { title, body }, sound: "default" };
  if (category) aps.category = category;
  if (wake) aps["content-available"] = 1;
  for (const token of pushTokens(member)) deliver(member, token, "alert", { aps, ...data });
}

/** Wakes a person's devices quietly so they fetch what's new. Nothing is shown. */
function pushSilent(member) {
  if (!canPush(member)) return;
  for (const token of pushTokens(member)) deliver(member, token, "background", { aps: { "content-available": 1 }, screen: "sync" });
}

// ───────────────────────── Screen time coach ─────────────────────────

const EVIDENCE_DIR = path.join(DATA_DIR, "evidence");
const SCREEN_GROUPS = ["learn", "watch", "play", "scroll"];
const DAY_KINDS = ["school", "weekend", "holiday"];

function screenFor(kidId) {
  const s = (db.screen[kidId] = db.screen[kidId] || {});
  s.devices = s.devices || {};
  s.days = s.days || {};
  s.commands = s.commands || [];
  s.requests = s.requests || [];
  s.credits = s.credits || [];
  return s;
}

function dayValues(value, min, max, fallback) {
  const out = {};
  for (const kind of DAY_KINDS) out[kind] = value && Number.isFinite(Number(value[kind])) ? number(value[kind], min, max) : fallback;
  return out;
}

/** A kid's settings as a parent set them, with every number kept inside sensible limits. */
function screenSettings(body, version) {
  const n = (key, min, max, fallback) => (Number.isFinite(Number(body[key])) ? number(body[key], min, max) : fallback);
  return {
    version,
    rulesOn: Boolean(body.rulesOn),
    holiday: Boolean(body.holiday),
    budget: dayValues(body.budget, 0, 600, 60),
    ceiling: dayValues(body.ceiling, 0, 900, 120),
    stretch: n("stretch", 15, 600, 45),
    graceWatch: n("graceWatch", 0, 90, 25),
    gracePlay: n("gracePlay", 0, 60, 10),
    graceScroll: n("graceScroll", 0, 30, 0),
    movieMax: n("movieMax", 30, 240, 150),
    reminderAfter: n("reminderAfter", 5, 30, 10),
    blockAfter: n("blockAfter", 5, 30, 10),
    windDown: dayValues(body.windDown, 0, 1439, 1140),
    bedtime: dayValues(body.bedtime, 0, 1439, 1200),
    wake: n("wake", 0, 720, 390),
    liftMinutes: n("liftMinutes", 5, 120, 30),
    learnBlock: n("learnBlock", 5, 30, 10),
    learnTarget: n("learnTarget", 0, 240, 30),
    liftExercise: n("liftExercise", 1, 120, 15),
    liftSteps: n("liftSteps", 100, 20000, 1500),
    liftWorkout: n("liftWorkout", 1, 120, 15),
    photoChecksPerDay: n("photoChecksPerDay", 0, 10, 3),
    activities: (Array.isArray(body.activities) ? body.activities : []).slice(0, 60).map((a) => ({
      id: clean(a && a.id, 40) || crypto.randomUUID(), title: clean(a && a.title, 60), emoji: clean(a && a.emoji, 8) || "⭐️",
      kind: ["move", "mind", "calm", "help"].includes(a && a.kind) ? a.kind : "mind",
      minutes: number(a && a.minutes, 1, 240), outdoor: Boolean(a && a.outdoor), minAge: number(a && a.minAge, 0, 18),
      withGrownUp: Boolean(a && a.withGrownUp),
    })).filter((a) => a.title),
  };
}

/** One device's report for today: minutes per group and counts. No app names ever arrive here. */
function screenDevice(body) {
  const minutes = {};
  for (const group of SCREEN_GROUPS) minutes[group] = number(body.minutes && body.minutes[group], 0, 1440);
  const counts = {};
  for (const key of ["prompts", "breaks", "movies", "shields", "lifts", "requests"]) counts[key] = number(body.counts && body.counts[key], 0, 500);
  const picks = {};
  for (const [title, count] of Object.entries(body.picks && typeof body.picks === "object" ? body.picks : {}).slice(0, 30)) {
    if (clean(title, 60)) picks[clean(title, 60)] = number(count, 0, 100);
  }
  return {
    kind: body.kind === "pad" ? "pad" : "phone",
    day: validDay(body.day) ? body.day : new Date().toISOString().slice(0, 10),
    minutes, counts, picks,
    blocked: ["ladder", "ceiling", "bed", "quiet"].includes(body.blocked) ? body.blocked : "",
    blockedSince: number(body.blockedSince, 0, 4102444800),
    setUp: Boolean(body.setUp),
    goalMet: Boolean(body.goalMet),
    at: Date.now(),
  };
}

/** Adds a kid's devices together into one line for the day. */
function screenDay(s, day) {
  const total = { day, minutes: Object.fromEntries(SCREEN_GROUPS.map((g) => [g, 0])), prompts: 0, breaks: 0, movies: 0, shields: 0, lifts: 0, requests: 0, picks: {} };
  for (const device of Object.values(s.devices)) {
    if (device.day !== day) continue;
    for (const group of SCREEN_GROUPS) total.minutes[group] += device.minutes[group] || 0;
    for (const key of ["prompts", "breaks", "movies", "shields", "lifts", "requests"]) total[key] += device.counts[key] || 0;
    for (const [title, count] of Object.entries(device.picks || {})) total.picks[title] = (total.picks[title] || 0) + count;
  }
  return total;
}

function passive(minutes) {
  return (minutes.watch || 0) + (minutes.play || 0) + (minutes.scroll || 0);
}

function screenCommand(kid, type, minutes) {
  const s = screenFor(kid.id);
  s.commands.push({ id: crypto.randomUUID(), at: Date.now(), type, minutes: number(minutes, 0, 240), done: [] });
  s.commands = s.commands.filter((c) => Date.now() - c.at < 12 * 3600000).slice(-20);
}

function evidencePath(id) {
  return path.join(EVIDENCE_DIR, `${id}.jpg`);
}

/** Evidence photos are kept for a day, then deleted. Old requests go after two weeks. */
function sweepScreen() {
  let changed = false;
  for (const s of Object.values(db.screen)) {
    for (const request of s.requests || []) {
      if (request.hasPhoto && Date.now() - request.at > 24 * 3600000) {
        try { fs.unlinkSync(evidencePath(request.id)); } catch { /* already gone */ }
        request.hasPhoto = false;
        changed = true;
      }
    }
    const kept = (s.requests || []).filter((r) => Date.now() - r.at < 14 * 86400000);
    if (kept.length !== (s.requests || []).length) { s.requests = kept; changed = true; }
  }
  const links = db.links.filter((l) => l.expires > Date.now());
  if (links.length !== db.links.length) { db.links = links; changed = true; }
  if (changed) save();
}
setInterval(sweepScreen, 15 * 60000).unref();

function publicRequest(r) {
  const { device, ...rest } = r;
  return rest;
}

/** What a parent sees for one kid: today by group, the last two weeks, and anything waiting. */
function screenOverview(kid) {
  const s = screenFor(kid.id);
  const today = Object.values(s.devices).map((d) => d.day).sort().pop() || "";
  return {
    id: kid.id,
    settings: s.settings || null,
    today: today ? screenDay(s, today) : null,
    devices: Object.values(s.devices).map((d) => ({ kind: d.kind, day: d.day, blocked: d.blocked, setUp: d.setUp, at: d.at, passive: passive(d.minutes) })),
    days: Object.values(s.days).sort((a, b) => a.day.localeCompare(b.day)).slice(-15),
    requests: s.requests.slice(-20).map(publicRequest),
  };
}

async function handleScreen(req, res, url, me) {
  const route = `${req.method} ${url.pathname}`;

  // A device already signed in asks for a short code so a second device can join as the same person.
  if (route === "POST /api/link") {
    db.links = db.links.filter((l) => l.member !== me.id && l.expires > Date.now());
    const code = String(crypto.randomInt(0, 1000000)).padStart(6, "0");
    db.links.push({ code, member: me.id, expires: Date.now() + 10 * 60000 });
    save();
    return json(res, 200, { code, minutes: 10 });
  }

  // A kid's device reports today's totals and collects settings, answers and commands.
  if (route === "PUT /api/screen") {
    if (me.role !== "kid") return fail(res, 403, "Only a kid's device sends this.");
    const body = JSON.parse(await readBody(req, 65536) || "{}");
    const deviceId = clean(body.device, 40);
    if (!deviceId) return fail(res, 400, "Which device is this?");
    const s = screenFor(me.id);
    // Settings changed on the device itself (behind the parent PIN) win if they're newer.
    if (body.settings && number(body.settings.version, 0, 1e9) > ((s.settings && s.settings.version) || 0)) {
      s.settings = screenSettings(body.settings, number(body.settings.version, 0, 1e9));
    }
    const device = screenDevice(body);
    s.devices[deviceId] = device;
    for (const [id, d] of Object.entries(s.devices)) if (Date.now() - d.at > 30 * 86400000) delete s.devices[id];
    s.days[device.day] = screenDay(s, device.day);
    for (const day of Object.keys(s.days).sort().slice(0, -60)) delete s.days[day];

    for (const id of Array.isArray(body.acks) ? body.acks.slice(0, 40) : []) {
      const command = s.commands.find((c) => c.id === id);
      if (command && !command.done.includes(deviceId)) command.done.push(deviceId);
    }
    // Points earned on the iPad wait here for the iPhone, which keeps the kid's game.
    for (const credit of Array.isArray(body.credits) ? body.credits.slice(0, 20) : []) {
      const id = clean(credit && credit.id, 40);
      if (!id || s.credits.some((c) => c.id === id)) continue;
      s.credits.push({ id, at: Date.now(), day: device.day, points: number(credit.points, 0, 5), title: clean(credit.title, 60), emoji: clean(credit.emoji, 8) || "⭐️", taken: false });
    }
    for (const id of Array.isArray(body.creditAcks) ? body.creditAcks.slice(0, 40) : []) {
      const credit = s.credits.find((c) => c.id === id);
      if (credit) credit.taken = true;
    }
    s.credits = s.credits.filter((c) => Date.now() - c.at < 7 * 86400000).slice(-100);

    const others = Object.entries(s.devices).filter(([id, d]) => id !== deviceId && d.day === device.day).map(([, d]) => d);
    const blockedElsewhere = others.filter((d) => d.blocked === "ladder" && d.blockedSince > 0).map((d) => d.blockedSince).sort()[0] || 0;
    const summary = db.kids[me.id];
    save();
    return json(res, 200, {
      settings: s.settings || null,
      elsewhere: others.reduce((sum, d) => sum + passive(d.minutes), 0),
      blockedElsewhere,
      // The iPhone knows whether today's exercise goal is met; the iPad needs it for the learning rule.
      goalMetElsewhere: others.some((d) => d.goalMet),
      commands: s.commands.filter((c) => !c.done.includes(deviceId) && Date.now() - c.at < 12 * 3600000).map(({ done, ...c }) => c),
      requests: s.requests.slice(-10).map(publicRequest),
      credits: device.kind === "phone" ? s.credits.filter((c) => !c.taken).map(({ taken, ...c }) => c) : [],
      // For the iPad, which doesn't keep the game itself.
      game: summary ? { pointsToday: summary.pointsToday, weekPoints: summary.weekPoints, level: summary.level, streak: summary.streak, day: summary.day } : null,
    });
  }

  // The iPhone saw enough movement to lift a block on the kid's other device.
  if (route === "POST /api/screen/lift") {
    if (me.role !== "kid") return fail(res, 403, "Only a kid's device sends this.");
    screenCommand(me, "evidence", 0);
    save();
    pushSilent(me);
    return json(res, 200, { ok: true });
  }

  if (route === "POST /api/screen/requests") {
    if (me.role !== "kid") return fail(res, 403, "Only a kid's device sends this.");
    const body = JSON.parse(await readBody(req, 3 * 1024 * 1024) || "{}");
    const s = screenFor(me.id);
    const type = ["more", "activity", "photo", "sort", "grownup"].includes(body.type) ? body.type : "more";
    const dayStart = Date.now() - 24 * 3600000;
    const recent = s.requests.filter((r) => r.at > dayStart);
    if (recent.length >= 20) return fail(res, 429, "That's a lot of asking for one day.");
    const limit = (s.settings && s.settings.photoChecksPerDay) ?? 3;
    const today = validDay(body.day) ? body.day : "";
    if (type === "photo" && s.requests.filter((r) => r.type === "photo" && r.day === today).length >= limit) {
      return fail(res, 429, "That's all the photo checks for today. Ask a grown-up instead.");
    }
    const check = body.check && typeof body.check === "object"
      ? { result: ["match", "unclear", "noMatch"].includes(body.check.result) ? body.check.result : "unclear", reason: clean(body.check.reason, 200) }
      : null;
    const request = {
      id: crypto.randomUUID(), at: Date.now(), day: today, type, device: clean(body.device, 40),
      minutes: number(body.minutes, 0, 240), note: clean(body.note, 200), activity: clean(body.activity, 80),
      hasPhoto: false, check, auto: false, status: "waiting", answeredBy: "", answeredAt: 0,
    };
    if (type === "photo" && typeof body.photo === "string" && body.photo.length > 100) {
      const jpeg = Buffer.from(body.photo, "base64");
      // Only a real JPEG, and nothing enormous.
      if (jpeg.length > 2 * 1024 * 1024 || jpeg[0] !== 0xff || jpeg[1] !== 0xd8) return fail(res, 400, "That photo couldn't be read.");
      fs.mkdirSync(EVIDENCE_DIR, { recursive: true });
      fs.writeFileSync(evidencePath(request.id), jpeg);
      request.hasPhoto = true;
    }
    // A photo the check plainly matched lifts the block straight away; the parents are told and can reverse it.
    if (type === "photo" && request.hasPhoto && check && check.result === "match") {
      request.auto = true;
      request.status = "approved";
      request.answeredAt = Date.now();
      screenCommand(me, "evidence", 0);
      pushSilent(me);
    }
    s.requests.push(request);
    s.requests = s.requests.slice(-60);
    save();
    const what = request.activity || request.note || "a break activity";
    for (const adult of adults()) {
      if (type === "grownup") {
        if (body.to && body.to !== adult.id) continue;
        push(adult, `${me.name} picked: ${what}`, "They chose this for their screen break and would love you to join in.", { screen: "family" });
      } else if (request.auto) {
        push(adult, `📸 ${me.name} unlocked with a photo`, `They said: ${what}. The check passed. Tap to see the photo, or to reverse it.`, { screen: "request", request: request.id, kid: me.id });
      } else {
        const title = type === "more" ? `${me.name} is asking for ${request.minutes || 15} more minutes`
          : type === "sort" ? `${me.name} would like an app moved to Create and learn`
          : `${me.name} did a break activity`;
        const detail = type === "photo" ? `They said: ${what}. The photo check ${check ? "wasn't sure" : "couldn't run"}, so it's over to you.` : (request.note || what);
        push(adult, title, detail, { category: "SCREEN_REQUEST", screen: "request", request: request.id, kid: me.id });
      }
    }
    return json(res, 200, { request: publicRequest(request) });
  }

  // Everything below is for grown-ups.
  if (me.role !== "adult") return fail(res, 403, "Grown-ups only.");

  if (route === "GET /api/screen") {
    return json(res, 200, { kids: db.members.filter((m) => m.role === "kid").map(screenOverview) });
  }

  // The holiday switch covers every kid at once.
  if (route === "PUT /api/screen/holiday") {
    const body = JSON.parse(await readBody(req, 1024) || "{}");
    for (const kid of db.members.filter((m) => m.role === "kid")) {
      const s = screenFor(kid.id);
      if (!s.settings) continue;
      s.settings.holiday = Boolean(body.on);
      s.settings.version += 1;
      pushSilent(kid);
    }
    save();
    return json(res, 200, { kids: db.members.filter((m) => m.role === "kid").map(screenOverview) });
  }

  const kidMatch = url.pathname.match(/^\/api\/screen\/kids\/([0-9a-f-]{36})\/(settings|command)$/);
  if (kidMatch) {
    const kid = db.members.find((m) => m.id === kidMatch[1] && m.role === "kid");
    if (!kid) return fail(res, 404, "Pick one of the kids.");
    const body = JSON.parse(await readBody(req, 65536) || "{}");
    const s = screenFor(kid.id);
    if (req.method === "PUT" && kidMatch[2] === "settings") {
      s.settings = screenSettings(body, ((s.settings && s.settings.version) || 0) + 1);
      save();
      pushSilent(kid);
      return json(res, 200, screenOverview(kid));
    }
    if (req.method === "POST" && kidMatch[2] === "command") {
      const type = ["lift", "extra", "reblock"].includes(body.type) ? body.type : "";
      if (!type) return fail(res, 400, "Lift, extra or reblock.");
      screenCommand(kid, type, body.minutes);
      save();
      if (type === "reblock") pushSilent(kid);
      else push(kid, type === "extra" ? `${me.name} gave you ${number(body.minutes, 0, 240)} more minutes` : `${me.name} unlocked your apps`, "Have fun!", { wake: true, screen: "sync" });
      return json(res, 200, screenOverview(kid));
    }
  }

  const requestMatch = url.pathname.match(/^\/api\/screen\/requests\/([0-9a-f-]{36})(\/photo)?$/);
  if (requestMatch) {
    let kid = null;
    let request = null;
    for (const member of db.members) {
      const found = ((db.screen[member.id] || {}).requests || []).find((r) => r.id === requestMatch[1]);
      if (found) { kid = member; request = found; }
    }
    if (!kid || !request) return fail(res, 404, "That request has gone.");
    if (req.method === "GET" && requestMatch[2]) {
      if (!request.hasPhoto || Date.now() - request.at > 24 * 3600000 || !fs.existsSync(evidencePath(request.id))) return fail(res, 404, "The photo has been deleted.");
      res.writeHead(200, { "Content-Type": "image/jpeg", "Cache-Control": "no-store" });
      return fs.createReadStream(evidencePath(request.id)).pipe(res);
    }
    if (req.method === "POST" && !requestMatch[2]) {
      const body = JSON.parse(await readBody(req, 4096) || "{}");
      const approve = Boolean(body.approve);
      if (request.auto && request.status === "approved" && !approve) {
        // Reversing an automatic approval puts the block back.
        request.status = "reversed";
        screenCommand(kid, "reblock", 0);
        push(kid, "A grown-up had a look at your photo", "It didn't count this time, so your apps are paused again.", { wake: true, screen: "sync" });
      } else if (request.status === "waiting") {
        request.status = approve ? "approved" : "declined";
        if (approve && request.type === "more") {
          request.minutes = number(body.minutes, 0, 240) || request.minutes || 15;
          screenCommand(kid, "extra", request.minutes);
        } else if (approve && (request.type === "activity" || request.type === "photo")) {
          screenCommand(kid, "lift", 0);
        }
        const title = approve ? `${me.name} said yes` : `${me.name} said not this time`;
        const detail = !approve ? "Try a learning block or get moving instead."
          : request.type === "more" ? `You've got ${request.minutes} more minutes.`
          : request.type === "sort" ? "They'll move the app on your device." : "Your apps are unlocked.";
        push(kid, title, detail, { wake: true, screen: "sync" });
      } else {
        return json(res, 200, { request: publicRequest(request), already: true });
      }
      request.answeredBy = me.name;
      request.answeredAt = Date.now();
      save();
      return json(res, 200, { request: publicRequest(request) });
    }
  }

  return fail(res, 404, "Not found");
}

async function handleApi(req, res, url, ip) {
  const route = `${req.method} ${url.pathname}`;

  if (route === "POST /api/join") {
    if (blocked(ip)) return fail(res, 429, "Too many tries. Wait ten minutes and try again.");
    const body = JSON.parse(await readBody(req, 8192) || "{}");
    if (!sameText(normalise(body.code), normalise(FAMILY_CODE))) {
      recordFailure(ip);
      return fail(res, 403, "That's not the family code.");
    }
    const name = clean(body.name, 30);
    if (!name) return fail(res, 400, "A name is needed.");
    if (db.members.length >= 12) return fail(res, 400, "This family is full.");
    const token = crypto.randomBytes(32).toString("hex");
    const member = {
      id: crypto.randomUUID(), name, role: body.role === "kid" ? "kid" : "adult",
      avatar: clean(body.avatar, 8) || "🙂", joinedAt: Date.now(), lastSeen: Date.now(), tokenHash: hashToken(token),
    };
    db.members.push(member);
    save();
    return json(res, 200, { member: publicMember(member), token });
  }

  // A second device joins as someone who's already in the family, using a code from their first device.
  if (route === "POST /api/join/device") {
    if (blocked(ip)) return fail(res, 429, "Too many tries. Wait ten minutes and try again.");
    const body = JSON.parse(await readBody(req, 8192) || "{}");
    const code = String(body.code || "").replace(/\D/g, "");
    const link = db.links.find((l) => l.expires > Date.now() && sameText(l.code, code));
    const member = link && db.members.find((m) => m.id === link.member);
    if (!member) {
      recordFailure(ip);
      return fail(res, 403, "That code isn't right, or it has run out. Get a new one on the other device.");
    }
    db.links = db.links.filter((l) => l !== link);
    const token = crypto.randomBytes(32).toString("hex");
    member.extraTokens = [...(member.extraTokens || []), hashToken(token)].slice(-4);
    save();
    return json(res, 200, { member: publicMember(member), token });
  }

  const me = memberFor(req);
  if (!me) return fail(res, 401, "Join the family again from Settings.");
  me.lastSeen = Date.now();

  if (url.pathname === "/api/link" || url.pathname.startsWith("/api/screen")) return handleScreen(req, res, url, me);

  if (route === "PUT /api/me") {
    const body = JSON.parse(await readBody(req, 8192) || "{}");
    if (clean(body.name, 30)) me.name = clean(body.name, 30);
    if (clean(body.avatar, 8)) me.avatar = clean(body.avatar, 8);
    // The phone's address for push notifications, as Apple issued it.
    if (typeof body.pushToken === "string" && /^[0-9a-f]{32,200}$/i.test(body.pushToken)) {
      const device = clean(body.device, 40);
      if (device) {
        me.pushTokens = me.pushTokens || {};
        me.pushTokens[device] = body.pushToken.toLowerCase();
      } else {
        me.pushToken = body.pushToken.toLowerCase();
      }
    }
    save();
    return json(res, 200, { member: publicMember(me) });
  }

  if (route === "DELETE /api/me") {
    db.members = db.members.filter((m) => m.id !== me.id);
    delete db.days[me.id];
    db.cheers = db.cheers.filter((c) => c.from !== me.id && c.to !== me.id);
    delete db.kids[me.id];
    for (const request of (db.screen[me.id] || {}).requests || []) {
      try { fs.unlinkSync(evidencePath(request.id)); } catch { /* no photo kept */ }
    }
    delete db.screen[me.id];
    delete db.payouts[me.id];
    db.challenges = db.challenges.filter((c) => c.to !== me.id);
    save();
    return json(res, 200, { ok: true });
  }

  // A kid's phone reports how their quests, points and pocket money are going.
  if (route === "PUT /api/kid") {
    if (me.role !== "kid") return fail(res, 403, "Only a kid's phone sends this.");
    const body = JSON.parse(await readBody(req, 32768) || "{}");
    const previous = db.kids[me.id];
    const summary = kidSummary(body, previous);
    summary.levelIsNew = Boolean(previous && summary.level > previous.level);
    announceWins(me, summary);
    delete summary.levelIsNew;
    db.kids[me.id] = summary;
    save();
    return json(res, 200, { ok: true });
  }

  const dayMatch = url.pathname.match(/^\/api\/days\/(\d{4}-\d{2}-\d{2})$/);
  if (req.method === "PUT" && dayMatch) {
    const body = JSON.parse(await readBody(req, 8192) || "{}");
    const mine = (db.days[me.id] = db.days[me.id] || {});
    mine[dayMatch[1]] = {
      score: number(body.score, 0, 100),
      steps: number(body.steps, 0, 200000),
      activeMinutes: number(body.activeMinutes, 0, 1440),
      points: number(body.points, 0, 1000),
      streak: number(body.streak, 0, 10000),
      headline: clean(body.headline, 80),
      updatedAt: Date.now(),
    };
    // Keep about a year per person, so long family goals can be added up.
    const keep = Object.keys(mine).sort().slice(-400);
    for (const day of Object.keys(mine)) if (!keep.includes(day)) delete mine[day];
    save();
    return json(res, 200, { ok: true });
  }

  if (route === "GET /api/family") {
    const since = new Date(Date.now() - 15 * 86400000).toISOString().slice(0, 10);
    const days = {};
    for (const m of db.members) {
      days[m.id] = Object.fromEntries(Object.entries(db.days[m.id] || {}).filter(([day]) => day >= since));
    }
    save();
    const out = { me: me.id, members: db.members.map(publicMember), days, cheers: db.cheers.slice(-60), quest: questProgress() };
    if (me.role === "adult") {
      // Grown-ups see how each kid's game is going; kids only ever see their own challenges and pay.
      out.kids = Object.fromEntries(db.members.filter((m) => m.role === "kid" && db.kids[m.id]).map((m) => {
        const { told, ...summary } = db.kids[m.id];
        const paid = (db.payouts[m.id] || []).some((p) => p.weekStart === summary.lastWeekStart);
        return [m.id, { ...summary, lastWeekPaid: summary.lastWeekPaid || paid }];
      }));
      out.challenges = recentChallenges();
    } else {
      out.challenges = recentChallenges().filter((c) => c.to === me.id);
      out.payouts = (db.payouts[me.id] || []).slice(-12);
    }
    return json(res, 200, out);
  }

  // A grown-up sets a kid a challenge for the day, with bonus points for doing it.
  if (route === "POST /api/challenges") {
    if (me.role !== "adult") return fail(res, 403, "A grown-up sets challenges.");
    const body = JSON.parse(await readBody(req, 8192) || "{}");
    const to = db.members.find((m) => m.id === body.to && m.role === "kid");
    if (!to) return fail(res, 400, "Pick one of the kids.");
    const title = clean(body.title, 60);
    if (!title) return fail(res, 400, "A challenge needs a name.");
    const kind = ["steps", "active", "points", "custom"].includes(body.kind) ? body.kind : "custom";
    const day = validDay(body.day) ? body.day : new Date().toISOString().slice(0, 10);
    if (recentChallenges().filter((c) => c.to === to.id && c.day === day).length >= 3) {
      return fail(res, 400, `${to.name} already has three challenges for that day.`);
    }
    const challenge = {
      id: crypto.randomUUID(), from: me.id, to: to.id, title, emoji: clean(body.emoji, 8) || "🎯", kind,
      target: kind === "custom" ? 0 : number(body.target, 1, 200000), bonus: number(body.bonus, 1, 5) || 1,
      day, createdAt: Date.now(), doneAt: null,
    };
    db.challenges.push(challenge);
    save();
    push(to, `${challenge.emoji} ${me.name} set you a challenge!`, `${title} — worth ${challenge.bonus} bonus point${challenge.bonus === 1 ? "" : "s"}.`);
    return json(res, 200, { challenge });
  }

  const challengeMatch = url.pathname.match(/^\/api\/challenges\/([0-9a-f-]{36})(\/done)?$/);
  if (challengeMatch) {
    const challenge = recentChallenges().find((c) => c.id === challengeMatch[1]);
    if (!challenge) return fail(res, 404, "That challenge has gone.");
    if (req.method === "POST" && challengeMatch[2]) {
      if (challenge.to !== me.id) return fail(res, 403, "That's someone else's challenge.");
      if (!challenge.doneAt) {
        challenge.doneAt = Date.now();
        save();
        for (const adult of adults()) push(adult, `${challenge.emoji} ${me.name} did it!`, `"${challenge.title}" is done. Send a cheer!`);
      }
      return json(res, 200, { challenge });
    }
    if (req.method === "DELETE" && !challengeMatch[2]) {
      if (me.role !== "adult") return fail(res, 403, "A grown-up sets challenges.");
      db.challenges = db.challenges.filter((c) => c.id !== challenge.id);
      save();
      return json(res, 200, { ok: true });
    }
  }

  // A grown-up records that a week's pocket money has been paid; it then shows on the kid's phone.
  const paidMatch = url.pathname.match(/^\/api\/kids\/([0-9a-f-]{36})\/paid$/);
  if (req.method === "POST" && paidMatch) {
    if (me.role !== "adult") return fail(res, 403, "Grown-ups only.");
    const kid = db.members.find((m) => m.id === paidMatch[1] && m.role === "kid");
    if (!kid) return fail(res, 404, "Not found");
    const body = JSON.parse(await readBody(req, 8192) || "{}");
    if (!validDay(body.weekStart)) return fail(res, 400, "Which week?");
    const list = (db.payouts[kid.id] = db.payouts[kid.id] || []);
    if (!list.some((p) => p.weekStart === body.weekStart)) {
      const payout = { weekStart: body.weekStart, points: number(body.points, 0, 10000), amount: money(body.amount), at: Date.now(), by: me.id };
      list.push(payout);
      db.payouts[kid.id] = list.slice(-60);
      save();
      push(kid, "💰 Pocket money paid!", `${me.name} paid $${payout.amount.toFixed(2)} for ${payout.points} points. Nice work.`);
    }
    return json(res, 200, { ok: true });
  }

  if (route === "PUT /api/quest") {
    if (me.role !== "adult") return fail(res, 403, "A grown-up sets the family goal.");
    const body = JSON.parse(await readBody(req, 8192) || "{}");
    const title = clean(body.title, 60);
    const km = Number(body.km);
    if (!title || !Number.isFinite(km) || km < 1 || km > 40000) return fail(res, 400, "A goal needs a name and a distance in km.");
    db.quest = {
      id: crypto.randomUUID(), title, km: Math.round(km), emoji: clean(body.emoji, 8) || "🏁",
      startDay: validDay(body.startDay) ? body.startDay : new Date().toISOString().slice(0, 10),
      createdBy: me.id, completedAt: null,
    };
    save();
    return json(res, 200, { quest: questProgress() });
  }

  if (route === "DELETE /api/quest") {
    if (me.role !== "adult") return fail(res, 403, "A grown-up sets the family goal.");
    db.quest = null;
    save();
    return json(res, 200, { ok: true });
  }

  if (route === "POST /api/cheers") {
    const body = JSON.parse(await readBody(req, 8192) || "{}");
    const to = db.members.find((m) => m.id === body.to);
    if (!to || to.id === me.id) return fail(res, 400, "Pick someone else in the family.");
    // Kids can only send the preset reactions; no free text between phones for them.
    const text = me.role === "kid" ? "" : clean(body.text, 120);
    const cheer = { id: crypto.randomUUID(), from: me.id, to: to.id, emoji: clean(body.emoji, 8) || "👏", text, at: Date.now() };
    const recent = db.cheers.filter((c) => c.from === me.id && Date.now() - c.at < 3600000).length;
    if (recent >= 30) return fail(res, 429, "That's a lot of cheering. Try again later.");
    db.cheers.push(cheer);
    db.cheers = db.cheers.slice(-300);
    save();
    push(to, `${me.name} sent you ${cheer.emoji}`, cheer.text || "Open Spotter to see how the family's going.");
    return json(res, 200, { cheer });
  }

  if (route === "GET /api/usage") {
    if (me.role !== "adult") return fail(res, 403, "Grown-ups only.");
    const month = monthOf(Date.now());
    const rows = db.members.map((m) => {
      const used = db.usage.filter((u) => u.member === m.id && monthOf(u.at) === month);
      const byFeature = {};
      for (const u of used) {
        const row = (byFeature[u.feature] = byFeature[u.feature] || { requests: 0, cost: 0 });
        row.requests += 1;
        row.cost += cost(u);
      }
      return {
        id: m.id, name: m.name, role: m.role, requests: used.length,
        cost: used.reduce((sum, u) => sum + cost(u), 0), limit: AI_LIMIT[m.role] ?? AI_LIMIT.adult, features: byFeature,
      };
    });
    return json(res, 200, { month, members: rows });
  }

  if (route === "POST /api/ai/messages") return relay(req, res, me);

  return fail(res, 404, "Not found");
}

/** Passes a request to Claude using the family's key, which never leaves the server. */
async function relay(req, res, me) {
  if (!CLAUDE_KEY) return fail(res, 503, "The AI coach isn't set up on the family server.");
  const limit = AI_LIMIT[me.role] ?? AI_LIMIT.adult;
  if (spentThisMonth(me.id) >= limit) {
    return fail(res, 402, `This month's AI allowance ($${limit}) is used up. It resets on the 1st.`);
  }
  let body;
  try {
    body = JSON.parse(await readBody(req, 30 * 1024 * 1024));
  } catch {
    return fail(res, 400, "That request couldn't be read.");
  }
  if (!ALLOWED_MODELS.has(body.model)) return fail(res, 400, "That model isn't available here.");
  body.stream = true;
  body.max_tokens = Math.min(Number(body.max_tokens) || 16000, 32000);
  const feature = clean(req.headers["x-spotter-feature"], 40) || "Other";

  const headers = { "content-type": "application/json", "x-api-key": CLAUDE_KEY, "anthropic-version": "2026-10-21" };
  const beta = String(req.headers["anthropic-beta"] || "");
  if (/^[a-z0-9,\- ]{1,200}$/.test(beta)) headers["anthropic-beta"] = beta;

  let upstream;
  try {
    upstream = await fetch(ANTHROPIC_URL, { method: "POST", headers, body: JSON.stringify(body) });
  } catch {
    return fail(res, 502, "Couldn't reach the AI coach. Try again.");
  }
  res.writeHead(upstream.status, {
    "Content-Type": upstream.headers.get("content-type") || "application/json",
    "Cache-Control": "no-store",
  });
  if (!upstream.body) return res.end();

  // Pass the stream straight through, reading the token counts as they go by.
  const usage = { input: 0, output: 0 };
  const decoder = new TextDecoder();
  let pending = "";
  try {
    for await (const chunk of upstream.body) {
      res.write(chunk);
      pending += decoder.decode(chunk, { stream: true });
      const lines = pending.split("\n");
      pending = lines.pop();
      for (const line of lines) {
        if (!line.startsWith("data:")) continue;
        try {
          const event = JSON.parse(line.slice(5));
          if (event.type === "message_start" && event.message && event.message.usage) {
            const u = event.message.usage;
            usage.input = (u.input_tokens || 0) + (u.cache_creation_input_tokens || 0) + (u.cache_read_input_tokens || 0);
          }
          if (event.type === "message_delta" && event.usage && event.usage.output_tokens) usage.output = event.usage.output_tokens;
        } catch {
          // Not JSON (a keep-alive, say): nothing to count.
        }
      }
    }
  } catch {
    // The phone or Claude went away mid-answer; record what was used so far.
  }
  res.end();
  if (usage.input + usage.output > 0) {
    db.usage.push({ member: me.id, at: Date.now(), feature, input: usage.input, output: usage.output });
    const cutoff = Date.now() - 400 * 86400000;
    db.usage = db.usage.filter((u) => u.at >= cutoff);
    save();
  }
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, "http://localhost");
  const host = req.headers.host || "localhost";
  const ip = String(req.headers["fly-client-ip"] || req.socket.remoteAddress || "unknown");
  try {
    if (req.method === "GET" && url.pathname === "/healthz") return send(res, 200, "text/plain", "ok");

    if (req.method === "PUT" && url.pathname === "/admin/build") {
      if (!FAMILY_CODE) return send(res, 503, "text/plain", "Not set up");
      return receiveBuild(req, res, url);
    }

    if (url.pathname.startsWith("/api/")) {
      if (!FAMILY_CODE) return fail(res, 503, "The family code hasn't been set up yet.");
      return await handleApi(req, res, url, ip);
    }

    if (!FAMILY_CODE) return send(res, 503, "text/html; charset=utf-8", page("Spotter", "<h1>Spotter</h1><p>The family code hasn't been set up yet.</p>"));

    if (req.method === "GET" && (url.pathname === "/" || url.pathname === "/install")) {
      return send(res, 200, "text/html; charset=utf-8", codeForm());
    }

    if (req.method === "POST" && url.pathname === "/install") {
      if (blocked(ip)) return send(res, 429, "text/html; charset=utf-8", codeForm("Too many tries. Wait ten minutes and try again."));
      const form = new URLSearchParams(await readBody(req));
      if (!sameText(normalise(form.get("code")), normalise(FAMILY_CODE))) {
        recordFailure(ip);
        return send(res, 403, "text/html; charset=utf-8", codeForm("That's not the family code."));
      }
      return send(res, 200, "text/html; charset=utf-8", installPage(host));
    }

    const download = url.pathname.match(/^\/d\/([0-9a-f]{32})\/(manifest\.plist|Spotter\.ipa)$/);
    if (req.method === "GET" && download) {
      if (!sameText(download[1], downloadToken())) return send(res, 404, "text/plain", "Not found");
      if (download[2] === "manifest.plist") return send(res, 200, "text/xml; charset=utf-8", manifestPlist(host));
      if (!fs.existsSync(IPA)) return send(res, 404, "text/plain", "Not found");
      const size = fs.statSync(IPA).size;
      res.writeHead(200, { "Content-Type": "application/octet-stream", "Content-Length": size, "Cache-Control": "no-store" });
      return fs.createReadStream(IPA).pipe(res);
    }

    return send(res, 404, "text/plain", "Not found");
  } catch (error) {
    if (res.headersSent) return res.end();
    return send(res, 400, "text/plain", "Bad request");
  }
});

server.listen(PORT, () => console.log(`Spotter family server listening on ${PORT}`));
