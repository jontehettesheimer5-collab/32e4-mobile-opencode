// Local Code sites: serves websites the agent saved in /workspace/sites/<name> publicly at
// /<name>/ and passes every other request (API, events, terminals) to the agent server.
// A site whose folder holds a .lc-ai file may also ask the server's AI model through
// POST /lc/ai; that is off for every other site and rate limited.
// Usage: node lc-sites.mjs [listenPort] [agentPort] [sitesDir]
import http from 'node:http';
import net from 'node:net';
import fs from 'node:fs';
import path from 'node:path';

const PORT = Number(process.argv[2] || 4096);
const AGENT = Number(process.argv[3] || 4097);
const ROOT = path.resolve(process.argv[4] || '/workspace/sites');
const NAME = /^[a-z0-9][a-z0-9-]{0,47}$/;
// First path segments the agent server uses itself; a site can never take them over.
const RESERVED = new Set(['api', 'agent', 'app', 'assets', 'auth', 'command', 'config', 'doc', 'event',
  'experimental', 'file', 'find', 'formatter', 'global', 'instance', 'log', 'lsp', 'mcp', 'path',
  'permission', 'project', 'provider', 'pty', 'question', 'session', 'skill', 'sync', 'tui', 'vcs', 'lc']);
const TYPES = {
  html: 'text/html; charset=utf-8', htm: 'text/html; charset=utf-8', css: 'text/css; charset=utf-8',
  js: 'text/javascript; charset=utf-8', mjs: 'text/javascript; charset=utf-8', json: 'application/json',
  svg: 'image/svg+xml', png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', gif: 'image/gif',
  webp: 'image/webp', avif: 'image/avif', ico: 'image/x-icon', woff: 'font/woff', woff2: 'font/woff2',
  ttf: 'font/ttf', otf: 'font/otf', mp4: 'video/mp4', webm: 'video/webm', mp3: 'audio/mpeg',
  wav: 'audio/wav', ogg: 'audio/ogg', txt: 'text/plain; charset=utf-8', xml: 'application/xml',
  pdf: 'application/pdf', webmanifest: 'application/manifest+json', wasm: 'application/wasm',
};

function siteFor(url) {
  const seg = url.split('?')[0].split('/')[1] || '';
  if (!NAME.test(seg) || RESERVED.has(seg)) return null;
  const dir = path.join(ROOT, seg);
  try { return fs.statSync(dir).isDirectory() ? seg : null } catch { return null }
}

function send(res, status, body, type = 'text/plain; charset=utf-8', extra = {}) {
  res.writeHead(status, { 'content-type': type, 'cache-control': 'no-cache', 'x-content-type-options': 'nosniff', ...extra });
  res.end(body);
}

function serveSite(req, res, name) {
  if (req.method !== 'GET' && req.method !== 'HEAD') return send(res, 405, 'Method not allowed');
  const [rawPath, query] = req.url.split('?');
  let rel;
  try { rel = decodeURIComponent(rawPath).slice(name.length + 1) } catch { return send(res, 400, 'Bad path') }
  if (rel === '') return send(res, 301, '', undefined, { location: `/${name}/${query ? '?' + query : ''}` });
  const parts = rel.split('/').filter(Boolean);
  if (parts.some((p) => p.startsWith('.') || p.includes('\\'))) return send(res, 404, 'Not found');
  const base = fs.realpathSync(path.join(ROOT, name));
  let file = path.join(base, ...parts);
  try {
    file = fs.realpathSync(file);
    if (fs.statSync(file).isDirectory()) file = fs.realpathSync(path.join(file, 'index.html'));
  } catch { return send(res, 404, 'Not found') }
  if (file !== base && !file.startsWith(base + path.sep)) return send(res, 404, 'Not found');
  let stat;
  try { stat = fs.statSync(file) } catch { return send(res, 404, 'Not found') }
  if (!stat.isFile()) return send(res, 404, 'Not found');
  const ext = path.extname(file).slice(1).toLowerCase();
  res.writeHead(200, {
    'content-type': TYPES[ext] || 'application/octet-stream', 'content-length': stat.size,
    'cache-control': 'no-cache', 'x-content-type-options': 'nosniff', 'referrer-policy': 'same-origin',
  });
  if (req.method === 'HEAD') return res.end();
  fs.createReadStream(file).on('error', () => res.destroy()).pipe(res);
}

function proxy(req, res) {
  const up = http.request({ host: '127.0.0.1', port: AGENT, method: req.method, path: req.url, headers: req.headers }, (r) => {
    res.writeHead(r.statusCode || 502, r.headers);
    r.pipe(res);
  });
  up.on('error', () => { if (!res.headersSent) send(res, 502, 'Local Code is starting, try again in a moment'); else res.destroy() });
  req.on('aborted', () => up.destroy());
  res.on('close', () => up.destroy());
  req.pipe(up);
}


// ---------- site AI: POST /lc/ai {messages:[{role,content}], system?} -> {reply} ----------
const AI_AGENT = 'site-ai';
const AI_DIR = process.env.LC_SITE_AI_DIR || '/workspace/.localcode/site-ai';
const AUTH = 'Basic ' + Buffer.from(`${process.env.OPENCODE_SERVER_USERNAME || 'opencode'}:${process.env.OPENCODE_SERVER_PASSWORD || ''}`).toString('base64');
const LIMITS = { perMinute: 10, perDay: 200, allDay: 2000, running: 3 };
const hits = new Map();
let day = '', dayTotal = 0, running = 0;

