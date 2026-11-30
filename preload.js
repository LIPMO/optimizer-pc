'use strict';

const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('gpuTurbo', {
  info: () => ipcRenderer.invoke('app:info'),
  relaunchAdmin: () => ipcRenderer.invoke('app:relaunchAdmin'),
  openDataDir: () => ipcRenderer.invoke('app:openDataDir'),
  openExternal: (url) => ipcRenderer.invoke('shell:openExternal', url),

  status: () => ipcRenderer.invoke('engine:status'),
  apply: (preset, tweaks, restorePoint) => ipcRenderer.invoke('engine:apply', { preset, tweaks, restorePoint }),
  restore: () => ipcRenderer.invoke('engine:restore'),
  restorePoint: () => ipcRenderer.invoke('engine:restorePoint'),
  downloadNpi: () => ipcRenderer.invoke('engine:downloadNpi'),

  listApps: () => ipcRenderer.invoke('apps:list'),
  setApp: (exe, pref) => ipcRenderer.invoke('apps:set', { exe, pref }),
  pickExe: () => ipcRenderer.invoke('apps:pick'),

  startMonitor: (intervalMs) => ipcRenderer.invoke('monitor:start', intervalMs),
  stopMonitor: () => ipcRenderer.invoke('monitor:stop'),

  onLog: (cb) => {
    const fn = (_e, evt) => cb(evt);
    ipcRenderer.on('engine:log', fn);
    return () => ipcRenderer.removeListener('engine:log', fn);
  },
  onMonitor: (cb) => {
    const fn = (_e, data) => cb(data);
    ipcRenderer.on('monitor:data', fn);
    return () => ipcRenderer.removeListener('monitor:data', fn);
  },
});
