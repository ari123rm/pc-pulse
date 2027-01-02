(function () {
  window.PCP = window.PCP || {};
  const APP_VERSION = '__APP_VERSION__';
  const FPS_MILESTONES = [60, 120, 144, 240, 300, 350, 400, 450, 500, 550, 600, 650, 700, 750, 800, 850, 900, 950, 1000];
  const DEFAULT_FPS_GOALS = { valorant: 300, lol: 144, minecraft: 144 };
  const DEFAULT_SELECTED_GAMES = ['valorant', 'cs2', 'lol', 'minecraft', 'deadlock', 'rocket_league'];

  const FIX_LABELS = {
    goto_apps: 'Escolher apps',
    competitive: 'Apps & Limpeza',
    clean_temp: 'Limpar %TEMP%',
    win11: 'Otimizar Win11',
    network: 'Otimizar Rede',
    hyperv_off: 'Hyper-V OFF',
    hyperv_on: 'Hyper-V ON',
    open_cpuz: 'Baixar CPU-Z',
    open_bufferbloat: 'Testar Bufferbloat'
  };

  const prefs = (window.__PCPULSE_PREFS && typeof window.__PCPULSE_PREFS === 'object') ? window.__PCPULSE_PREFS : {};
  prefs.fpsGoals = Object.assign({}, DEFAULT_FPS_GOALS, (prefs.fpsGoals && typeof prefs.fpsGoals === 'object') ? prefs.fpsGoals : {});
  if (!Array.isArray(prefs.selectedGames)) prefs.selectedGames = null;
  prefs.mascotMode = (prefs.mascotMode === 'pro') ? 'pro' : 'tsundere';
  if (typeof prefs.lastScore !== 'number' || isNaN(prefs.lastScore)) prefs.lastScore = null;
  if (typeof prefs.lastGrade !== 'string') prefs.lastGrade = null;
  if (typeof prefs.scanCount !== 'number' || isNaN(prefs.scanCount)) prefs.scanCount = 0;

  const state = {
    lastData: null,
    lastLogsText: '',
    lastTraceText: '',
    logsTab: 'trace',
    logsFilter: '',
    logsQuick: 'all',
    pendingUpdate: null,
    currentTab: 'overview',
    breakdownTab: 'loss',
    bdTabUserPicked: false,
    showAllWins: false,
    diagTab: 'issues',
    pcSubTab: 'cpu_mb',
    selectedGameId: 'valorant',
    gameSubTab: 'score',
    gameCfgTab: 'config',
    catalogFilter: 'all',
    catalogSearch: '',
    appsFilter: 'suggested',
    appsSearch: '',
    appChoices: new Map(),
    holdMascotUntil: 0
  };

  function post(msg) {
    if (window.ipc && typeof window.ipc.postMessage === 'function') {
      window.ipc.postMessage(JSON.stringify(msg));
    }
  }

  let jsErrGuard = false;
  function sendJsError(msg) {
    if (jsErrGuard) return;
    jsErrGuard = true;
    try { post({ cmd: 'js_log', level: 'ERROR', text: String(msg || 'erro JS') }); } catch {}
    jsErrGuard = false;
  }
  window.addEventListener('error', e => {
    const loc = e.filename ? ` (${e.filename}:${e.lineno}:${e.colno})` : '';
    sendJsError(`${e.message || 'Erro de script'}${loc}`);
  });
  window.addEventListener('unhandledrejection', e => {
    const reason = e.reason && e.reason.message ? e.reason.message : String(e.reason || 'Promise rejeitada');
    sendJsError(`UnhandledRejection: ${reason}`);
  });

  function esc(str) {
    return String(str ?? '').replace(/[&<>"']/g, s => ({
      '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
    }[s]));
  }

  let toastTimer = null;
  function showToast(text) {
    const el = document.getElementById('toast');
    if (!el) return;
    el.textContent = text;
    el.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.classList.remove('show'), 3600);
  }

  function persistPrefs() {
    try {
      if (prefs.colorScheme === 'light' || prefs.colorScheme === 'dark') {
        localStorage.setItem('color-scheme', prefs.colorScheme);
      }
      if (prefs.mascotHidden) localStorage.setItem('pcpulse-mascot-hidden', '1');
      else localStorage.removeItem('pcpulse-mascot-hidden');
      localStorage.setItem('pcpulse-mascot-mode', prefs.mascotMode);
      for (const k of Object.keys(prefs.fpsGoals || {})) {
        localStorage.setItem('pcpulse-fps-goal-' + k, String(prefs.fpsGoals[k]));
      }
    } catch {}
    post({ cmd: 'save_prefs', text: JSON.stringify(prefs) });
  }

  function getFpsGoal(gameId) {
    const mem = parseInt(prefs.fpsGoals[gameId], 10);
    if (!isNaN(mem) && mem >= 30 && mem <= 1500) return mem;
    return DEFAULT_FPS_GOALS[gameId] || 240;
  }

  function setFpsGoal(gameId, val) {
    const n = Math.max(30, Math.min(1500, Math.round(Number(val) || 0)));
    if (!n) return;
    prefs.fpsGoals[gameId] = n;
    persistPrefs();
  }

  function getSelectedGames(data) {
    const allIds = ((data && data.supportedGames) || []).map(g => g.id);
    if (Array.isArray(prefs.selectedGames) && prefs.selectedGames.length > 0) {
      const valid = prefs.selectedGames.filter(id => allIds.includes(id));
      if (valid.length > 0) return valid;
    }
    const installed = ((data && data.supportedGames) || []).filter(g => g.installed).map(g => g.id);
    const seed = installed.length > 0 ? installed : DEFAULT_SELECTED_GAMES;
    return seed.filter(id => allIds.includes(id));
  }

  function setSelectedGames(list) {
    prefs.selectedGames = [...new Set(list)];
    persistPrefs();
  }

  function findCheckById(id) {
    const data = state.lastData;
    if (!data) return null;
    for (const cat of (data.categories || [])) {
      for (const c of (cat.checks || [])) {
        if (c.id === id) return c;
      }
    }
    if (data.gameScores) {
      for (const k of Object.keys(data.gameScores)) {
        const gs = data.gameScores[k];
        for (const c of [...(gs.configChecks || []), ...(gs.graphicsChecks || [])]) {
          if (c.id === id) return c;
        }
      }
    }
    return null;
  }

  function renderItemCard(c, opts) {
    opts = opts || {};
    const lbl = c.status === 'ok' ? 'OK' : (c.status === 'warn' ? 'Aviso' : (c.status === 'info' ? 'Info' : 'Ação'));
    const ptsHtml = opts.showPts
      ? (c.lostPts !== undefined
          ? `<span class="pts-neg ${c.status === 'warn' ? 'warn' : ''} num">-${c.lostPts} pts</span>`
          : (c.gainedPts !== undefined ? `<span class="pts-pos num">+${c.gainedPts} pts</span>` : ''))
      : '';
    const sub = opts.subText !== undefined ? opts.subText : (c.value || '');
    const fixTxt = (c.status !== 'ok' && c.fix) ? c.fix : (opts.showDetail && c.detail ? c.detail : '');
    const fixBtn = c.fixAction
      ? `<button type="button" class="mini ${c.status === 'action' ? 'primary' : ''}" data-fix="${esc(c.fixAction)}">${esc(FIX_LABELS[c.fixAction] || 'Corrigir')}</button>`
      : '';
    return `
      <div class="item-card ${esc(c.status)}" data-tip-id="${esc(c.id)}" title="Clique para ver dica personalizada">
        <div class="item-body">
          <div class="item-title">
            <span class="badge ${esc(c.status)}">${lbl}</span>
            <span>${esc(c.title)}</span>
            ${c.impact && opts.showImpact ? `<span class="badge neutral">${esc(c.impact)}</span>` : ''}
          </div>
          <div class="item-val"><strong>${esc(sub)}</strong>${opts.extraMeta ? ' · ' + esc(opts.extraMeta) : ''}</div>
          ${fixTxt ? `<div class="item-fix">${esc(fixTxt)}</div>` : ''}
        </div>
        <div class="item-side">
          ${ptsHtml}
          ${fixBtn}
        </div>
      </div>
    `;
  }

  window.PCP.APP_VERSION = APP_VERSION;
  window.PCP.FPS_MILESTONES = FPS_MILESTONES;
  window.PCP.DEFAULT_SELECTED_GAMES = DEFAULT_SELECTED_GAMES;
  window.PCP.FIX_LABELS = FIX_LABELS;
  window.PCP.prefs = prefs;
  window.PCP.state = state;
  window.PCP.post = post;
  window.PCP.sendJsError = sendJsError;
  window.PCP.esc = esc;
  window.PCP.showToast = showToast;
  window.PCP.persistPrefs = persistPrefs;
  window.PCP.getFpsGoal = getFpsGoal;
  window.PCP.setFpsGoal = setFpsGoal;
  window.PCP.getSelectedGames = getSelectedGames;
  window.PCP.setSelectedGames = setSelectedGames;
  window.PCP.findCheckById = findCheckById;
  window.PCP.renderItemCard = renderItemCard;
})();
