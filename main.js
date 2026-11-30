'use strict';

const { app, BrowserWindow, ipcMain, dialog, shell } = require('electron');
const path = require('path');
const fs = require('fs');
const { spawn, execFile } = require('child_process');

const IS_WIN = process.platform === 'win32';
const PRESETS = ['HautePerf', 'FullPerf'];
const TWEAK_ID = /^[a-z0-9_]{2,32}$/;

let mainWindow = null;
let busy = false;
let monitorTimer = null;
let monitorRunning = false;

/* ------------------------------------------------------------------ chemins */

function enginePath() {
  return app.isPackaged
    ? path.join(process.resourcesPath, 'engine', 'engine.ps1')
    : path.join(__dirname, 'engine', 'engine.ps1');
}

function toolsDir() {
  return path.join(app.getPath('userData'), 'tools');
}

function findNvidiaSmi() {
  if (!IS_WIN) return null;
  const candidates = [
    path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'nvidia-smi.exe'),
    path.join(process.env.ProgramFiles || 'C:\\Program Files', 'NVIDIA Corporation', 'NVSMI', 'nvidia-smi.exe'),
  ];
  return candidates.find((p) => fs.existsSync(p)) || null;
}

/* ------------------------------------------------------------------ moteur PowerShell */

function sendLog(evt) {
  if (mainWindow && !mainWindow.isDestroyed()) mainWindow.webContents.send('engine:log', evt);
}

/**
 * Lance engine.ps1 et lit sa sortie JSON ligne par ligne.
 * Résout { ok, data, error }.
 */
function runEngine(args, { exclusive = false } = {}) {
  return new Promise((resolve) => {
    if (!IS_WIN) {
      resolve({ ok: false, error: 'GPU Turbo fonctionne uniquement sous Windows 10/11.' });
      return;
    }
    if (exclusive && busy) {
      resolve({ ok: false, error: 'Une opération est déjà en cours.' });
      return;
    }
    if (exclusive) busy = true;

    const ps = spawn(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', enginePath(), ...args, '-ToolsDir', toolsDir()],
      { windowsHide: true }
    );

    let buffer = '';
    let stderr = '';
    let result = null;
    let error = null;

    const handleLine = (line) => {
      const text = line.trim();
      if (!text) return;
      let evt;
      try {
        evt = JSON.parse(text);
      } catch {
        sendLog({ level: 'info', msg: text });
        return;
      }
      if (evt.type === 'log') sendLog(evt);
      else if (evt.type === 'result') result = evt.data;
      else if (evt.type === 'error') error = evt.msg;
    };

    ps.stdout.setEncoding('utf8');
    ps.stdout.on('data', (chunk) => {
      buffer += chunk;
      let idx;
      while ((idx = buffer.indexOf('\n')) >= 0) {
        handleLine(buffer.slice(0, idx));
        buffer = buffer.slice(idx + 1);
      }
    });
    ps.stderr.setEncoding('utf8');
    ps.stderr.on('data', (chunk) => { stderr += chunk; });

    ps.on('error', (err) => {
      if (exclusive) busy = false;
      resolve({ ok: false, error: `Impossible de lancer PowerShell : ${err.message}` });
    });

    ps.on('close', (code) => {
      if (buffer) handleLine(buffer);
      if (exclusive) busy = false;
      if (stderr.trim() && !error && code !== 0) error = stderr.trim().split('\n').slice(-3).join(' ');
      resolve({ ok: code === 0 && !error, data: result, error });
    });
  });
}

/* ------------------------------------------------------------------ admin */

function checkAdmin() {
  return new Promise((resolve) => {
    if (!IS_WIN) return resolve(false);
    execFile('net', ['session'], { windowsHide: true }, (err) => resolve(!err));
  });
}

