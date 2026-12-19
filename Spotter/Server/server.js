// Spotter family server. No dependencies: plain Node.
//
// Three jobs:
//   1. Lets family members who can't use TestFlight (children under 13) install the app straight
//      from a web page, after entering the family code. The app file never has a guessable address:
//      its download path contains a token derived from the family code.
//   2. Family sharing: who's in the family, each person's daily progress, and cheers.
//   3. Relays AI requests to Claude with a key that stays on the server, and counts each person's usage.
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

let db = { members: [], days: {}, cheers: [], usage: [], quest: null, kids: {}, challenges: [], payouts: {} };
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
  return db.members.find((m) => m.tokenHash === hashed) || null;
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

/** Sends one notification. Never throws: a failed push must not break the request that caused it. */
function push(member, title, body) {
  if (!member || !member.pushToken || !APNS.keyId || !APNS.key || !APNS.team || !APNS.topic) return;
  try {
    const client = http2.connect(APNS.host);
    client.on("error", () => {});
    const request = client.request({
      ":method": "POST",
      ":path": `/3/device/${member.pushToken}`,
      authorization: `bearer ${apnsAuth()}`,
      "apns-topic": APNS.topic,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "content-type": "application/json",
    });
    let status = 0;
    let reply = "";
    request.on("response", (headers) => { status = Number(headers[":status"]); });
    request.on("data", (chunk) => { reply += chunk; });
    request.on("end", () => {
      // Apple says the phone no longer accepts this address (app removed, or a new one issued).
      if (status === 410 || /BadDeviceToken|Unregistered/.test(reply)) {
        delete member.pushToken;
        save();
      } else if (status !== 200) {
        console.error("Push not accepted:", status, reply.slice(0, 200));
      }
      client.close();
    });
    request.on("error", () => client.close());
    request.setTimeout(10000, () => { request.close(); client.close(); });
    request.end(JSON.stringify({ aps: { alert: { title, body }, sound: "default" } }));
  } catch (error) {
    console.error("Push failed:", error.message);
  }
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

  const me = memberFor(req);
  if (!me) return fail(res, 401, "Join the family again from Settings.");
  me.lastSeen = Date.now();

  if (route === "PUT /api/me") {
    const body = JSON.parse(await readBody(req, 8192) || "{}");
    if (clean(body.name, 30)) me.name = clean(body.name, 30);
    if (clean(body.avatar, 8)) me.avatar = clean(body.avatar, 8);
    // The phone's address for push notifications, as Apple issued it.
    if (typeof body.pushToken === "string" && /^[0-9a-f]{32,200}$/i.test(body.pushToken)) me.pushToken = body.pushToken.toLowerCase();
    save();
    return json(res, 200, { member: publicMember(me) });
  }

  if (route === "DELETE /api/me") {
    db.members = db.members.filter((m) => m.id !== me.id);
    delete db.days[me.id];
    db.cheers = db.cheers.filter((c) => c.from !== me.id && c.to !== me.id);
    delete db.kids[me.id];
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
