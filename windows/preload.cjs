const { contextBridge, ipcRenderer } = require('electron');
contextBridge.exposeInMainWorld('meeting', {
  cmd: (op, data) => ipcRenderer.invoke('cmd', op, data),
  send: (bytes) => ipcRenderer.send('pcm', bytes),
  events: (handler) => ipcRenderer.on('notice', (_, kind, data) => handler(kind, data)),
});
