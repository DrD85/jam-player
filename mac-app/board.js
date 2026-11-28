// "Send to the Nano Board": the folder's tracks over Wi-Fi to the microSD card of the large controller board (its web
// API, nano-cortex-controller-p4 firmware/main/p4_net.c). Tracks the board already has (by name) are left out unless
// asked; a WAV the board can read goes as it is, anything else is turned into 16-bit WAV by macOS (afconvert) first.
// With each track go its measured loudness (the board then need not measure it), and the corrections by ear (a
// track without one clears the board's only when it is sent). The board is found as nano-board.local, or at 192.168.4.1 in its own network "Nano Board".
// 1.4.0: each track's cover too (the page makes it: the middle square at 256 px as a plain JPEG, which the board can
// read), kept beside the track on the card; a track the board has already gets its cover if the board has none.
// And albums (a board that says "albums"): each folder of the Jam Player is an album on the card ("Album/Title"), and
// the board keeps the stamp of the Mac file each track came from (size and time of change), so a track goes again only
// as a newer version - never twice. A loose track of the same title (sent before albums existed) is moved into its
// album instead of sent again, a file renamed or moved on the Mac is renamed on the board, and two folders of the same
// name are two albums. An older board gets the flat names of 1.3.0.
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
    // family 4: nano-board.local also has an IPv6 link-local address, which macOS returns first - the board's web
    // server listens on IPv4 only, so Node waited there until the timeout ("No Nano Board found", 2026-11-27)
    const req = http.request({ host: hostname, port: Number(port) || 80, family: 4, method, path: pathname, timeout,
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

// The board's address and its tracks: name -> { source, cover, size }. A board with albums names them "Album/Title"
// (the loose ones - from before albums, or from its own upload page - just "Title") and gives each the stamp of the file
// it came from (empty: sent before stamps existed). cover: whether its picture lies beside it; size: the WAV's bytes on
// the card (both undefined: a board that does not say).
async function findBoard(preferred) {
  const hosts = preferred ? [preferred, ...HOSTS.filter(h => h !== preferred)] : HOSTS;
  for (const host of hosts) {
    try {
      const r = await request(host, 'GET', '/api/tracks', { timeout: 4000 });
      if (r.status === 200 && r.json && Array.isArray(r.json.tracks)) {
        const list = new Map(r.json.tracks.filter(t => t && typeof t.name === 'string')
          .map(t => [t.name, { source: typeof t.source === 'string' ? t.source : '', cover: t.cover,
            size: Number.isFinite(t.size) ? t.size : undefined }]));
        return { host, card: r.json.card, albums: r.json.albums === true, list };
      }
    } catch (err) { /* the next one */ }
  }
  return null;
}

// A WAV the board plays: RIFF/WAVE, PCM 16/24/32 bit or 32-bit float, mono or stereo, the data chunk within 4 KB.
// bits16: only a 16-bit PCM one (the board plays 16 bits; anything wider goes as 16 bits - half the size or less,
// and over the board's Wi-Fi that is half the time, 2026-11-27).
function boardReadsWav(file, bits16 = false) {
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
      if (bits16) return channels >= 1 && channels <= 2 && format === 1 && bits === 16;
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

// At most n bytes in UTF-8 (the board's limits are bytes), without cutting a character in two.
function cutBytes(text, n) {
  let out = '', bytes = 0;
  for (const ch of text) {
    bytes += Buffer.byteLength(ch);
    if (bytes > n) break;
    out += ch;
  }
  return out;
}

// The board's names may not hold these characters (they are file names on its card): a title 76 bytes at most, not
// starting with a dot. Leading spaces stay: FAT keeps them in the long name (p4_jam_clean_name does the same).
const boardName = name => cutBytes(name.replace(/[\/\\:*?"<>|\x00-\x1f\x7f]/g, '-').replace(/^\.+/, ''), 76);
// An album (a folder on the card): the same characters, 60 bytes at most; a folder also loses its trailing dots and
// spaces there ("Live." is kept as "Live"). '': loose.
const boardAlbum = folder => cutBytes(String(folder || '').replace(/[\/\\:*?"<>|\x00-\x1f\x7f]/g, '-').replace(/^\.+/, ''), 60)
  .replace(/[. ]+$/, '');
// "Album/Title" in a URL: each part encoded, the '/' between them stays (the board makes the folder).
const urlName = rel => rel.split('/').map(encodeURIComponent).join('/');
// Names on the card are told apart without case (FAT), and an "ü" may come composed or not.
const nameKey = name => name.normalize('NFC').toLowerCase();

// The stamp of the Mac file a track comes from (the file itself, not a conversion of it): a changed file - bounced
// again, edited - is a newer version. '' if it cannot be read.
function stampOf(file) {
  try {
    const st = fs.statSync(file);
    return { stamp: `${st.size}-${Math.round(st.mtimeMs)}`, mtime: st.mtimeMs, size: st.size };
  } catch (err) {
    return { stamp: '', mtime: 0, size: 0 };
  }
}

// The album of each folder of this run (folder path -> name on the card). Two different folders whose names are one on
// the card - "Band A/Live" and "Band B/Live", or names equal after the cut to 60 bytes - would be one album there, and
// their same-named songs would take each other's place; so each of them gets the name of the folder above it ("Band A -
// Live"), or a number where that does not tell them apart. Ordered by path, so the same folders give the same names on
// every run.
function albumNames(tracks) {
  const own = new Map();   // folder -> its name as the card takes it
  for (const t of tracks) { const dir = path.dirname(t.abs); if (!own.has(dir)) own.set(dir, boardAlbum(t.album)); }
  const byKey = new Map();
  for (const [dir, name] of own) byKey.set(nameKey(name), [...(byKey.get(nameKey(name)) || []), dir]);
  const used = new Set([...byKey].filter(([, dirs]) => dirs.length === 1).map(([key]) => key));
  const out = new Map();
  for (const dirs of byKey.values()) {
    if (dirs.length === 1) { out.set(dirs[0], own.get(dirs[0])); continue; }
    for (const dir of [...dirs].sort()) {
      const name = own.get(dir), parent = boardAlbum(path.basename(path.dirname(dir)));
      const room = 60 - Buffer.byteLength(' - ' + name);
      let pick = parent && room >= 4 ? boardAlbum(cutBytes(parent, room) + ' - ' + name) : '';
      for (let n = 2; !pick || used.has(nameKey(pick)); n++) pick = boardAlbum(cutBytes(name, 60 - Buffer.byteLength(` (${n})`)) + ` (${n})`);
      used.add(nameKey(pick));
      out.set(dir, pick);
    }
  }
  return out;
}

// Each track's names on the board: { title, rel, song, abs, stamp, mtime, size }. With albums: the album is spelled as
// the card has it already (FAT keeps a folder's first spelling, and the board keys its text files exactly - a track
// keyed "Blues/New.wav" in the folder "blues" would lose its stamp, loudness and correction); and two songs of one album
// whose titles are one on the card (the same first 76 bytes, or characters the card cannot hold) are told apart by
// " ~2", " ~3" (ordered by path) - while the same song in two files (Song.mp3 and Song.wav: the same name) keeps one
// title, and only the newer file goes.
function trackNames(board, tracks) {
  const albumOf = board.albums ? albumNames(tracks) : null;
  const spelled = new Map();   // album -> its spelling on the card
  for (const name of board.list.keys()) { const i = name.indexOf('/'); if (i > 0) spelled.set(nameKey(name.slice(0, i)), name.slice(0, i)); }
  const steps = tracks.map(t => {
    const title = boardName(String(t.name || ''));
    let album = board.albums ? albumOf.get(path.dirname(t.abs)) : '';
    if (album) album = spelled.get(nameKey(album)) || album;
    return { title, album, rel: album ? album + '/' + title : title, song: nameKey(String(t.name || '')), abs: t.abs, ...stampOf(t.abs) };
  });
  if (!board.albums) return steps;
  const rels = new Set(steps.map(s => nameKey(s.rel)));
  const groups = new Map();
  for (const s of steps) groups.set(nameKey(s.rel), [...(groups.get(nameKey(s.rel)) || []), s]);
  for (const group of groups.values()) {
    const songs = [...new Set(group.map(s => s.song))];
    if (songs.length < 2) continue;
    const first = song => group.filter(s => s.song === song).map(s => s.abs).sort()[0];
    songs.sort((a, b) => (first(a) < first(b) ? -1 : first(a) > first(b) ? 1 : 0));
    for (const song of songs.slice(1)) {
      const base = group[0].title, album = group[0].album;
      let title;
      for (let n = 2; ; n++) {
        title = cutBytes(base, 76 - Buffer.byteLength(` ~${n}`)) + ` ~${n}`;
        if (!rels.has(nameKey(album ? album + '/' + title : title))) break;
      }
      for (const s of group) if (s.song === song) { s.title = title; s.rel = album ? album + '/' + title : title; }
      rels.add(nameKey(group.find(s => s.song === song).rel));
    }
  }
  return steps;
}

// Whether the board's copy of a track from before stamps is this file: the same size, where the board lists sizes and
// the file went as it is (a WAV it reads - a converted one has another size than its source). A file bounced again
// since is then a newer version, not the old audio stamped as current. undefined: cannot tell (the rule before sizes:
// the same name is the same song).
function sameFile(step, there) {
  if (!Number.isFinite(there.size) || !step.size) return undefined;
  let asIs = false;
  try { asIs = boardReadsWav(step.abs, true); } catch (err) { /* cannot tell */ }
  return asIs ? there.size === step.size : undefined;
}

// What to do with each track: { rel, stamp, action, from, cover } with action
//  'skip'   the board has this version;
//  'record' it has the song from before stamps existed: the same song, only its stamp is noted;
//  'move'   it has it under another name (at `from`): loose from before albums, or renamed / moved on the Mac (the board
//           has this file's stamp under a name no track of this run has) - renamed there, not sent again;
//  'newer'  it has another version: this one replaces it;
//  'send'   it has not got it (with `from`: "everything" - renamed first, then replaced, so no second copy stays);
//  'older'  another track of this run has the same name and a newer file - only that one goes (two would overwrite
//           each other on every send);
// cover: whether the board has the track's picture beside it (false: send it; undefined: the board does not say).
function planTracks(board, tracks, everything) {
  const onBoard = new Map([...board.list].map(([name, t]) => [nameKey(name), { name, ...t }]));
  const steps = trackNames(board, tracks);
  const newest = new Map();
  if (board.albums) for (const s of steps) { const n = newest.get(nameKey(s.rel)); if (!n || s.mtime > n.mtime) newest.set(nameKey(s.rel), s); }
  const live = [];
  for (const s of steps) if (board.albums && newest.get(nameKey(s.rel)) !== s) s.action = 'older'; else live.push(s);
  // the board has it by its name (its spelling on the card: the same file is replaced)
  for (const s of live) {
    const there = onBoard.get(nameKey(s.rel));
    if (!there) continue;
    there.taken = true;
    s.there = there;
    s.rel = there.name;
    s.cover = there.cover;
  }
  // it has this file under a name none of this run's tracks has: renamed or moved on the Mac (a rename keeps size and
  // time), or a folder that got a new name - renamed on the board instead of a second copy. (A copy of a folder in the
  // Finder keeps the times too: a name a track of this run has is that track's, not taken.)
  const names = new Set(live.map(s => nameKey(s.rel)));
  const byStamp = new Map();
  if (board.albums) {
    for (const t of onBoard.values()) {
      if (t.source && !t.taken && !names.has(nameKey(t.name))) byStamp.set(t.source, [...(byStamp.get(t.source) || []), t]);
    }
  }
  for (const s of live) {
    const t = !s.there && s.stamp && (byStamp.get(s.stamp) || []).find(x => !x.taken);
    if (!t) continue;
    t.taken = true;
    s.from = t.name;
    s.fromSource = t.source;
    s.cover = t.cover;
  }
  // the same title loose on the board (from before albums): this track's only when no other album track of this run
  // wants it too - with two (A/Intro and B/Intro, sent flat by 1.3.0) the loose one holds the last one sent, nobody
  // knows whose; then they all go, and the board removes the loose copy after the first upload into an album
  const claims = new Map();
  const looseOf = s => (board.albums && !s.there && !s.from && s.rel.includes('/') ? onBoard.get(nameKey(s.title)) : null);
  for (const s of live) { const l = looseOf(s); if (l && !l.taken) claims.set(l, (claims.get(l) || 0) + 1); }
  for (const s of live) {
    if (s.there) {
      const there = s.there;
      if (everything) s.action = 'send';
      else if (!board.albums || !s.stamp || there.source === s.stamp) s.action = 'skip';
      else if (there.source) s.action = 'newer';
      else s.action = sameFile(s, there) === false ? 'newer' : 'record';
      continue;
    }
    if (s.from) { s.action = everything ? 'send' : 'move'; continue; }
    const loose = looseOf(s);
    if (everything || !loose || loose.taken || claims.get(loose) !== 1) { s.action = 'send'; continue; }
    // (another stamp, or another size: another version - the new one goes into the album, the board removes the loose)
    loose.taken = true;
    if (loose.source ? loose.source !== s.stamp : sameFile(s, loose) === false) s.action = 'newer';
    else { s.action = 'move'; s.from = loose.name; s.fromSource = loose.source; s.cover = loose.cover; }
  }
  return steps;
}

// Lines to the board ("<name>.wav<TAB><value>"), in parts of at most 8 KB: it takes 16 KB per request, and with
// albums the names of a full card are longer than that.
async function postLines(board, pathname, lines) {
  for (let i = 0; i < lines.length;) {
    let size = 0, j = i;
    while (j < lines.length && (j === i || size + Buffer.byteLength(lines[j]) + 1 <= 8192)) size += Buffer.byteLength(lines[j++]) + 1;
    await request(board.host, 'POST', pathname, { headers: { 'Content-Type': 'text/plain' }, body: lines.slice(i, j).join('\n') })
      .catch(() => {});
    i = j;
  }
}

// A track to its new name (POST /api/move): a loose one into its album, or one renamed / moved on the Mac. The board
// renames the WAV and its cover and carries its loudness, correction and stamp. false: not moved (the target is there after all, or the loose one is gone) - it is sent then.
async function moveTrack(board, from, to) {
  try {
    const r = await request(board.host, 'POST', '/api/move',
      { headers: { 'Content-Type': 'text/plain' }, body: from + '.wav\t' + to + '.wav', timeout: 15000 });
    return r.status === 200 && Boolean(r.json && r.json.ok) && r.json.moved >= 1;
  } catch (err) {
    return false;
  }
}

// A track's cover to the board (PUT /api/covers/<rel>.jpg). false: not taken (a board without covers answers 404).
async function sendCover(board, name, cover) {
  if (!cover || board.noCovers) return false;
  try {
    const r = await request(board.host, 'PUT', '/api/covers/' + urlName(name) + '.jpg',
      { headers: { 'Content-Type': 'image/jpeg' }, body: cover, timeout: 15000 });
    if (r.status === 404) board.noCovers = true;   // (its firmware is older: no more tries)
    return r.status === 200 && Boolean(r.json && r.json.ok);
  } catch (err) {
    return false;
  }
}

// tracks: [{ abs, name, album, lufs, play, peak, trim, cover, row }]; album: the folder the track lies in (an album on a
// board with albums); row: its row on the page (the index if not given); everything: also the tracks the board has
// already (each as it is now, into its album).
// onEvent({ kind: 'track', index, name, status, progress }) while it runs.
// -> { host, sent, newer, moved, renamed, skipped, older, failed, covers } or { error }
async function sendToBoard({ tracks, everything = false, host: preferred = '' }, onEvent = () => {}) {
  const board = await findBoard(preferred);
  if (!board) return { error: 'No Nano Board found. Switch on Wi-Fi in its jam player, and be in the same network (or in "Nano Board").' };
  if (!board.card) return { error: 'The board has no microSD card.' };
  const steps = planTracks(board, tracks, everything);
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'jam-to-board-'));
  let sent = 0, newer = 0, moved = 0, renames = 0, skipped = 0, older = 0, failed = 0, covers = 0;
  const sentNow = new Set();
  const sources = [];   // stamps for tracks the board has already (noted in one go at the end)
  try {
    for (let index = 0; index < tracks.length; index++) {
      const t = tracks[index], step = steps[index];
      const say = (status, progress = null) => onEvent({ kind: 'track', index: Number.isInteger(t.row) ? t.row : index, name: step.rel, status, progress });
      if (step.action === 'older') { older++; say('not sent: a newer file has this name'); continue; }
      if (step.action === 'skip' || step.action === 'record') {
        skipped++;
        if (step.action === 'record') sources.push(step.rel + '.wav\t' + step.stamp);
        // its cover, if the board has none beside it (a board that does not say: left alone)
        if (t.cover && step.cover === false && await sendCover(board, step.rel, t.cover)) { covers++; say('on the board, cover sent'); }
        else say('on the board');
        continue;
      }
      if (step.from) {
        say('moving');
        const ok = await moveTrack(board, step.from, step.rel);
        if (ok && step.action === 'move') {
          // another title: renamed on the Mac; the same (case not counted): a loose track into its album, or a file into
          // another folder
          const renamed = nameKey(step.from.slice(step.from.lastIndexOf('/') + 1)) !== nameKey(step.rel.slice(step.rel.lastIndexOf('/') + 1));
          if (renamed) renames++; else moved++;
          if (step.stamp && step.fromSource !== step.stamp) sources.push(step.rel + '.wav\t' + step.stamp);   // (a stamp went with it)
          if (t.cover && step.cover === false && await sendCover(board, step.rel, t.cover)) covers++;   // (its cover went with it)
          say(renamed ? 'renamed on the board' : 'moved into the album');
          continue;
        }
        if (step.action === 'move') step.action = 'send';   // (not moved: sent; with "everything" it is sent anyway)
      }
      try {
        let file = t.abs;
        if (!boardReadsWav(file, true)) {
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
        if (step.stamp) headers['X-Source'] = step.stamp;   // (a board before albums does not read it)
        say('sending', 0);
        let shown = -1;
        const r = await request(board.host, 'PUT', '/api/tracks/' + urlName(step.rel) + '.wav', {
          headers, file, timeout: 30000,
          onProgress: p => { const pct = Math.floor(p * 100); if (pct !== shown) { shown = pct; say('sending', p); } } });
        if (r.status !== 200 || !r.json || !r.json.ok) throw new Error((r.json && r.json.error) || 'the board said ' + r.status);
        if (step.action === 'newer') newer++; else sent++;
        sentNow.add(index);
        // its cover with it (a newer version too: the picture may have changed with it)
        const withCover = await sendCover(board, step.rel, t.cover);
        if (withCover) covers++;
        say(step.action === 'newer' ? 'newer version sent' : withCover ? 'sent with cover' : 'sent');
      } catch (err) {
        failed++;
        say('not sent: ' + err.message);
      } finally {
        fs.rmSync(path.join(temp, 'track.wav'), { force: true });
      }
    }
    if (sources.length) await postLines(board, '/api/sources', sources);
    // the corrections by ear of all tracks (0 removes one on the board), then the board reads its folder again
    // (a 0 only for the tracks sent now - a correction made on the board itself stays for the others)
    const lines = [];
    tracks.forEach((t, i) => {
      if (steps[i].action === 'older' || !((Number.isFinite(t.trim) && t.trim !== 0) || sentNow.has(i))) return;
      lines.push(steps[i].rel + '.wav\t' + (Number.isFinite(t.trim) ? t.trim : 0).toFixed(1));
    });
    if (lines.length) await postLines(board, '/api/trims', lines);
    await request(board.host, 'POST', '/api/done').catch(() => {});
  } finally {
    fs.rmSync(temp, { recursive: true, force: true });
  }
  return { host: board.host, sent, newer, moved, renamed: renames, skipped, older, failed, covers };
}

// ---- Loops from the board (1.5.0): the looper's loops the board saved on its card ----
// The board (firmware with p4_loops.c) keeps them in loops/ on its card as "Loop 0007 A, 120 BPM, 4 bars.wav" (48 kHz,
// 16 bit, stereo; free length "Loop 0007 B, 8.3 s.wav"; once it knows the time also ", 2026-11-28 14.05"). GET /api/loops
// lists them (name, size), GET /api/loops/<name> sends one (in pieces, its size in X-Size), DELETE removes one; POST
// /api/time tells the board the Mac's clock, so loops it saves afterwards carry the date. A loop goes into the folder
// chosen on the Mac under its own name; one that is there with the same size is on the Mac already, another file of the
// same name stays and the loop gets " (2)". A download is written beside it as a hidden .part and named when it is whole.

// What a loop's name says: { number, part, rest } (rest: "120 BPM, 4 bars" / "8.3 s", with the date), null: not a loop.
function loopName(name) {
  const m = /^Loop (\d+) ([AB]), (.+)\.wav$/i.exec(String(name || ''));
  return m ? { number: Number(m[1]), part: m[2].toUpperCase(), rest: m[3] } : null;
}

// The board and its loops: { host, card, loops: [{ name, size }] }, or { error }.
async function findLoops(preferred) {
  const hosts = preferred ? [preferred, ...HOSTS.filter(h => h !== preferred)] : HOSTS;
  let older = false;
  for (const host of hosts) {
    try {
      const r = await request(host, 'GET', '/api/loops', { timeout: 4000 });
      if (r.status === 404) { older = true; continue; }   // (a board whose firmware has no loops yet)
      if (r.status !== 200 || !r.json || !Array.isArray(r.json.loops)) continue;
      // the Mac's clock: loops the board saves from now on carry the date (best effort, the list does not need it)
      const now = new Date();
      await request(host, 'POST', '/api/time', { headers: { 'Content-Type': 'text/plain' },
        body: Math.floor(now.getTime() / 1000) + ' ' + -now.getTimezoneOffset(), timeout: 4000 }).catch(() => {});
      const loops = r.json.loops.filter(l => l && loopName(l.name) && Number.isFinite(l.size) && l.size >= 44)
        .map(l => ({ name: l.name, size: l.size }));
      return { host, card: r.json.card !== false, loops };
    } catch (err) { /* the next one */ }
  }
  if (older) return { error: 'The board answers, but its firmware has no saved loops yet. Send it the new firmware first.' };
  return { error: 'No Nano Board found. Switch on Wi-Fi in its jam player, and be in the same network (or in "Nano Board").' };
}

// Where a loop goes in the folder: { file, onMac } - onMac: a file of its name and size is there already.
function loopTarget(folder, loop) {
  const file = path.join(folder, loop.name);
  let st = null;
  try { st = fs.statSync(file); } catch (err) { /* not there */ }
  if (!st) return { file, onMac: false };
  if (st.isFile() && st.size === loop.size) return { file, onMac: true };
  const base = loop.name.replace(/\.wav$/i, '');
  for (let n = 2; ; n++) {
    const other = path.join(folder, `${base} (${n}).wav`);
    try {
      const o = fs.statSync(other);
      if (o.isFile() && o.size === loop.size) return { file: other, onMac: true };
    } catch (err) {
      return { file: other, onMac: false };
    }
  }
}

// One loop into `file` (through a hidden .part beside it). Resolves with its bytes, rejects with the reason.
function fetchLoop(host, loop, file, onProgress) {
  return new Promise((resolve, reject) => {
    const part = path.join(path.dirname(file), '.' + path.basename(file) + '.part');
    const [hostname, port] = host.split(':');
    const req = http.request({ host: hostname, port: Number(port) || 80, family: 4, method: 'GET',
      path: '/api/loops/' + encodeURIComponent(loop.name), timeout: 15000 }, res => {
      if (res.statusCode !== 200) {
        res.resume();
        reject(new Error(res.statusCode === 404 ? 'not on the board any more' : 'the board said ' + res.statusCode));
        return;
      }
      const out = fs.createWriteStream(part);
      let got = 0, head = Buffer.alloc(0);
      res.on('data', chunk => {
        if (head.length < 12) head = Buffer.concat([head, chunk.subarray(0, 12 - head.length)]);
        got += chunk.length;
        if (onProgress) onProgress(Math.min(1, got / loop.size));
      });
      res.on('aborted', () => out.destroy(new Error('the transfer broke off')));
      res.pipe(out);
      out.on('error', err => { fs.rmSync(part, { force: true }); reject(err); });
      out.on('finish', () => {
        const whole = got === loop.size && head.toString('latin1', 0, 4) === 'RIFF' && head.toString('latin1', 8, 12) === 'WAVE';
        if (!whole) { fs.rmSync(part, { force: true }); reject(new Error('the transfer broke off')); return; }
        try { fs.renameSync(part, file); } catch (err) { fs.rmSync(part, { force: true }); reject(err); return; }
        resolve(got);
      });
    });
    req.on('timeout', () => req.destroy(new Error('the board does not answer')));
    req.on('error', err => { fs.rmSync(part, { force: true }); reject(err); });
    req.end();
  });
}

// The loops the board has that are not in the folder yet, into it; names: only these (else all of them).
// onEvent({ kind: 'loop', name, status, progress }) while it runs. -> { host, downloaded, onMac, failed } or { error }
async function downloadLoops({ folder, names = null, host: preferred = '' }, onEvent = () => {}) {
  if (!folder) return { error: 'Choose a folder for the loops first.' };
  try { fs.mkdirSync(folder, { recursive: true }); } catch (err) { return { error: 'The folder cannot be written: ' + err.message }; }
  const board = await findLoops(preferred);
  if (board.error) return board;
  if (!board.card) return { error: 'The board has no microSD card.' };
  let downloaded = 0, onMac = 0, failed = 0;
  for (const loop of board.loops) {
    if (names && !names.includes(loop.name)) continue;
    const say = (status, progress = null) => onEvent({ kind: 'loop', name: loop.name, status, progress });
    const target = loopTarget(folder, loop);
    if (target.onMac) { onMac++; say('on the Mac'); continue; }
    try {
      say('downloading', 0);
      let shown = -1;
      await fetchLoop(board.host, loop, target.file, p => { const pct = Math.floor(p * 100); if (pct !== shown) { shown = pct; say('downloading', p); } });
      downloaded++;
      say(path.basename(target.file) === loop.name ? 'downloaded' : 'downloaded as ' + path.basename(target.file));
    } catch (err) {
      failed++;
      say('not downloaded: ' + err.message);
    }
  }
  return { host: board.host, downloaded, onMac, failed };
}

// One loop off the board's card. -> { ok, host } or { error }
async function deleteLoop({ name, host: preferred = '' }) {
  if (!loopName(name)) return { error: 'Not a loop.' };
  const hosts = preferred ? [preferred, ...HOSTS.filter(h => h !== preferred)] : HOSTS;
  for (const host of hosts) {
    try {
      const r = await request(host, 'DELETE', '/api/loops/' + encodeURIComponent(name), { timeout: 8000 });
      if (r.status === 200 && r.json && r.json.ok) return { ok: true, host };
      if (r.status === 404 && r.json) return { error: 'It is not on the board any more.' };
    } catch (err) { /* the next one */ }
  }
  return { error: 'No Nano Board found.' };
}

function registerBoard({ ipcMain, readSettings, writeSettings, allowed, dialog, shell, BrowserWindow }) {
  let busy = false;
  ipcMain.handle('board:send', async (event, options) => {
    if (busy) return { error: 'Already sending.' };
    busy = true;
    try {
      const isJpeg = c => c instanceof Uint8Array && c.length > 4 && c.length <= 2 * 1024 * 1024 && c[0] === 0xFF && c[1] === 0xD8;
      const tracks = (options && Array.isArray(options.tracks) ? options.tracks : [])
        .map((t, row) => t && ({ ...t, row }))   // (the page's row, also when a track before it is left out here)
        .filter(t => t && allowed(t.abs) && fs.existsSync(t.abs))   // (only audio files of an opened folder)
        .map(t => ({ ...t, album: typeof t.album === 'string' ? t.album : '', cover: isJpeg(t.cover) ? Buffer.from(t.cover) : null }));
      if (!tracks.length) return { error: 'No tracks to send.' };
      const result = await sendToBoard({ tracks, everything: Boolean(options.everything), host: process.env.JAM_BOARD || readSettings().boardHost || '' },
        e => { if (!event.sender.isDestroyed()) event.sender.send('board:event', e); });
      if (result.host) writeSettings({ ...readSettings(), boardHost: result.host });
      return result;
    } finally {
      busy = false;
    }
  });

  // Loops from the board: the list (each marked when it is in the folder already), the folder, download, delete.
  const boardHost = () => process.env.JAM_BOARD || readSettings().boardHost || '';
  const loopsFolder = () => readSettings().loopsFolder || '';
  ipcMain.handle('loops:list', async () => {
    const board = await findLoops(boardHost());
    if (board.error) return { error: board.error, folder: loopsFolder() };
    writeSettings({ ...readSettings(), boardHost: board.host });
    const folder = loopsFolder();
    return { host: board.host, card: board.card, folder,
      loops: board.loops.map(l => ({ ...l, onMac: Boolean(folder) && loopTarget(folder, l).onMac })) };
  });
  ipcMain.handle('loops:folder', async event => {
    const r = await dialog.showOpenDialog(BrowserWindow.fromWebContents(event.sender), { title: 'Folder for the loops from the board',
      buttonLabel: 'Choose', properties: ['openDirectory', 'createDirectory'], defaultPath: loopsFolder() || undefined });
    if (r.canceled || !r.filePaths.length) return null;
    writeSettings({ ...readSettings(), loopsFolder: r.filePaths[0] });
    return r.filePaths[0];
  });
  let loading = false;
  ipcMain.handle('loops:download', async (event, options) => {
    if (loading) return { error: 'Already downloading.' };
    loading = true;
    try {
      const names = options && Array.isArray(options.names) ? options.names.filter(n => typeof n === 'string') : null;
      return await downloadLoops({ folder: loopsFolder(), names, host: boardHost() },
        e => { if (!event.sender.isDestroyed()) event.sender.send('loops:event', e); });
    } finally {
      loading = false;
    }
  });
  ipcMain.handle('loops:delete', (event, options) => deleteLoop({ name: options && options.name, host: boardHost() }));
  ipcMain.handle('loops:show', () => { if (loopsFolder()) shell.openPath(loopsFolder()); });
}

module.exports = { registerBoard, sendToBoard, boardReadsWav, boardName, boardAlbum, findLoops, downloadLoops, deleteLoop, loopName };
