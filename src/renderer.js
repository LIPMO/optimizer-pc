'use strict';

(() => {
  const api = window.gpuTurbo;
  const C = window.CATALOG;
  const $ = (sel, root = document) => root.querySelector(sel);
  const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

  const HISTORY = 60;
  const state = {
    info: null,
    status: null,
    gpuIndex: 0,
    busy: false,
    history: { temp: [], util: [], clock: [], power: [] },
    last: null,
    selections: { HautePerf: new Set(C.presets.HautePerf.tweaks), FullPerf: new Set(C.presets.FullPerf.tweaks) },
    unreadLogs: 0,
    modalOpen: false,
  };

  /* ------------------------------------------------------------ utilitaires */

  function el(tag, attrs = {}, ...children) {
    const node = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (v == null || v === false) continue;
      if (k === 'class') node.className = v;
      else if (k === 'text') node.textContent = v;
      else if (k.startsWith('on') && typeof v === 'function') node.addEventListener(k.slice(2), v);
      else node.setAttribute(k, v === true ? '' : v);
    }
    for (const c of children.flat()) {
      if (c == null || c === false) continue;
      node.append(c instanceof Node ? c : document.createTextNode(String(c)));
    }
    return node;
  }

  function svgCheck() {
    const ns = 'http://www.w3.org/2000/svg';
    const s = document.createElementNS(ns, 'svg');
    s.setAttribute('viewBox', '0 0 24 24');
    const p = document.createElementNS(ns, 'path');
    p.setAttribute('d', 'M5 12.5l4.5 4.5L19 7.5');
    s.append(p);
    return s;
  }

  const fmt = (v, digits = 0) => (v == null || Number.isNaN(v) ? '—' : Number(v).toFixed(digits));
  const presetLabel = (p) => (C.presets[p] ? C.presets[p].label : p);

  function readPref(key, fallback) {
    try { const v = localStorage.getItem(key); return v == null ? fallback : JSON.parse(v); } catch { return fallback; }
  }
  function writePref(key, value) {
    try { localStorage.setItem(key, JSON.stringify(value)); } catch { /* stockage indisponible */ }
  }

  function toast(msg, level = 'ok', ms = 4200) {
    const t = el('div', { class: `toast ${level}`, text: msg });
    $('#toasts').append(t);
    setTimeout(() => t.remove(), ms);
  }

  /* ------------------------------------------------------------ navigation */

  function showView(name) {
    $$('.nav-item').forEach((b) => b.classList.toggle('active', b.dataset.view === name));
    $$('.view').forEach((v) => v.classList.toggle('active', v.id === `view-${name}`));
    if (name === 'log') {
      state.unreadLogs = 0;
      $('#logBadge').hidden = true;
      const con = $('#console');
      con.scrollTop = con.scrollHeight;
    }
    if (name === 'apps') loadApps();
    if (name === 'dashboard') requestAnimationFrame(drawAllSparks);
  }

  /* ------------------------------------------------------------ journal */

  const LEVEL_ICON = { ok: '✓', warn: '!', err: '✕', step: '›', info: '·' };

  function logLine(evt, target) {
    const time = new Date().toLocaleTimeString('fr-FR');
    const level = LEVEL_ICON[evt.level] ? evt.level : 'info';
    return el('div', { class: `line ${level}` },
      el('span', { class: 't', text: time }),
      el('span', { class: 'lvl', text: LEVEL_ICON[level] }),
      el('span', { class: 'm', text: evt.msg || '' }));
  }

  function appendLog(evt) {
    const con = $('#console');
    con.append(logLine(evt));
    while (con.childElementCount > 2000) con.firstElementChild.remove();
    con.scrollTop = con.scrollHeight;

    if (state.modalOpen) {
      const mc = $('#modalConsole');
      mc.append(logLine(evt));
      mc.scrollTop = mc.scrollHeight;
    }
    if (!$('#view-log').classList.contains('active')) {
      state.unreadLogs++;
      const b = $('#logBadge');
      b.textContent = state.unreadLogs > 99 ? '99+' : String(state.unreadLogs);
      b.hidden = false;
    }
  }

  /* ------------------------------------------------------------ bannière / admin */

  function renderEnvironment() {
    const info = state.info;
    const pill = $('#adminPill');
    const banner = $('#banner');
    banner.replaceChildren();
    banner.hidden = true;
    banner.className = 'banner';
    $('#version').textContent = info ? `Version ${info.version}` : '';

    if (!info || !info.isWindows) {
      pill.className = 'pill warn';
      pill.lastElementChild.textContent = 'Windows requis';
      banner.hidden = false;
      banner.classList.add('err');
      banner.append(el('span', { text: 'GPU Turbo fonctionne sous Windows 10/11 avec une carte NVIDIA. Les optimisations sont désactivées sur ce système.' }));
      return;
    }

    if (info.isAdmin) {
      pill.className = 'pill ok';
      pill.lastElementChild.textContent = 'Administrateur';
    } else {
      pill.className = 'pill warn';
      pill.lastElementChild.textContent = 'Mode limité';
      banner.hidden = false;
      banner.append(
        el('span', { text: 'Les droits administrateur sont nécessaires pour appliquer les optimisations.' }),
        el('button', { class: 'btn small primary', text: 'Relancer en administrateur', onclick: () => api.relaunchAdmin() })
      );
    }

    if (!info.hasNvidiaSmi && info.isAdmin) {
      banner.hidden = false;
      banner.append(el('span', { text: 'nvidia-smi introuvable : installez ou mettez à jour le pilote NVIDIA pour la surveillance en temps réel.' }));
    }
  }

  function canApply() {
    return !!(state.info && state.info.isWindows && state.info.isAdmin) && !state.busy;
  }

  function updateButtons() {
    const ok = canApply();
    $$('[data-apply], [data-quick], [data-action], #npiBtn').forEach((b) => { b.disabled = !ok; });
    for (const p of Object.keys(C.presets)) {
      const btn = $(`[data-apply="${p}"]`);
      if (btn && state.selections[p].size === 0) btn.disabled = true;
    }
  }

  /* ------------------------------------------------------------ statut */

  async function refreshStatus({ quiet = false } = {}) {
    if (!state.info || !state.info.isWindows) { renderStatus(); return; }
    const btn = $('#refreshStatus');
    btn.disabled = true;
    const res = await api.status();
    btn.disabled = false;
    if (res.ok) {
      state.status = res.data;
    } else if (!quiet) {
      toast(res.error || 'Impossible de lire l\'état du système.', 'err');
    }
    renderStatus();
  }

  function currentStaticGpu() {
    const gpus = (state.status && state.status.gpus) || [];
    return gpus.find((g) => g.index === state.gpuIndex) || gpus[0] || null;
  }

  function renderStatus() {
    const s = state.status;
    const gpu = currentStaticGpu();
    const gpus = (s && s.gpus) || [];

    // Sélecteur multi-GPU
    const sel = $('#gpuSelect');
    if (gpus.length > 1) {
      sel.replaceChildren(...gpus.map((g) => el('option', { value: g.index, text: `GPU ${g.index} · ${g.name}` })));
      sel.value = String(state.gpuIndex);
      sel.hidden = false;
    } else {
      sel.hidden = true;
    }

    $('#gpuName').textContent = gpu ? gpu.name : (s ? 'Aucun GPU NVIDIA détecté' : '—');
    const meta = $('#gpuMeta');
    meta.replaceChildren();
    if (gpu) {
      if (gpu.driver) meta.append(el('span', { class: 'chip accent', text: `Pilote ${gpu.driver}` }));
      if (gpu.memTotalMiB) meta.append(el('span', { class: 'chip', text: `${(gpu.memTotalMiB / 1024).toFixed(0)} Go VRAM` }));
      if (gpu.pcieGenMax && gpu.pcieGenMax !== '[N/A]') meta.append(el('span', { class: 'chip', text: `PCIe ${gpu.pcieGenMax}.0 x${gpu.pcieWidthMax}` }));
      if (gpu.maxClockGr) meta.append(el('span', { class: 'chip', text: `Boost max ${fmt(gpu.maxClockGr)} MHz` }));
      if (gpu.powerMax) meta.append(el('span', { class: 'chip', text: `TDP ${fmt(gpu.powerDefault)}–${fmt(gpu.powerMax)} W` }));
    }

    // Profil actif
    const badge = $('#profileBadge');
    const preset = s && s.backup && s.backup.exists ? s.backup.preset : null;
    badge.className = `profile-badge ${preset || ''}`;
    badge.textContent = preset ? presetLabel(preset) : 'Par défaut';
    $('#profileDate').textContent = s && s.backup && s.backup.appliedAt
      ? `Appliqué le ${new Date(s.backup.appliedAt).toLocaleString('fr-FR', { dateStyle: 'short', timeStyle: 'short' })}`
      : 'Réglages Windows d\'origine';

    $('#dScheme').textContent = s && s.scheme ? (s.scheme.name || s.scheme.guid || '—') : '—';
    $('#dOs').textContent = s && s.os ? `${s.os.caption.replace('Microsoft ', '')} (${s.os.build})` : '—';
    if (gpu && gpu.powerLimit != null) $('#dPl').textContent = `${fmt(gpu.powerLimit)} W / max ${fmt(gpu.powerMax)} W`;

    renderStateList();
    updateButtons();
  }

  function renderStateList() {
    const list = $('#stateList');
    list.replaceChildren();
    const tweaks = (state.status && state.status.tweaks) || {};
    let active = 0;
    let total = 0;
    for (const [gid, gname] of Object.entries(C.groups)) {
      const ids = Object.keys(C.tweaks).filter((id) => C.tweaks[id].group === gid);
      if (!ids.length) continue;
      list.append(el('div', { class: 'state-group', text: gname }));
      for (const id of ids) {
        const v = tweaks[id];
        let cls = 'na';
        let txt = 'Inconnu';
        if (v === true) { cls = 'on'; txt = 'Actif'; active++; }
        else if (v === false) { cls = 'off'; txt = 'Inactif'; }
        else if (C.tweaks[id].group === 'driver') { txt = 'Non appliqué'; }
        else if (id === 'nv_telemetry' || id === 'nv_powerlimit') { txt = 'N/A'; }
        total++;
        list.append(el('div', { class: 'state-row' },
          el('span', { class: 'label', text: C.tweaks[id].label }),
          el('span', { class: `state ${cls}`, text: txt })));
      }
    }
    $('#tweakCount').textContent = state.status ? `${active} / ${total} actives` : '';
  }

  /* ------------------------------------------------------------ temps réel */

  function pushHistory(key, v) {
    const arr = state.history[key];
    arr.push(v);
    if (arr.length > HISTORY) arr.shift();
  }

  function onMonitor(data) {
    const live = $('#liveDot');
    if (!data || !data.available || !data.gpus || !data.gpus.length) {
      live.classList.remove('on');
      live.textContent = 'indisponible';
      return;
    }
    live.classList.add('on');
    live.textContent = 'en direct';

    const g = data.gpus.find((x) => x.index === state.gpuIndex) || data.gpus[0];
    state.last = g;
    pushHistory('temp', g.temp);
    pushHistory('util', g.util);
    pushHistory('clock', g.clock);
    pushHistory('power', g.power);

    $('#tempVal').textContent = fmt(g.temp);
    $('#utilVal').textContent = fmt(g.util);
    $('#clockVal').textContent = fmt(g.clock);
    $('#powerVal').textContent = fmt(g.power, 1);

    const temps = state.history.temp.filter((x) => x != null);
    $('#tempSub').textContent = temps.length ? `max ${Math.max(...temps)} °C` : '';
    $('#utilSub').textContent = g.memUtil != null ? `mémoire ${fmt(g.memUtil)} %` : '';
    $('#clockSub').textContent = g.clockMax ? `/ ${fmt(g.clockMax)}` : '';
    $('#powerSub').textContent = g.powerLimit ? `/ ${fmt(g.powerLimit)} W` : '';

    const tTile = $('.tile[data-metric="temp"]');
    tTile.classList.toggle('hot', g.temp >= 80 && g.temp < 87);
    tTile.classList.toggle('critical', g.temp >= 87);

    $('#dVram').textContent = g.memTotal ? `${fmt(g.memUsed)} / ${fmt(g.memTotal)} Mo` : '—';
    $('#dMem').textContent = g.memClock ? `${fmt(g.memClock)} / ${fmt(g.memClockMax)} MHz` : '—';
    $('#dFan').textContent = g.fan != null ? `${fmt(g.fan)} %` : 'Passif / N/A';
    $('#dPstate').textContent = g.pstate ? `${g.pstate}${g.pstate === 'P0' ? ' (performances max)' : ''}` : '—';
    $('#dPcie').textContent = g.pcieGen ? `Gen ${g.pcieGen} x${g.pcieWidth}` : '—';
    if (g.powerLimit) {
      const sg = currentStaticGpu();
      $('#dPl').textContent = sg && sg.powerMax ? `${fmt(g.powerLimit)} W / max ${fmt(sg.powerMax)} W` : `${fmt(g.powerLimit)} W`;
    }

    if ($('#view-dashboard').classList.contains('active')) drawAllSparks();
  }

  function cssVar(name) {
    return getComputedStyle(document.documentElement).getPropertyValue(name).trim();
  }

  function drawSpark(canvas, data, { max, color }) {
    const dpr = window.devicePixelRatio || 1;
    const w = canvas.clientWidth;
    const h = canvas.clientHeight;
    if (!w || !h) return;
    if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
    }
    const ctx = canvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    // ligne de base
    ctx.strokeStyle = cssVar('--border');
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(0, h - 0.5);
    ctx.lineTo(w, h - 0.5);
    ctx.stroke();

    const pts = data.map((v, i) => [i, v]).filter(([, v]) => v != null);
    if (pts.length < 2) return;
    const top = Math.max(max || 0, ...pts.map(([, v]) => v)) || 1;
    const step = w / (HISTORY - 1);
    const offset = (HISTORY - data.length) * step;
    const x = (i) => offset + i * step;
    const y = (v) => h - 3 - (v / top) * (h - 8);

    const grad = ctx.createLinearGradient(0, 0, 0, h);
    grad.addColorStop(0, color + '55');
    grad.addColorStop(1, color + '00');

    ctx.beginPath();
    pts.forEach(([i, v], k) => (k ? ctx.lineTo(x(i), y(v)) : ctx.moveTo(x(i), y(v))));
    ctx.lineTo(x(pts[pts.length - 1][0]), h);
    ctx.lineTo(x(pts[0][0]), h);
    ctx.closePath();
    ctx.fillStyle = grad;
    ctx.fill();

    ctx.beginPath();
    pts.forEach(([i, v], k) => (k ? ctx.lineTo(x(i), y(v)) : ctx.moveTo(x(i), y(v))));
    ctx.strokeStyle = color;
    ctx.lineWidth = 2;
    ctx.lineJoin = 'round';
    ctx.stroke();

    const [li, lv] = pts[pts.length - 1];
    ctx.beginPath();
    ctx.arc(x(li), y(lv), 3, 0, Math.PI * 2);
    ctx.fillStyle = color;
    ctx.fill();
  }

  function drawAllSparks() {
    const g = state.last || {};
    const sg = currentStaticGpu() || {};
    const accent = cssVar('--accent');
    drawSpark($('#sparkTemp'), state.history.temp, { max: 90, color: cssVar('--warn') });
    drawSpark($('#sparkUtil'), state.history.util, { max: 100, color: accent });
    drawSpark($('#sparkClock'), state.history.clock, { max: g.clockMax || sg.maxClockGr, color: cssVar('--info') });
    drawSpark($('#sparkPower'), state.history.power, { max: g.powerLimit || sg.powerMax, color: cssVar('--full') });
  }

  /* ------------------------------------------------------------ profils */

  function renderProfiles() {
    for (const preset of Object.keys(C.presets)) {
      const host = $(`[data-list="${preset}"]`);
      host.replaceChildren();
      const ids = C.presets[preset].tweaks;
      for (const [gid, gname] of Object.entries(C.groups)) {
        const groupIds = ids.filter((id) => C.tweaks[id].group === gid);
        if (!groupIds.length) continue;
        host.append(el('div', { class: 'tweak-group-title', text: gname }));
        for (const id of groupIds) {
          const t = C.tweaks[id];
          const checked = state.selections[preset].has(id);
          const input = el('input', { type: 'checkbox', checked, 'data-id': id });
          const row = el('label', { class: `tweak${checked ? '' : ' off'}` },
            input,
            el('span', { class: 'check' }, svgCheck()),
            el('div', {},
              el('div', { class: 'tweak-label', text: t.label }),
              el('div', { class: 'tweak-desc', text: t.desc })),
            el('span', { class: `chip ${preset === 'FullPerf' ? 'full' : 'accent'}`, text: t.values[preset] || '' }));
          input.addEventListener('change', () => {
            if (input.checked) state.selections[preset].add(id); else state.selections[preset].delete(id);
            row.classList.toggle('off', !input.checked);
            writePref(`sel.${preset}`, Array.from(state.selections[preset]));
            updateCounts();
            updateButtons();
          });
          host.append(row);
        }
      }
    }
    updateCounts();
  }

  function updateCounts() {
    for (const preset of Object.keys(C.presets)) {
      const n = state.selections[preset].size;
      const total = C.presets[preset].tweaks.length;
      $(`[data-count="${preset}"]`).textContent = `${n} / ${total} optimisations sélectionnées`;
    }
  }

  /* ------------------------------------------------------------ exécution (modale) */

  function openModal(title, sub) {
    state.modalOpen = true;
    $('#modalTitle').textContent = title;
    $('#modalSub').textContent = sub || '';
    $('#modalConsole').replaceChildren();
    $('#modalFoot').replaceChildren();
    $('#modalSpinner').className = 'spinner';
    $('#modal').hidden = false;
  }

  function finishModal(ok, title, sub) {
    $('#modalSpinner').className = `spinner ${ok ? 'done' : 'fail'}`;
    $('#modalTitle').textContent = title;
    $('#modalSub').textContent = sub || '';
    $('#modalFoot').replaceChildren(
      el('button', { class: 'btn primary', text: 'Fermer', onclick: closeModal })
    );
    $('#modalFoot .btn').focus();
  }

  function closeModal() {
    state.modalOpen = false;
    $('#modal').hidden = true;
  }

  function confirmModal(title, sub, confirmLabel, danger) {
    return new Promise((resolve) => {
      openModal(title, sub);
      $('#modalSpinner').className = 'spinner done';
      $('#modalConsole').hidden = true;
      const done = (v) => { $('#modalConsole').hidden = false; closeModal(); resolve(v); };
      $('#modalFoot').append(
        el('button', { class: 'btn ghost', text: 'Annuler', onclick: () => done(false) }),
        el('button', { class: `btn ${danger ? 'danger' : 'primary'}`, text: confirmLabel, onclick: () => done(true) })
      );
      $('#modalFoot .btn:last-child').focus();
    });
  }

  async function runTask(title, sub, fn, { successTitle, reboot } = {}) {
    if (!canApply()) return null;
    state.busy = true;
    updateButtons();
    openModal(title, sub);
    let res;
    try {
      res = await fn();
    } catch (e) {
      res = { ok: false, error: e.message };
    }
    state.busy = false;
    const errors = res && res.data && res.data.errors;
    if (res && res.ok && !errors) {
      const needReboot = reboot && res.data && res.data.rebootRecommended;
      finishModal(true, successTitle || 'Terminé', needReboot ? 'Redémarrez le PC pour que tous les réglages prennent effet.' : '');
      toast(successTitle || 'Terminé');
    } else if (res && res.ok) {
      finishModal(false, 'Terminé avec des avertissements', `${errors} erreur(s) — détails ci-dessus.`);
    } else {
      appendLog({ level: 'err', msg: (res && res.error) || 'Erreur inconnue' });
      finishModal(false, 'Échec', (res && res.error) || 'Erreur inconnue');
    }
    updateButtons();
    refreshStatus({ quiet: true });
    return res;
  }

  async function applyPreset(preset, tweaks) {
    const label = presetLabel(preset);
    const list = tweaks || Array.from(state.selections[preset]);
    if (!list.length) return;
    const ok = await confirmModal(
      `Appliquer le profil ${label} ?`,
      `${list.length} optimisations vont être appliquées. Les valeurs actuelles sont sauvegardées et restaurables à tout moment.`,
      `Appliquer ${label}`,
      preset === 'FullPerf'
    );
    if (!ok) return;
    const restorePoint = $('#restorePointToggle').checked;
    await runTask(`Application du profil ${label}…`, 'Ne fermez pas GPU Turbo pendant l\'opération.',
      () => api.apply(preset, list, restorePoint),
      { successTitle: `Profil ${label} appliqué`, reboot: true });
  }

  async function restoreAll() {
    const ok = await confirmModal('Restaurer les réglages d\'origine ?',
      'Toutes les modifications faites par GPU Turbo seront annulées.', 'Restaurer', false);
    if (!ok) return;
    await runTask('Restauration…', '', () => api.restore(), { successTitle: 'Réglages d\'origine restaurés', reboot: true });
  }

  /* ------------------------------------------------------------ jeux & applis */

  const PREF_LABELS = { 0: 'Laisser Windows décider', 1: 'Économie d\'énergie', 2: 'Hautes performances (NVIDIA)' };

  async function loadApps() {
    const host = $('#appList');
    if (!state.info || !state.info.isWindows) {
      host.replaceChildren(el('div', { class: 'empty' }, el('strong', { text: 'Disponible sous Windows' })));
      return;
    }
    const res = await api.listApps();
    renderApps(res.ok && res.data ? res.data.apps : []);
  }

  function renderApps(apps) {
    const host = $('#appList');
    host.replaceChildren();
    if (!apps || !apps.length) {
      host.append(el('div', { class: 'empty' },
        el('strong', { text: 'Aucun jeu configuré' }),
        'Ajoutez un jeu pour qu\'il utilise toujours la carte NVIDIA.'));
      return;
    }
    for (const a of apps) {
      const name = a.exe.split(/[\\/]/).pop();
      const select = el('select', { class: 'select' },
        ...[2, 1, 0].map((p) => el('option', { value: p, text: PREF_LABELS[p], selected: a.pref === p })));
      select.addEventListener('change', async () => {
        const r = await api.setApp(a.exe, select.value);
        if (!r.ok) toast(r.error || 'Échec', 'err'); else renderApps(r.data.apps);
      });
      host.append(el('div', { class: 'app-row' },
        el('div', { class: 'app-ico', text: name.charAt(0).toUpperCase() }),
        el('div', {},
          el('div', { class: 'app-name', text: name.replace(/\.exe$/i, '') }),
          el('div', { class: 'app-path', text: a.exists ? a.exe : `${a.exe} (introuvable)` })),
        select,
        el('button', {
          class: 'btn small ghost', text: 'Retirer',
          onclick: async () => {
            const r = await api.setApp(a.exe, '0');
            if (!r.ok) toast(r.error || 'Échec', 'err'); else renderApps(r.data.apps);
          },
        })));
    }
  }

  async function addApp() {
    if (!state.info || !state.info.isWindows) return;
    const exe = await api.pickExe();
    if (!exe) return;
    const r = await api.setApp(exe, '2');
    if (!r.ok) { toast(r.error || 'Échec', 'err'); return; }
    toast(`${exe.split(/[\\/]/).pop()} utilisera la carte NVIDIA`);
    renderApps(r.data.apps);
  }

  /* ------------------------------------------------------------ démarrage */

  function bind() {
    $('#nav').addEventListener('click', (e) => {
      const b = e.target.closest('.nav-item');
      if (b) showView(b.dataset.view);
    });
    $('#refreshStatus').addEventListener('click', () => refreshStatus());
    $('#gpuSelect').addEventListener('change', (e) => {
      state.gpuIndex = Number(e.target.value);
      for (const k of Object.keys(state.history)) state.history[k] = [];
      renderStatus();
    });

    $$('[data-quick]').forEach((b) => b.addEventListener('click', () => applyPreset(b.dataset.quick, C.presets[b.dataset.quick].tweaks)));
    $$('[data-apply]').forEach((b) => b.addEventListener('click', () => applyPreset(b.dataset.apply)));
    $$('[data-action="restore"]').forEach((b) => b.addEventListener('click', restoreAll));
    $$('[data-action="restorePoint"]').forEach((b) => b.addEventListener('click', () =>
      runTask('Création du point de restauration…', '', () => api.restorePoint(), { successTitle: 'Point de restauration terminé' })));

    $('#restorePointToggle').checked = readPref('restorePoint', true);
    $('#restorePointToggle').addEventListener('change', (e) => writePref('restorePoint', e.target.checked));

    $('#addApp').addEventListener('click', addApp);
    $('#clearLog').addEventListener('click', () => { $('#console').replaceChildren(); });
    $('#openDataDir').addEventListener('click', () => api.openDataDir());
    $('#npiBtn').addEventListener('click', () =>
      runTask('Installation de NVIDIA Profile Inspector…', '', () => api.downloadNpi(), { successTitle: 'Profile Inspector installé' }));
    $('#npiLink').addEventListener('click', () => api.openExternal('https://github.com/Orbmu2k/nvidiaProfileInspector'));

    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape' && state.modalOpen && !state.busy) closeModal();
    });
    window.addEventListener('resize', () => requestAnimationFrame(drawAllSparks));

    api.onLog(appendLog);
    api.onMonitor(onMonitor);
  }

  async function init() {
    for (const p of Object.keys(C.presets)) {
      const saved = readPref(`sel.${p}`, null);
      if (Array.isArray(saved)) state.selections[p] = new Set(saved.filter((id) => C.presets[p].tweaks.includes(id)));
    }
    bind();
    renderProfiles();
    appendLog({ level: 'info', msg: 'GPU Turbo démarré.' });
    state.unreadLogs = 0;
    $('#logBadge').hidden = true;

    state.info = await api.info();
    renderEnvironment();
    updateButtons();
    if (state.info.isWindows) {
      api.startMonitor(1000);
      await refreshStatus();
    } else {
      renderStatus();
    }
  }

  init();
})();