function allowed(ip) {
  const now = Date.now(), today = new Date().toISOString().slice(0, 10);
  if (today !== day) { day = today; dayTotal = 0; hits.clear() }
  const h = hits.get(ip) || { minute: [], day: 0 };
  h.minute = h.minute.filter((t) => now - t < 60_000);
  if (h.minute.length >= LIMITS.perMinute || h.day >= LIMITS.perDay || dayTotal >= LIMITS.allDay) return false;
  h.minute.push(now); h.day++; dayTotal++; hits.set(ip, h);
  if (hits.size > 10_000) hits.delete(hits.keys().next().value);
  return true;
}

// The calling page must be one of this server's own sites with the AI switched on.
function aiSite(req) {
  const host = req.headers.host || '';
  let page;
  try { page = new URL(req.headers.referer || '') } catch { return null }
  if (page.host !== host) return null;
  if (req.headers.origin) { try { if (new URL(req.headers.origin).host !== host) return null } catch { return null } }
  const name = page.pathname.split('/')[1] || '';
  if (!NAME.test(name) || RESERVED.has(name)) return null;
  return fs.existsSync(path.join(ROOT, name, '.lc-ai')) ? name : null;
}

function agent(method, url, body) {
  return new Promise((resolve, reject) => {
    const data = body === undefined ? null : Buffer.from(JSON.stringify(body));
    const r = http.request({ host: '127.0.0.1', port: AGENT, method, path: url, timeout: 120_000,
      headers: { authorization: AUTH, ...(data ? { 'content-type': 'application/json', 'content-length': data.length } : {}) } }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const text = Buffer.concat(chunks).toString('utf8');
        if ((res.statusCode || 500) >= 300) return reject(new Error(`agent ${res.statusCode}`));
        try { resolve(text ? JSON.parse(text) : null) } catch { resolve(null) }
      });
    });
    r.on('timeout', () => r.destroy(new Error('timeout')));
    r.on('error', reject);
    if (data) r.write(data);
    r.end();
  });
}

function readJson(req, max) {
  return new Promise((resolve) => {
    let size = 0; const chunks = [];
    req.on('data', (c) => { size += c.length; if (size > max) { req.destroy(); resolve(null) } else chunks.push(c) });
    req.on('end', () => { try { resolve(JSON.parse(Buffer.concat(chunks).toString('utf8'))) } catch { resolve(null) } });
    req.on('error', () => resolve(null));
  });
}

async function siteAi(req, res) {
  const json = (status, obj) => send(res, status, JSON.stringify(obj), 'application/json');
  if (req.method !== 'POST') return json(405, { error: 'Use POST' });
  const site = aiSite(req);
  if (!site) return json(403, { error: 'AI is not switched on for this page' });
  const ip = String(req.headers['x-forwarded-for'] || req.socket.remoteAddress || '').split(',')[0].trim();
  if (!allowed(ip)) return json(429, { error: 'Too many requests, try again later' });
  const body = await readJson(req, 64_000);
  const msgs = Array.isArray(body?.messages) ? body.messages.slice(-30) : null;
  if (!msgs || !msgs.length) return json(400, { error: 'Send messages: [{role, content}]' });
  const lines = [];
  for (const m of msgs) {
    if (typeof m?.content !== 'string' || !m.content.trim()) continue;
    lines.push(`${m.role === 'assistant' ? 'Assistant' : 'Visitor'}: ${m.content.slice(0, 4000)}`);
  }
  if (!lines.length) return json(400, { error: 'Messages are empty' });
  if (running >= LIMITS.running) return json(429, { error: 'Busy, try again in a moment' });
  const role = typeof body.system === 'string' ? body.system.slice(0, 2000) : '';
  const text = (role ? `What the site owner wants from you:\n${role}\n\n` : '')
    + (lines.length > 1 ? `Conversation so far:\n${lines.join('\n')}\n\nReply to the visitor's last message.` : lines[0].replace(/^Visitor: /, ''));
  running++;
  const dir = encodeURIComponent(AI_DIR);
  let id = null;
  try {
    const s = await agent('POST', `/session?directory=${dir}`, { title: `site ${site}` });
    id = s?.id;
    if (!id) throw new Error('no session');
    const out = await agent('POST', `/session/${id}/message?directory=${dir}`, { agent: AI_AGENT, parts: [{ type: 'text', text }] });
    const reply = (out?.parts || []).filter((p) => p.type === 'text' && !p.synthetic).map((p) => p.text).join('').trim();
    if (!reply) throw new Error('empty reply');
    json(200, { reply });
  } catch {
    json(502, { error: 'The AI could not answer, try again' });
  } finally {
    running--;
    if (id) agent('DELETE', `/session/${id}?directory=${dir}`).catch(() => {});
  }
}

const server = http.createServer((req, res) => {
  if ((req.url || '').split('?')[0] === '/lc/ai') return void siteAi(req, res);
  const name = siteFor(req.url || '/');
  if (name) serveSite(req, res, name); else proxy(req, res);
});

// WebSockets (terminals) go straight through to the agent server.
server.on('upgrade', (req, socket, head) => {
  const up = net.connect(AGENT, '127.0.0.1', () => {
    let raw = `${req.method} ${req.url} HTTP/${req.httpVersion}\r\n`;
    for (let i = 0; i < req.rawHeaders.length; i += 2) raw += `${req.rawHeaders[i]}: ${req.rawHeaders[i + 1]}\r\n`;
    up.write(raw + '\r\n');
    if (head?.length) up.write(head);
    up.pipe(socket); socket.pipe(up);
  });
  up.on('error', () => socket.destroy());
  socket.on('error', () => up.destroy());
});

server.requestTimeout = 0;
server.headersTimeout = 60_000;
fs.mkdirSync(ROOT, { recursive: true });
try { fs.mkdirSync(AI_DIR, { recursive: true }) } catch {}
server.listen(PORT, '0.0.0.0', () => console.log(`Local Code sites on :${PORT}, agent on :${AGENT}, sites in ${ROOT}`));
