// Pitch Party install page. No dependencies: plain Node.
//
// Lets family members who can't use TestFlight (children under 13) install the iPhone microphone
// app straight from a web page, after entering the family code. The app file never has a guessable
// address: its download path contains a token derived from the family code.
//
// The Pitch Party Install workflow builds the app and deploys it together with this server, so
// the app file sits next to this script in dist/.
//
// Configuration (environment):
//   FAMILY_CODE  the passphrase the family shares (the same SPOTTER_FAMILY_CODE secret Spotter uses)
//   PORT         defaults to 8080
//   DIST_DIR     where PitchParty.ipa and meta.json live (defaults to ./dist)

const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const relay = require("./relay");

const PORT = Number(process.env.PORT || 8080);
const FAMILY_CODE = (process.env.FAMILY_CODE || "").trim();
const DIST = process.env.DIST_DIR || path.join(__dirname, "dist");
const IPA = path.join(DIST, "PitchParty.ipa");

function meta() {
  try {
    return JSON.parse(fs.readFileSync(path.join(DIST, "meta.json"), "utf8"));
  } catch {
    return {};
  }
}

/** The download token: unguessable without the family code, and changes if the code changes. */
function downloadToken() {
  return crypto.createHmac("sha256", FAMILY_CODE).update("pitchparty-install").digest("hex").slice(0, 32);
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

function send(res, status, type, body) {
  res.writeHead(status, { "Content-Type": type, "Cache-Control": "no-store" });
  res.end(body);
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
  .button { display: block; text-align: center; text-decoration: none; font-weight: 600; width: 100%; box-sizing: border-box; border: 0; padding: 15px; margin-top: 12px; border-radius: 14px; background: #b0257f; color: #fff; font-size: 17px; }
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
  return page("Install Pitch Party", `
<h1>Pitch Party</h1>
<p>Enter the family code to install the microphone app on this iPhone.</p>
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
  return page("Install Pitch Party", `
<h1>Pitch Party</h1>
<p class="muted">${version}${built}</p>
${fs.existsSync(IPA) ? `<a class="button" href="${escapeHtml(link)}">Install on this iPhone</a>` : `<p class="error">No build has been published yet.</p>`}
<div class="card">
<ol>
  <li>Tap <b>Install on this iPhone</b>, then <b>Install</b>.</li>
  <li>Go to the Home Screen. Pitch Party appears and finishes downloading in a minute or so.</li>
  <li>Open it and allow the microphone and local network. It finds the Apple TV by itself.</li>
</ol>
</div>
<p class="muted">To update later, come back to this page and tap Install again.</p>
<p class="muted">If it says "Unable to install", this iPhone hasn't been registered for the app yet, or Screen Time is blocking app installs.</p>`);
}

function manifestPlist(host) {
  const info = meta();
  const url = `https://${host}/d/${downloadToken()}/PitchParty.ipa`;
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
        <key>title</key><string>Pitch Party</string>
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

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, "http://localhost");
  const host = req.headers.host || "localhost";
  const ip = String(req.headers["fly-client-ip"] || req.socket.remoteAddress || "unknown");
  const html = "text/html; charset=utf-8";
  try {
    if (req.method === "GET" && url.pathname === "/healthz") return send(res, 200, "text/plain", "ok");

    // The guests' microphone page. Open to anyone with the link: it's no use without a room code from the TV.
    if (req.method === "GET" && url.pathname === "/join") return send(res, 200, html, fs.readFileSync(path.join(__dirname, "guest.html"), "utf8"));

    if (!FAMILY_CODE) return send(res, 503, html, page("Pitch Party", "<h1>Pitch Party</h1><p>The family code hasn't been set up yet.</p>"));

    if (req.method === "GET" && (url.pathname === "/" || url.pathname === "/install")) {
      return send(res, 200, html, codeForm());
    }

    if (req.method === "POST" && url.pathname === "/install") {
      if (blocked(ip)) return send(res, 429, html, codeForm("Too many tries. Wait ten minutes and try again."));
      const form = new URLSearchParams(await readBody(req));
      if (!sameText(normalise(form.get("code")), normalise(FAMILY_CODE))) {
        recordFailure(ip);
        return send(res, 403, html, codeForm("That's not the family code."));
      }
      return send(res, 200, html, installPage(host));
    }

    const download = url.pathname.match(/^\/d\/([0-9a-f]{32})\/(manifest\.plist|PitchParty\.ipa)$/);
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

server.on("upgrade", (req, socket) => {
  try {
    if (!relay.upgrade(req, socket)) socket.destroy();
  } catch {
    socket.destroy();
  }
});

server.listen(PORT, () => console.log(`Pitch Party install server listening on ${PORT}`));
