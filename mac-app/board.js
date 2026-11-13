// "Send to the Nano Board": the folder's tracks over Wi-Fi to the microSD card of the large controller board (its web
// API, nano-cortex-controller-p4 firmware/main/p4_net.c). Tracks the board already has (by name) are left out unless
// asked; a WAV the board can read goes as it is, anything else is turned into 16-bit WAV by macOS (afconvert) first.
// With each track go its measured loudness (the board then need not measure it), and the corrections by ear (a
// track without one clears the board's only when it is sent). The board is found as nano-board.local, or at 192.168.4.1 in its own network "Nano Board".
const { execFile } = require('child_process');
const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');

const HOSTS = ['nano-board.local', '192.168.4.1'];

function request(host, method, pathname, { headers = {}, body = null, file = null, timeout = 8000, onProgress } = {}) {
  return new Promise((resolve, reject) => {
    const size = file ? fs.statSync(file).size : body ? Buffer.byteLength(body) : 0;
    const [hostname, port] = host.split(':');   // ("localhost:8771" for the stand-in on the Mac)
    const req = http.request({ host: hostname, port: Number(port) || 80, method, path: pathname, timeout,
      headers: { ...headers, 'Content-Length': size } }, res => {
      let text = '';
      res.setEncoding('utf8');
      res.on('data', c => { text += c; });
      res.on('end', () => {
        let json = null;
        try { json = JSON.parse(text); } catch (err) { /* stays null */ }
        resolve({ status: res.statusCode, json });
      });
    });
    req.on('timeout', () => req.destroy(new Error('the board does not answer')));
    req.on('error', reject);
    if (file) {
      let sent = 0;
      const stream = fs.createReadStream(file, { highWaterMark: 256 * 1024 });
      stream.on('data', chunk => { sent += chunk.length; if (onProgress) onProgress(sent / size); });
      stream.on('error', reject);
      stream.pipe(req);
    } else {
      req.end(body || undefined);
    }
  });
}

// The board's address and the names of its tracks.
async function findBoard(preferred) {
  const hosts = preferred ? [preferred, ...HOSTS.filter(h => h !== preferred)] : HOSTS;
  for (const host of hosts) {
    try {
      const r = await request(host, 'GET', '/api/tracks', { timeout: 4000 });
      if (r.status === 200 && r.json && Array.isArray(r.json.tracks)) return { host, card: r.json.card, names: r.json.tracks.map(t => t.name) };
    } catch (err) { /* the next one */ }
  }
  return null;
}

// A WAV the board plays: RIFF/WAVE, PCM 16/24/32 bit or 32-bit float, mono or stereo, the data chunk within 4 KB.
function boardReadsWav(file) {
  if (!/\.wav$/i.test(file)) return false;
  const head = Buffer.alloc(4096);
  const fd = fs.openSync(file, 'r');
  const n = fs.readSync(fd, head, 0, head.length, 0);
  fs.closeSync(fd);
  if (n < 44 || head.toString('latin1', 0, 4) !== 'RIFF' || head.toString('latin1', 8, 12) !== 'WAVE') return false;
  let format = 0, channels = 0, bits = 0;
  for (let p = 12; p + 8 <= n;) {
    const id = head.toString('latin1', p, p + 4), size = head.readUInt32LE(p + 4);
    if (id === 'fmt ' && p + 24 <= n) {
      format = head.readUInt16LE(p + 8);
      channels = head.readUInt16LE(p + 10);
      bits = head.readUInt16LE(p + 22);
      if (format === 0xfffe && p + 34 <= n) format = head.readUInt16LE(p + 32);
    } else if (id === 'data') {
      return channels >= 1 && channels <= 2 && ((format === 1 && [16, 24, 32].includes(bits)) || (format === 3 && bits === 32));
    }
    p += 8 + size + (size & 1);
  }
  return false;
}

function afconvert(file, out) {
  return new Promise((resolve, reject) => {
    execFile('/usr/bin/afconvert', ['-f', 'WAVE', '-d', 'LEI16', file, out], { timeout: 180000 },
      err => (err ? reject(new Error('macOS could not read it')) : resolve()));
  });
}

