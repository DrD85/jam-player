// Bridge between the player page and the app (jam.js, meter.js, main.js). The page gets these functions and nothing
// else of Electron (the folder's files it reads from their jamfile:// addresses); without them (in Chrome) it chooses
// folders and reads files itself, and the LUFS meter opens the audio input itself (on a Mac only channels 1/2).
const { contextBridge, ipcRenderer, webUtils } = require('electron');

contextBridge.exposeInMainWorld('jamHost', {
  pick: () => ipcRenderer.invoke('jam:pick'),                    // macOS folder dialog -> { root, name, files } or null
  last: () => ipcRenderer.invoke('jam:last'),                    // the folder of last time, or null
  list: paths => ipcRenderer.invoke('jam:list', paths),          // dropped files / folders -> { root, name, files } or { error }
  convert: file => ipcRenderer.invoke('jam:convert', file),      // Apple Lossless, AIFF, CAF as WAV: { url } or { error }
  pathOf: file => webUtils.getPathForFile(file),
  view: options => ipcRenderer.send('jam:view', options),        // { mini, height }: the window of the mini player
  sendToBoard: options => ipcRenderer.invoke('board:send', options),   // { tracks, everything } -> { sent, skipped, failed } or { error }
  onBoard: handler => {                                          // { kind: 'track', index, name, status, progress } while sending
    ipcRenderer.removeAllListeners('board:event');
    ipcRenderer.on('board:event', (event, data) => handler(data));
  },
  // Loops from the board (board.js): the looper's loops it saved on its card
  loopsList: () => ipcRenderer.invoke('loops:list'),             // -> { host, card, folder, loops: [{ name, size, onMac }] } or { error, folder }
  loopsFolder: () => ipcRenderer.invoke('loops:folder'),         // macOS folder dialog -> the folder (kept) or null
  loopsDownload: names => ipcRenderer.invoke('loops:download', { names }),   // -> { downloaded, onMac, failed } or { error }
  loopsDelete: name => ipcRenderer.invoke('loops:delete', { name }),         // -> { ok } or { error }
  loopsShow: () => ipcRenderer.invoke('loops:show'),             // the folder in the Finder
  loopsChoose: () => ipcRenderer.invoke('loops:choose'),         // macOS file dialog -> the chosen files (may be sent)
  loopsSend: files => ipcRenderer.invoke('loops:send', { files }),   // -> { sent, onBoard, refused, failed } or { error }
  onLoops: handler => {                                          // { kind: 'loop' | 'send', name, status, progress } while it runs
    ipcRenderer.removeAllListeners('loops:event');
    ipcRenderer.on('loops:event', (event, data) => handler(data));
  },
  onMenu: handler => {                                           // 'open', 'view', 'fullscreen-on', 'fullscreen-off'
    ipcRenderer.removeAllListeners('jam:menu');
    ipcRenderer.on('jam:menu', (event, command) => handler(command));
  }
});

// The LUFS meter of the large view: the nano-meter helper reads any channel pair with Core Audio (meter.js,
// native/nano-meter.swift - the same as in the Nano Cortex Editor and the LUFS Meter).
contextBridge.exposeInMainWorld('nanoMeter', {
  list: () => ipcRenderer.invoke('meter:list'),                  // { devices: [{ uid, name, channels, rate, default }] } or { error }
  start: options => ipcRenderer.invoke('meter:start', options),  // { uid, first } -> { name, channels, rate, first, count } or { error }
  stop: () => ipcRenderer.invoke('meter:stop'),
  onData: handler => {                                           // { p: [left, right], e, n } every 25 ms, or { error }
    ipcRenderer.removeAllListeners('meter:data');
    ipcRenderer.on('meter:data', (event, data) => handler(data));
  }
});