function relaunchAsAdmin() {
  const exe = process.execPath.replace(/'/g, "''");
  // En développement, argv[1] vaut souvent "." : un processus élevé démarre dans System32, il faut un chemin absolu.
  const rawArgs = app.isPackaged ? process.argv.slice(1) : [app.getAppPath(), ...process.argv.slice(2)];
  const args = rawArgs.map((a) => `'${a.replace(/'/g, "''")}'`).join(',');
  const cmd = args
    ? `Start-Process -FilePath '${exe}' -ArgumentList ${args} -Verb RunAs`
    : `Start-Process -FilePath '${exe}' -Verb RunAs`;
  const ps = spawn('powershell.exe', ['-NoProfile', '-Command', cmd], { windowsHide: true, detached: true, stdio: 'ignore' });
  ps.on('close', (code) => { if (code === 0) app.quit(); });
  ps.unref();
}

/* ------------------------------------------------------------------ monitoring temps réel */

const MONITOR_FIELDS = [
  'index', 'name', 'temperature.gpu', 'utilization.gpu', 'utilization.memory',
  'clocks.gr', 'clocks.max.gr', 'clocks.mem', 'clocks.max.mem',
  'power.draw', 'power.limit', 'memory.used', 'memory.total',
  'fan.speed', 'pstate', 'pcie.link.gen.current', 'pcie.link.width.current',
];

function num(v) {
  const n = parseFloat(v);
  return Number.isFinite(n) ? n : null;
}

function pollGpu() {
  const smi = findNvidiaSmi();
  if (!smi) {
    mainWindow?.webContents.send('monitor:data', { available: false });
    return;
  }
  execFile(
    smi,
    [`--query-gpu=${MONITOR_FIELDS.join(',')}`, '--format=csv,noheader,nounits'],
    { windowsHide: true, timeout: 4000 },
    (err, stdout) => {
      if (!mainWindow || mainWindow.isDestroyed()) return;
      if (err) {
        mainWindow.webContents.send('monitor:data', { available: false, error: err.message });
        return;
      }
      const gpus = stdout.trim().split(/\r?\n/).filter(Boolean).map((line) => {
        const v = line.split(/,\s*/);
        return {
          index: num(v[0]), name: v[1],
          temp: num(v[2]), util: num(v[3]), memUtil: num(v[4]),
          clock: num(v[5]), clockMax: num(v[6]), memClock: num(v[7]), memClockMax: num(v[8]),
          power: num(v[9]), powerLimit: num(v[10]),
          memUsed: num(v[11]), memTotal: num(v[12]),
          fan: num(v[13]), pstate: v[14], pcieGen: v[15], pcieWidth: v[16],
        };
      });
      mainWindow.webContents.send('monitor:data', { available: true, t: Date.now(), gpus });
    }
  );
}

function startMonitor(intervalMs = 1000) {
  stopMonitor();
  monitorRunning = true;
  pollGpu();
  monitorTimer = setInterval(pollGpu, Math.max(500, Math.min(10000, intervalMs)));
}

function stopMonitor() {
  monitorRunning = false;
  if (monitorTimer) clearInterval(monitorTimer);
  monitorTimer = null;
}

/* ------------------------------------------------------------------ IPC */

function registerIpc() {
  ipcMain.handle('app:info', async () => ({
    platform: process.platform,
    isWindows: IS_WIN,
    isAdmin: await checkAdmin(),
    version: app.getVersion(),
    hasNvidiaSmi: !!findNvidiaSmi(),
  }));

  ipcMain.handle('app:relaunchAdmin', () => { relaunchAsAdmin(); return true; });

  ipcMain.handle('app:openDataDir', () => {
    const dir = path.join(process.env.ProgramData || app.getPath('userData'), 'GPUTurbo');
    fs.mkdirSync(dir, { recursive: true });
    return shell.openPath(dir);
  });

  ipcMain.handle('engine:status', () => runEngine(['-Action', 'Status']));

  ipcMain.handle('engine:apply', (_e, payload) => {
    const preset = payload?.preset;
    const tweaks = Array.isArray(payload?.tweaks) ? payload.tweaks : [];
    if (!PRESETS.includes(preset)) return { ok: false, error: 'Profil invalide.' };
    if (!tweaks.length || !tweaks.every((t) => typeof t === 'string' && TWEAK_ID.test(t))) {
      return { ok: false, error: 'Liste d\'optimisations invalide.' };
    }
    const args = ['-Action', 'Apply', '-Preset', preset, '-Tweaks', tweaks.join(',')];
    if (!payload.restorePoint) args.push('-NoRestorePoint');
    return runEngine(args, { exclusive: true });
  });

  ipcMain.handle('engine:restore', () => runEngine(['-Action', 'Restore'], { exclusive: true }));
  ipcMain.handle('engine:restorePoint', () => runEngine(['-Action', 'RestorePoint'], { exclusive: true }));
  ipcMain.handle('engine:downloadNpi', () => runEngine(['-Action', 'DownloadNpi'], { exclusive: true }));

  ipcMain.handle('apps:list', () => runEngine(['-Action', 'AppGpuList']));

  ipcMain.handle('apps:set', (_e, payload) => {
    const exe = String(payload?.exe || '');
    const pref = String(payload?.pref ?? '2');
    if (!['0', '1', '2'].includes(pref)) return { ok: false, error: 'Préférence invalide.' };
    if (!/\.exe$/i.test(exe) || !path.isAbsolute(exe)) return { ok: false, error: 'Choisissez un fichier .exe.' };
    if (pref !== '0' && !fs.existsSync(exe)) return { ok: false, error: 'Fichier introuvable.' };
    return runEngine(['-Action', 'AppGpuSet', '-Exe', exe, '-Pref', pref]);
  });

  ipcMain.handle('apps:pick', async () => {
    const res = await dialog.showOpenDialog(mainWindow, {
      title: 'Choisir le jeu ou l\'application',
      properties: ['openFile'],
      filters: [{ name: 'Programmes', extensions: ['exe'] }],
    });
    return res.canceled ? null : res.filePaths[0];
  });

  ipcMain.handle('monitor:start', (_e, intervalMs) => { startMonitor(Number(intervalMs) || 1000); return true; });
  ipcMain.handle('monitor:stop', () => { stopMonitor(); return true; });

  ipcMain.handle('shell:openExternal', (_e, url) => {
    const allowed = ['https://github.com/Orbmu2k/nvidiaProfileInspector', 'https://www.nvidia.com/'];
    if (typeof url === 'string' && allowed.some((a) => url.startsWith(a))) return shell.openExternal(url);
    return false;
  });
}

/* ------------------------------------------------------------------ fenêtre */

function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1280,
    height: 820,
    minWidth: 980,
    minHeight: 640,
    backgroundColor: '#0b0e0c',
    title: 'GPU Turbo',
    autoHideMenuBar: true,
    show: false,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  });

  mainWindow.loadFile(path.join(__dirname, 'src', 'index.html'));
  mainWindow.once('ready-to-show', () => mainWindow.show());

  // Pas de navigation ni de nouvelles fenêtres depuis l'interface
  mainWindow.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  mainWindow.webContents.on('will-navigate', (e) => e.preventDefault());

  mainWindow.on('closed', () => {
    stopMonitor();
    mainWindow = null;
  });
}

app.whenReady().then(() => {
  registerIpc();
  createWindow();
  app.on('activate', () => { if (BrowserWindow.getAllWindows().length === 0) createWindow(); });
});

app.on('window-all-closed', () => {
  stopMonitor();
  if (process.platform !== 'darwin') app.quit();
});
