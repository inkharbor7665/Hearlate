const { contextBridge, ipcRenderer } = require('electron');
contextBridge.exposeInMainWorld('review', (message) => ipcRenderer.invoke('review', message));
