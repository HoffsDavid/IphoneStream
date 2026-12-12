const express = require("express");
const http = require("http");
const os = require("os");
const path = require("path");
const crypto = require("crypto");
const { WebSocketServer } = require("ws");

const PORT = Number(process.env.PORT) || 3000;
const fs = require("fs");

// O código fica salvo em .pair-code para não mudar a cada reinício
// (o app do iPhone recebe o código na hora da compilação).
// Também é possível definir com a variável de ambiente PAIR_CODE.
function loadPairCode() {
  if (process.env.PAIR_CODE) return String(process.env.PAIR_CODE);
  const file = path.join(__dirname, ".pair-code");
  try {
    const saved = fs.readFileSync(file, "utf8").trim();
    if (/^\d{6}$/.test(saved)) return saved;
  } catch {}
  const fresh = String(crypto.randomInt(0, 1000000)).padStart(6, "0");
  try { fs.writeFileSync(file, fresh); } catch {}
  return fresh;
}
const PAIR_CODE = loadPairCode();

const app = express();
const server = http.createServer(app);
const wss = new WebSocketServer({ server, maxPayload: 16 * 1024 * 1024 });

app.use(express.static(path.join(__dirname, "public")));

function isLoopback(addr) {
  return addr === "127.0.0.1" || addr === "::1" || addr === "::ffff:127.0.0.1";
}

function lanAddresses() {
  const out = [];
  for (const list of Object.values(os.networkInterfaces())) {
    for (const i of list || []) {
      if (i.family === "IPv4" && !i.internal) out.push(i.address);
    }
  }
  return out;
}

// O código de pareamento só é entregue a quem acessa do próprio PC.
app.get("/api/info", (req, res) => {
  if (!isLoopback(req.socket.remoteAddress)) {
    return res.status(403).json({ error: "Disponível apenas no próprio PC." });
  }
  res.json({ code: PAIR_CODE, port: PORT, addresses: lanAddresses() });
});

// --- Sinalização -----------------------------------------------------------
// Dois papéis: "source" (iPhone ou página de teste) e "viewer" (painel).
let source = null;
let viewer = null;

const failures = new Map(); // ip -> { count, until }

function blocked(ip) {
  const f = failures.get(ip);
  return f && f.until > Date.now();
}

function registerFailure(ip) {
  const f = failures.get(ip) || { count: 0, until: 0 };
  f.count += 1;
  if (f.count >= 10) {
    f.until = Date.now() + 60_000;
    f.count = 0;
  }
  failures.set(ip, f);
}

function send(socket, data) {
  if (socket && socket.readyState === 1) socket.send(JSON.stringify(data));
}

function announce() {
  const state = { type: "peers", source: !!source, viewer: !!viewer };
  send(source, state);
  send(viewer, state);
  // Quando os dois lados estão presentes, a fonte inicia a negociação.
  if (source && viewer) send(source, { type: "start" });
}

wss.on("connection", (socket, req) => {
  const ip = req.socket.remoteAddress;
  const url = new URL(req.url, "http://localhost");
  const role = url.searchParams.get("role");
  const code = url.searchParams.get("code") || "";

  if (role !== "source" && role !== "viewer") return socket.close(4400, "papel inválido");
  if (blocked(ip)) return socket.close(4429, "muitas tentativas");

  const trusted = role === "viewer" && isLoopback(ip);
  if (!trusted && code !== PAIR_CODE) {
    registerFailure(ip);
    return socket.close(4401, "código incorreto");
  }

  socket.isAlive = true;
  socket.on("pong", () => (socket.isAlive = true));
  socket.on("error", (err) => console.error(`Erro no socket (${role}):`, err.message));

  if (role === "source") {
    if (source) source.close(4000, "substituído");
    source = socket;
    console.log(`Fonte conectada (${ip}).`);
  } else {
    if (viewer) viewer.close(4000, "substituído");
    viewer = socket;
    console.log("Painel conectado.");
  }
  announce();

  socket.on("message", (raw, isBinary) => {
    // Quadros de vídeo H.264 enviados pelo iPhone: repassados ao painel.
    if (isBinary) {
      if (role === "source" && viewer && viewer.readyState === 1 && viewer.bufferedAmount < 8 * 1024 * 1024) {
        viewer.send(raw, { binary: true });
      }
      return;
    }
    let msg;
    try {
      msg = JSON.parse(raw.toString());
    } catch {
      return;
    }
    if (!["offer", "answer", "candidate", "keyframe"].includes(msg.type)) return;
    const target = role === "source" ? viewer : source;
    send(target, msg);
  });

  socket.on("close", () => {
    if (socket === source) {
      source = null;
      console.log("Fonte desconectada.");
    }
    if (socket === viewer) {
      viewer = null;
      console.log("Painel desconectado.");
    }
    announce();
  });
});

setInterval(() => {
  wss.clients.forEach((s) => {
    if (!s.isAlive) return s.terminate();
    s.isAlive = false;
    s.ping();
  });
}, 30_000);

server.listen(PORT, "0.0.0.0", () => {
  console.log("iPhone Screen Stream iniciado.");
  console.log(`Painel (neste PC):   http://localhost:${PORT}`);
  console.log(`Teste sem iPhone:    http://localhost:${PORT}/test-source.html`);
  for (const a of lanAddresses()) console.log(`Endereço para o iPhone: ${a}:${PORT}`);
  console.log(`Código de pareamento: ${PAIR_CODE}`);
});