// The board's names may not hold these characters (they are file names on its card).
const boardName = name => name.replace(/[\/\\:*?"<>|]/g, '-').replace(/^\.+/, '').slice(0, 76);

// tracks: [{ abs, name, lufs, play, peak, trim }]; everything: also the tracks the board has already.
// onEvent({ kind: 'track', index, name, status, progress }) while it runs. -> { host, sent, skipped, failed } or { error }
async function sendToBoard({ tracks, everything = false, host: preferred = '' }, onEvent = () => {}) {
  const board = await findBoard(preferred);
  if (!board) return { error: 'No Nano Board found. Switch on Wi-Fi in its jam player, and be in the same network (or in "Nano Board").' };
  if (!board.card) return { error: 'The board has no microSD card.' };
  const have = new Set(board.names);
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'jam-to-board-'));
  let sent = 0, skipped = 0, failed = 0;
  const sentNow = new Set();
  try {
    for (let index = 0; index < tracks.length; index++) {
      const t = tracks[index];
      const name = boardName(t.name);
      const say = (status, progress = null) => onEvent({ kind: 'track', index, name, status, progress });
      if (!everything && have.has(name)) { skipped++; say('on the board'); continue; }
      try {
        let file = t.abs;
        if (!boardReadsWav(file)) {
          say('converting');
          file = path.join(temp, 'track.wav');
          await afconvert(t.abs, file);
        }
        const headers = { 'Content-Type': 'audio/wav' };
        // the loudness the Mac measured (on the decoded audio; the board's own measurement would give the same)
        if ([t.lufs, t.play, t.peak].every(Number.isFinite) && t.peak > 0) {
          headers['X-Lufs'] = t.lufs.toFixed(2);
          headers['X-Play'] = t.play.toFixed(2);
          headers['X-Peak'] = Math.min(t.peak, 1).toFixed(5);
        }
        say('sending', 0);
        let shown = -1;
        const r = await request(board.host, 'PUT', '/api/tracks/' + encodeURIComponent(name) + '.wav', {
          headers, file, timeout: 30000,
          onProgress: p => { const pct = Math.floor(p * 100); if (pct !== shown) { shown = pct; say('sending', p); } } });
        if (r.status !== 200 || !r.json || !r.json.ok) throw new Error((r.json && r.json.error) || 'the board said ' + r.status);
        sent++;
        sentNow.add(index);
        say('sent');
      } catch (err) {
        failed++;
        say('not sent: ' + err.message);
      } finally {
        fs.rmSync(path.join(temp, 'track.wav'), { force: true });
      }
    }
    // the corrections by ear of all tracks (0 removes one on the board), then the board reads its folder again
    // (a 0 only for the tracks sent now - a correction made on the board itself stays for the others)
    const lines = tracks.filter((t, i) => (Number.isFinite(t.trim) && t.trim !== 0) || sentNow.has(i))
      .map(t => boardName(t.name) + '.wav\t' + (Number.isFinite(t.trim) ? t.trim : 0).toFixed(1)).join('\n');
    if (lines) await request(board.host, 'POST', '/api/trims', { headers: { 'Content-Type': 'text/plain' }, body: lines }).catch(() => {});
    await request(board.host, 'POST', '/api/done').catch(() => {});
  } finally {
    fs.rmSync(temp, { recursive: true, force: true });
  }
  return { host: board.host, sent, skipped, failed };
}

function registerBoard({ ipcMain, readSettings, writeSettings, allowed }) {
  let busy = false;
  ipcMain.handle('board:send', async (event, options) => {
    if (busy) return { error: 'Already sending.' };
    busy = true;
    try {
      const tracks = (options && Array.isArray(options.tracks) ? options.tracks : [])
        .filter(t => t && allowed(t.abs) && fs.existsSync(t.abs));   // (only audio files of an opened folder)
      if (!tracks.length) return { error: 'No tracks to send.' };
      const result = await sendToBoard({ tracks, everything: Boolean(options.everything), host: process.env.JAM_BOARD || readSettings().boardHost || '' },
        e => { if (!event.sender.isDestroyed()) event.sender.send('board:event', e); });
      if (result.host) writeSettings({ ...readSettings(), boardHost: result.host });
      return result;
    } finally {
      busy = false;
    }
  });
}

module.exports = { registerBoard, sendToBoard, boardReadsWav };
