// The Mac app's side of the player: the folder of jam tracks through macOS (chosen in a macOS dialog, dropped on the
// window, or the one of last time), its files streamed to the page (jamfile://, with byte ranges, so a track starts at
// once and a 100 MB WAV is never copied through IPC), and audio files the page cannot read - Apple Lossless in .m4a,
// AIFF, CAF - turned into WAV by macOS itself (afconvert, part of the system). The converted WAVs are kept in a
// temporary folder while the app runs (a track is measured, then played, then maybe played again) and removed at the end.
const { execFile } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { Readable } = require('stream');

const SCHEME = 'jamfile';
const AUDIO = /\.(mp3|m4a|m4b|aac|wav|flac|ogg|oga|opus|mp4|webm|aif|aiff|aifc|caf)$/i;
const IMAGE = /\.(jpe?g|png|webp|gif)$/i;
const CONVERTIBLE = /\.(m4a|m4b|mp4|aif|aiff|aifc|caf)$/i;
const TYPES = { mp3: 'audio/mpeg', m4a: 'audio/mp4', m4b: 'audio/mp4', mp4: 'audio/mp4', aac: 'audio/aac', wav: 'audio/wav', flac: 'audio/flac',
  ogg: 'audio/ogg', oga: 'audio/ogg', opus: 'audio/ogg', webm: 'audio/webm', aif: 'audio/aiff', aiff: 'audio/aiff', aifc: 'audio/aiff',
  caf: 'audio/x-caf', jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', webp: 'image/webp', gif: 'image/gif' };
const MOST_FILES = 3000;
const DEEPEST = 4;           // folders inside the chosen one

// Only files of a folder the user opened (and the app's own converted WAVs) are handed to the page.
const roots = new Set();
const inside = (root, file) => { const rel = path.relative(root, file); return rel && !rel.startsWith('..') && !path.isAbsolute(rel); };
let tempDir = '';
const allowed = file => typeof file === 'string' && path.isAbsolute(file) && (AUDIO.test(file) || IMAGE.test(file)) &&
  ([...roots].some(root => inside(root, file)) || (tempDir && inside(tempDir, file)));
const urlOf = file => SCHEME + '://local/' + encodeURIComponent(file);

// The audio files and pictures of a folder (and its folders): { root, name, files: [{ abs, url, rel, name, size, modified }] },
// rel as the browser has it: "folder/…/file".
async function listFolder(root) {
  const stat = await fs.promises.stat(root).catch(() => null);
  if (!stat || !stat.isDirectory()) return { error: 'This is not a folder.' };
  const name = path.basename(root);
  const files = [];
  const walk = async (dir, depth) => {
    const entries = await fs.promises.readdir(dir, { withFileTypes: true }).catch(() => []);
    for (const entry of entries) {
      if (files.length >= MOST_FILES || entry.name.startsWith('.')) continue;
      const abs = path.join(dir, entry.name);
      if (entry.isDirectory()) { if (depth < DEEPEST) await walk(abs, depth + 1); continue; }
      if (!entry.isFile() || !(AUDIO.test(entry.name) || IMAGE.test(entry.name))) continue;
      const info = await fs.promises.stat(abs).catch(() => null);
      if (!info) continue;
      files.push({ abs, url: urlOf(abs), rel: name + '/' + path.relative(root, abs).split(path.sep).join('/'), name: entry.name,
        size: info.size, modified: Math.round(info.mtimeMs) });
    }
  };
  await walk(root, 0);
  roots.add(root);
  return { root, name, files };
}

// jamfile://local/<path>: the file, whole or the byte range asked for (the audio element seeks with ranges).
async function serveFile(request) {
  const headers = { 'Access-Control-Allow-Origin': '*', 'Accept-Ranges': 'bytes' };
  let file = '';
  try { file = decodeURIComponent(new URL(request.url).pathname.slice(1)); } catch (err) { /* stays empty */ }
  const info = allowed(file) ? await fs.promises.stat(file).catch(() => null) : null;
  if (!info || !info.isFile()) return new Response('Not a file of the opened folder.', { status: 404, headers });
  headers['Content-Type'] = TYPES[path.extname(file).slice(1).toLowerCase()] || 'application/octet-stream';
  const size = info.size;
  const range = /^bytes=(\d*)-(\d*)$/.exec(request.headers.get('range') || '');
  let start = 0, end = size - 1, status = 200;
  if (range && (range[1] || range[2])) {
    if (range[1]) { start = Number(range[1]); if (range[2]) end = Math.min(size - 1, Number(range[2])); }
    else start = Math.max(0, size - Number(range[2]));   // the last n bytes
    if (start >= size) return new Response(null, { status: 416, headers: { ...headers, 'Content-Range': 'bytes */' + size } });
    status = 206;
    headers['Content-Range'] = 'bytes ' + start + '-' + end + '/' + size;
  }
  headers['Content-Length'] = String(end - start + 1);
  if (request.method === 'HEAD' || size === 0) return new Response(null, { status, headers });
  return new Response(Readable.toWeb(fs.createReadStream(file, { start, end })), { status, headers });
}

// A converted WAV for a file, made once per app run (and once at a time).
const converted = new Map();   // "path|size|modified" -> Promise of { url } or { error }
function convert(file) {
  return fs.promises.stat(file).then(info => {
    const key = file + '|' + info.size + '|' + info.mtimeMs;
    if (!converted.has(key)) {
      if (!tempDir) tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'jam-player-'));
      const out = path.join(tempDir, converted.size + 1 + '.wav');
      converted.set(key, new Promise(resolve => {
        execFile('/usr/bin/afconvert', ['-f', 'WAVE', '-d', 'LEI16', file, out], { timeout: 180000 }, err => {
          if (err) {
            fs.unlink(out, () => {});
            converted.delete(key);
            resolve({ error: 'macOS could not read the file (protected or damaged?).' });
          } else resolve({ url: urlOf(out) });
        });
      }));
    }
    return converted.get(key);
  }, () => ({ error: 'The file is gone.' }));
}

