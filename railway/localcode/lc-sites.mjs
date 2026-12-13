// Local Code sites: serves websites the agent saved in /workspace/sites/<name> publicly at
// /<name>/ and passes every other request (API, events, terminals) to the agent server.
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
    'cache-control': 'no-cache', 'x-content-type-options': 'nosniff', 'referrer-policy': 'no-referrer',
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

const server = http.createServer((req, res) => {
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
server.listen(PORT, '0.0.0.0', () => console.log(`Local Code sites on :${PORT}, agent on :${AGENT}, sites in ${ROOT}`));
