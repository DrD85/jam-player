// Jam Player - macOS app shell (Electron) around the player page.
// The page itself is app/index.html (copied from ../index.html by build.sh).
const { app, BrowserWindow, dialog, ipcMain, Menu, protocol, session, shell, systemPreferences } = require('electron');
const fs = require('fs');
const path = require('path');
const { registerJam, removeConverted, privileged, allowed } = require('./jam');
const { registerBoard } = require('./board');
const { registerMeter } = require('./meter');
const { LARGE, MINI, onScreen, setMini, setLarge } = require('./view');

protocol.registerSchemesAsPrivileged([privileged]);   // jamfile://, the folder's files for the page (jam.js)

const settingsFile = () => path.join(app.getPath('userData'), 'settings.json');
function readSettings() {
  try { return JSON.parse(fs.readFileSync(settingsFile(), 'utf8')); } catch (err) { return {}; }
}
function writeSettings(settings) {
  try { fs.writeFileSync(settingsFile(), JSON.stringify(settings)); } catch (err) { /* not important enough to fail */ }
}

// Zoom like in Chrome: Cmd + / Cmd - step through these factors, Cmd 0 returns to 100 %. The zoom is kept for the next start.
const ZOOM_STEPS = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2];
function nextZoom(current, direction) {
  if (direction === 0) return 1;
  const steps = direction > 0 ? ZOOM_STEPS : ZOOM_STEPS.slice().reverse();
  return steps.find(step => (direction > 0 ? step > current + 0.001 : step < current - 0.001)) || steps[steps.length - 1];
}
function zoom(win, direction) {
  if (!win) return;
  const factor = nextZoom(win.webContents.getZoomFactor(), direction);
  win.webContents.setZoomFactor(factor);
  writeSettings({ ...readSettings(), zoom: factor });
}

function buildMenu() {
  const focused = () => BrowserWindow.getFocusedWindow() || BrowserWindow.getAllWindows()[0];
  const send = command => { const win = focused(); if (win) win.webContents.send('jam:menu', command); };
  Menu.setApplicationMenu(Menu.buildFromTemplate([
    { role: 'appMenu' },
    { label: 'File', submenu: [{ label: 'Open Folder…', accelerator: 'CommandOrControl+O', click: () => send('open') }, { type: 'separator' }, { role: 'close' }] },
    { role: 'editMenu' },
    {
      label: 'View',
      submenu: [
        { label: 'Mini Player / Large View', accelerator: 'CommandOrControl+Shift+M', click: () => send('view') },
        { label: 'Keep on Top', type: 'checkbox', checked: Boolean(readSettings().onTop),
          click: item => { writeSettings({ ...readSettings(), onTop: item.checked }); BrowserWindow.getAllWindows().forEach(win => win.setAlwaysOnTop(item.checked, 'floating')); } },
        { type: 'separator' },
        { label: 'Actual Size', accelerator: 'CommandOrControl+0', registerAccelerator: false, click: () => zoom(focused(), 0) },
        { label: 'Zoom In', accelerator: 'CommandOrControl+Plus', registerAccelerator: false, click: () => zoom(focused(), 1) },
        { label: 'Zoom Out', accelerator: 'CommandOrControl+-', registerAccelerator: false, click: () => zoom(focused(), -1) },
        { type: 'separator' },
        { role: 'togglefullscreen' },
        { type: 'separator' },
        { role: 'reload' },
        { role: 'toggleDevTools' }
      ]
    },
    { role: 'windowMenu' }
  ]));
}

