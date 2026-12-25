// Pitch Party guest relay. No dependencies: a small WebSocket server on plain Node.
//
// A guest sings from a web page, and a web page can't talk to the Apple TV directly. So the Apple TV
// and each guest's page both connect here, and this passes their messages across. A room code, shown
// on the TV as a QR code, pairs them. Nothing is stored: only notes, names and scores pass through.
//
//   /relay/host?room=CODE    the Apple TV. Receives {"from": id, "data": text} and {"from": id, "gone": true};
//                            sends {"to": id, "data": text}.
//   /relay/guest?room=CODE   a guest's page. Sends and receives the game's own messages, one per frame.

const crypto = require("node:crypto");

const ROOM = /^[A-Z0-9]{4,8}$/;
const MAX_ROOMS = 200;
const MAX_GUESTS = 8;
const MAX_FRAME = 8192;
/** Messages a guest may send each second (notes arrive about 50 times a second). */
const GUEST_RATE = 200;

const rooms = new Map(); // code → { host: peer | null, guests: Map(id → peer) }

function frame(opcode, payload) {
  const length = payload.length;
  const head = length < 126 ? Buffer.from([0x80 | opcode, length]) : Buffer.from([0x80 | opcode, 126, length >> 8, length & 0xff]);
  return Buffer.concat([head, payload]);
}

/** Wraps a socket that has finished the WebSocket handshake. */
function peer(socket, onText, onClose) {
  let pending = Buffer.alloc(0);
  let open = true;
  const self = {
    send(text) {
      const payload = Buffer.from(text, "utf8");
      if (open && payload.length <= 60000) socket.write(frame(1, payload));
    },
    ping() {
      if (open) socket.write(frame(9, Buffer.alloc(0)));
    },
    close(code = 1000) {
      if (!open) return;
      open = false;
      try {
        socket.end(frame(8, Buffer.from([code >> 8, code & 0xff])));
      } catch {}
      onClose();
    },
  };
  socket.on("data", (chunk) => {
    pending = Buffer.concat([pending, chunk]);
    while (open && pending.length >= 2) {
      const fin = pending[0] & 0x80;
      const opcode = pending[0] & 0x0f;
      const masked = pending[1] & 0x80;
      let length = pending[1] & 0x7f;
      let offset = 2;
      if (length === 126) {
        if (pending.length < 4) return;
        length = pending.readUInt16BE(2);
        offset = 4;
      } else if (length === 127) {
        return self.close(1009);
      }
      // Browsers and the Apple TV always mask what they send, and nothing here needs split messages.
      if (!masked || !fin || length > MAX_FRAME) return self.close(1002);
      if (pending.length < offset + 4 + length) return;
      const mask = pending.subarray(offset, offset + 4);
      const payload = Buffer.from(pending.subarray(offset + 4, offset + 4 + length));
      for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i & 3];
      pending = pending.subarray(offset + 4 + length);
      if (opcode === 1) onText(payload.toString("utf8"));
      else if (opcode === 8) return self.close(1000);
      else if (opcode === 9) socket.write(frame(10, payload));
    }
    if (pending.length > MAX_FRAME * 4) self.close(1009);
  });
  socket.on("close", () => self.close());
  socket.on("error", () => self.close());
  return self;
}

function refuse(socket, status) {
  socket.end(`HTTP/1.1 ${status}\r\nConnection: close\r\n\r\n`);
}

/** Handles an HTTP upgrade request. Returns false if the path isn't the relay's. */
function upgrade(req, socket) {
  const url = new URL(req.url, "http://localhost");
  const role = url.pathname === "/relay/host" ? "host" : url.pathname === "/relay/guest" ? "guest" : null;
  if (!role) return false;
  const code = String(url.searchParams.get("room") || "").toUpperCase();
  const key = req.headers["sec-websocket-key"];
  if (!ROOM.test(code) || !key || String(req.headers.upgrade || "").toLowerCase() !== "websocket") {
    refuse(socket, "400 Bad Request");
    return true;
  }
  let room = rooms.get(code);
  if (role === "guest" && (!room || !room.host)) {
    refuse(socket, "404 Not Found");
    return true;
  }
  if (role === "guest" && room.guests.size >= MAX_GUESTS) {
    refuse(socket, "503 Service Unavailable");
    return true;
  }
  if (!room) {
    if (rooms.size >= MAX_ROOMS) {
      refuse(socket, "503 Service Unavailable");
      return true;
    }
    room = { host: null, guests: new Map() };
    rooms.set(code, room);
  }

  const accept = crypto.createHash("sha1").update(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64");
  socket.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${accept}\r\n\r\n`);
  socket.setNoDelay(true);

  if (role === "host") {
    const host = peer(
      socket,
      (text) => {
        let message;
        try {
          message = JSON.parse(text);
        } catch {
          return;
        }
        if (message && typeof message.to === "string" && typeof message.data === "string") {
          const guest = room.guests.get(message.to);
          if (guest) guest.send(message.data);
        }
      },
      () => {
        if (room.host !== host) return;
        // The TV has gone: the guests' pages show that and keep trying.
        room.host = null;
        for (const guest of [...room.guests.values()]) guest.close(1001);
        rooms.delete(code);
      },
    );
    // A TV that reconnects takes its room back.
    const old = room.host;
    room.host = host;
    if (old) old.close(1000);
    return true;
  }

  const id = crypto.randomBytes(6).toString("hex");
  let windowStart = Date.now();
  let count = 0;
  const guest = peer(
    socket,
    (text) => {
      const now = Date.now();
      if (now - windowStart >= 1000) {
        windowStart = now;
        count = 0;
      }
      count += 1;
      if (count > GUEST_RATE || text.length > 2000) return;
      if (room.host) room.host.send(JSON.stringify({ from: id, data: text }));
    },
    () => {
      if (room.guests.get(id) !== guest) return;
      room.guests.delete(id);
      if (room.host) room.host.send(JSON.stringify({ from: id, gone: true }));
    },
  );
  room.guests.set(id, guest);
  return true;
}

// Keeps quiet connections from being dropped by anything in between.
setInterval(() => {
  for (const room of rooms.values()) {
    if (room.host) room.host.ping();
    for (const guest of room.guests.values()) guest.ping();
  }
}, 25000).unref();

module.exports = { upgrade };
