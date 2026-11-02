// The two sizes of the player's one window: the large view (record, list) and the mini player, just as high as its
// bar (and the list under it, when shown). Each keeps its own place on the screen (in settings.json).
const { screen } = require('electron');

const LARGE = { width: 1280, height: 880, minWidth: 760, minHeight: 700 };   // (the LUFS meter on top needs the height)
const MINI = { width: 1240, minWidth: 640 };
const onScreen = bounds => bounds && Number.isFinite(bounds.x) && screen.getAllDisplays().some(display => {
  const area = display.workArea;
  return bounds.x < area.x + area.width - 40 && bounds.x + bounds.width > area.x + 40 && bounds.y >= area.y - 10 && bounds.y < area.y + area.height - 40;
});

function setMini(win, height, { readSettings, writeSettings }) {
  const h = Math.max(50, Math.min(1000, Math.round(height * win.webContents.getZoomFactor())));
  const settings = readSettings();
  if (!win.isMini) {
    if (win.isFullScreen()) { win.once('leave-full-screen', () => setMini(win, height, { readSettings, writeSettings })); win.setFullScreen(false); return; }
    settings.large = win.getBounds();
    win.isMini = true;
    const saved = onScreen(settings.mini) ? settings.mini : null;
    const now = win.getBounds();
    win.setMinimumSize(MINI.minWidth, h);
    win.setMaximumSize(10000, h);
    win.setBounds({ x: saved ? saved.x : now.x, y: saved ? saved.y : now.y, width: saved ? saved.width : Math.min(MINI.width, now.width + 200), height: h });
  } else {
    win.setMinimumSize(MINI.minWidth, h);
    win.setMaximumSize(10000, h);
    win.setBounds({ ...win.getBounds(), height: h });   // the top edge stays: the list opens downwards
  }
  writeSettings({ ...settings, view: 'mini', miniHeight: h });
}

function setLarge(win, { readSettings, writeSettings }) {
  const settings = readSettings();
  if (win.isMini) {
    settings.mini = win.getBounds();
    win.isMini = false;
    win.setMaximumSize(0, 0);   // no limit
    win.setMinimumSize(LARGE.minWidth, LARGE.minHeight);
    if (onScreen(settings.large)) win.setBounds(settings.large);
    else { win.setSize(LARGE.width, LARGE.height); win.center(); }
  }
  writeSettings({ ...settings, view: 'large' });
}

module.exports = { LARGE, MINI, onScreen, setMini, setLarge };