function createWindow() {
  const settings = readSettings();
  const mini = settings.view === 'mini';
  const height = mini ? Math.max(50, Number(settings.miniHeight) || 66) : 0;
  const saved = mini ? (onScreen(settings.mini) ? settings.mini : null) : (onScreen(settings.large) ? settings.large : null);
  const win = new BrowserWindow({
    ...(saved ? { x: saved.x, y: saved.y, width: saved.width } : { width: mini ? MINI.width : LARGE.width }),
    height: mini ? height : saved ? saved.height : LARGE.height,
    minWidth: mini ? MINI.minWidth : LARGE.minWidth,
    minHeight: mini ? height : LARGE.minHeight,
    ...(mini ? { maxHeight: height } : {}),
    title: 'Jam Player',
    backgroundColor: '#000000',
    // No title bar: the window buttons sit in the page's top bar (large view) or player bar (mini player), centred
    // on it; the page leaves room for them and lets those bars move the window.
    titleBarStyle: 'hiddenInset',
    trafficLightPosition: { x: 20, y: 27 },
    alwaysOnTop: Boolean(settings.onTop),
    webPreferences: {
      contextIsolation: true,
      sandbox: true,
      backgroundThrottling: false,   // the next track starts on time while the window is hidden
      preload: path.join(__dirname, 'preload.js')
    }
  });
  win.isMini = mini;
  if (settings.onTop) win.setAlwaysOnTop(true, 'floating');

  // Cmd + (also Cmd = and the keypad +), Cmd -, Cmd 0
  win.webContents.on('before-input-event', (event, input) => {
    if (input.type !== 'keyDown' || !(input.meta || input.control) || input.alt) return;
    const direction = { '+': 1, '=': 1, '-': -1, '0': 0 }[input.key];
    if (direction === undefined) return;
    event.preventDefault();
    zoom(win, direction);
  });
  win.webContents.on('did-finish-load', () => {
    const zoomSaved = Number(readSettings().zoom);
    if (ZOOM_STEPS.includes(zoomSaved)) win.webContents.setZoomFactor(zoomSaved);
  });

  // Where each view was: kept for the next time.
  let saveTimer = null;
  const remember = () => {
    clearTimeout(saveTimer);
    saveTimer = setTimeout(() => {
      if (win.isDestroyed() || win.isFullScreen()) return;
      writeSettings({ ...readSettings(), [win.isMini ? 'mini' : 'large']: win.getBounds() });
    }, 400);
  };
  win.on('move', remember);
  win.on('resize', remember);

  // In full screen the window buttons are hidden, so the bars need no room for them.
  win.on('enter-full-screen', () => win.webContents.send('jam:menu', 'fullscreen-on'));
  win.on('leave-full-screen', () => win.webContents.send('jam:menu', 'fullscreen-off'));

  win.webContents.setWindowOpenHandler(({ url }) => {
    shell.openExternal(url);
    return { action: 'deny' };
  });
  // A file dropped outside the page's own handling must not replace the page.
  win.webContents.on('will-navigate', event => event.preventDefault());

  win.on('closed', () => stopMeter());
  win.loadFile(path.join(__dirname, 'app', 'index.html'));
}

ipcMain.on('jam:view', (event, options) => {
  const win = BrowserWindow.fromWebContents(event.sender);
  if (!win || !options) return;
  if (options.mini && Number.isFinite(options.height)) setMini(win, options.height, { readSettings, writeSettings });
  else if (!options.mini) setLarge(win, { readSettings, writeSettings });
});

// The LUFS meter listens to the Nano's USB audio, which is an audio input ("microphone") for macOS: macOS asks the user
// once. Its samples come from the nano-meter helper next to the app's executable (in a development run:
// mac-app/native/), because the page cannot read the Nano's channels 3/4.
function askForAudioInput() {
  if (process.platform !== 'darwin') return Promise.resolve(true);
  return systemPreferences.askForMediaAccess('microphone').catch(() => false);
}
let stopMeter = () => {};
const helper = name => (app.isPackaged ? path.join(path.dirname(process.execPath), name) : path.join(__dirname, 'native', name));

app.whenReady().then(() => {
  stopMeter = registerMeter({ ipcMain, helperPath: helper('nano-meter'), askAccess: askForAudioInput });
  // MIDI for the controller; should the page ask for an audio input itself, only audio is let through (no camera).
  session.defaultSession.setPermissionRequestHandler((webContents, permission, callback, details) => {
    if (permission !== 'media') { callback(true); return; }
    if ((details.mediaTypes || []).includes('video')) { callback(false); return; }
    askForAudioInput().then(callback);
  });
  buildMenu();
  registerJam({ ipcMain, dialog, protocol, BrowserWindow, readSettings, writeSettings });
  // "Send to the Nano Board" and "Loops from the board" (board.js)
  registerBoard({ ipcMain, readSettings, writeSettings, allowed, dialog, shell, BrowserWindow });
  createWindow();
  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => app.quit());
app.on('will-quit', () => { stopMeter(); removeConverted(); });