function removeConverted() {
  if (tempDir) fs.rmSync(tempDir, { recursive: true, force: true });
}

function registerJam({ ipcMain, dialog, protocol, BrowserWindow, readSettings, writeSettings }) {
  protocol.handle(SCHEME, serveFile);

  const open = async root => {
    const listing = await listFolder(root);
    if (!listing.error) writeSettings({ ...readSettings(), folder: root });
    return listing;
  };

  ipcMain.handle('jam:pick', async event => {
    const win = BrowserWindow.fromWebContents(event.sender);
    const last = readSettings().folder;
    const reply = await dialog.showOpenDialog(win, { title: 'Choose the folder with your jam tracks', buttonLabel: 'Choose',
      properties: ['openDirectory'], defaultPath: last && fs.existsSync(last) ? last : undefined });
    return reply.canceled || !reply.filePaths.length ? null : open(reply.filePaths[0]);
  });

  // A dropped folder - or files: then the folder they are in.
  ipcMain.handle('jam:list', async (event, paths) => {
    const list = (Array.isArray(paths) ? paths : [paths]).filter(p => typeof p === 'string' && path.isAbsolute(p));
    if (!list.length) return { error: 'Drop a folder with audio files.' };
    const stat = await fs.promises.stat(list[0]).catch(() => null);
    return open(stat && stat.isDirectory() ? list[0] : path.dirname(list[0]));
  });

  ipcMain.handle('jam:last', async () => {
    const last = readSettings().folder;
    return typeof last === 'string' && fs.existsSync(last) ? listFolder(last) : null;
  });

  // Apple Lossless, AIFF, CAF of an opened folder -> { url } of a WAV, or { error }
  ipcMain.handle('jam:convert', (event, file) => {
    if (!allowed(file) || !CONVERTIBLE.test(file)) return { error: 'This kind of file cannot be converted.' };
    return convert(file);
  });
}

// Before the app is ready: jamfile:// may stream media and be fetched.
const privileged = { scheme: SCHEME, privileges: { standard: true, secure: true, stream: true, supportFetchAPI: true, corsEnabled: true } };

module.exports = { registerJam, listFolder, removeConverted, privileged, allowed: file => allowed(file) && AUDIO.test(file) };
