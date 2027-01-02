(function () {
  const { APP_VERSION, state, prefs, persistPrefs, post, showToast, setFpsGoal, views, idol, catalog, apps, buildValNetRows } = window.PCP;

  const TAB_PANELS = ['overview', 'diag', 'pc', 'games', 'catalog', 'apps'];

  function switchTab(tab, forceMascot) {
    state.currentTab = tab;
    document.querySelectorAll('[data-tab]').forEach(btn => {
      const active = btn.getAttribute('data-tab') === tab;
      btn.classList.toggle('active', active);
      btn.setAttribute('aria-selected', String(active));
    });
    if (state.lastData) {
      for (const p of TAB_PANELS) {
        const el = document.getElementById('panel-' + p);
        if (el) el.classList.toggle('hidden', p !== tab);
      }
    }
    if (!idol.isScanning() && (forceMascot || Date.now() > state.holdMascotUntil)) {
      idol.refreshQueue(true);
    }
  }

  function startScan() {
    const scanBtn = document.getElementById('btn-scan');
    scanBtn.disabled = true; scanBtn.textContent = 'Analisando...';
    document.getElementById('loading-view').classList.remove('hidden');
    for (const p of TAB_PANELS) document.getElementById('panel-' + p).classList.add('hidden');
    idol.startScanLines();
    post({ cmd: 'scan' });
  }

  function triggerFix(action) {
    if (action === 'goto_apps' || action === 'competitive') {
      const dlg = document.getElementById('opt-dialog'); if (dlg.open) dlg.close();
      switchTab('apps', true); return;
    }
    if (action === 'open_cpuz') { post({ cmd: 'open_url', url: 'https://www.cpuid.com/softwares/cpu-z.html' }); return; }
    if (action === 'open_bufferbloat') { post({ cmd: 'open_url', url: 'https://www.waveform.com/tools/bufferbloat' }); return; }
    const dlg = document.getElementById('opt-dialog'); if (dlg.open) dlg.close();
    const scanBtn = document.getElementById('btn-scan');
    scanBtn.disabled = true; scanBtn.textContent = 'Aplicando...';
    idol.say(action === 'clean_temp' ? 'Limpando o %TEMP%... já reanaliso tudo.' : 'Confirma no UAC que eu já reanaliso tudo depois!', 'pout', true);
    showToast(action === 'clean_temp' ? 'Limpando arquivos temporários...' : 'Confirme no UAC — ao terminar o PC será reanalisado.');
    post({ cmd: 'fix', action });
  }

  function buildTextReport(data, md) {
    const b = md ? '**' : '';
    const lines = [
      `${b}PC Pulse v${APP_VERSION} — Relatório de Análise${b}`,
      `PC: ${data.computerName} | Data: ${data.timestamp}`,
      `${b}Score PC: ${data.score}/100 (Nota ${data.grade})${b} | OK: ${data.counts.ok} | Avisos: ${data.counts.warn} | Ações: ${data.counts.action}`,
      `- CPU: ${data.specs.cpu} (${data.specs.cpuCores})`,
      `- GPU: ${data.specs.gpu} (Driver ${data.specs.gpuDriver}, ${data.specs.gpuTemp})`,
      `- RAM: ${data.specs.ram} | BIOS: ${data.specs.motherboard} · ${data.specs.bios}`,
      ''
    ];
    const issues = [];
    for (const cat of (data.categories || [])) for (const c of cat.checks) if (c.status === 'action' || c.status === 'warn') issues.push(c);
    if (issues.length === 0) lines.push('Nenhuma pendência no PC!');
    else {
      lines.push(`${b}Pendências:${b}`);
      for (const c of issues) lines.push(`[${c.status === 'action' ? 'AÇÃO' : 'AVISO'}] ${c.title}: ${c.value}${c.fix ? ' -> ' + c.fix : ''}`);
    }
    return lines.join('\n');
  }

  function buildBugHeader(note) {
    const lines = [`Versão: PC Pulse v${APP_VERSION}`, `Relato: ${(note && note.trim()) || '(não informado)'}`];
    if (state.lastData && state.lastData.specs) {
      const s = state.lastData.specs;
      lines.push(`Specs: ${s.cpu} (${s.cpuCores}) | ${s.gpu} | ${s.ram}`);
      lines.push(`BIOS: ${s.motherboard} · ${s.bios} | OS: ${s.os} | Score: ${state.lastData.score}/100`);
    }
    return lines.join('\n');
  }

  function applyCustomGoal(gid) {
    const inp = document.getElementById('goal-custom-in-' + gid);
    const val = inp ? parseInt(inp.value, 10) : 0;
    if (isNaN(val) || val < 30 || val > 1500) { showToast('Escolha uma meta entre 30 e 1500 FPS.'); return; }
    setFpsGoal(gid, val);
    if (state.lastData) { views.renderGames(state.lastData); idol.refreshQueue(true); }
  }

  function render(data) {
    idol.stopScanLines();
    state.lastData = data;
    document.getElementById('loading-view').classList.add('hidden');
    const scanBtn = document.getElementById('btn-scan');
    scanBtn.disabled = false; scanBtn.textContent = 'Analisar PC';
    document.getElementById('btn-copy').disabled = false;
    document.getElementById('btn-export').disabled = false;

    views.renderOverview(data);
    views.renderDiagnostics(data);
    views.renderPc(data);
    views.renderGames(data);
    views.renderCatalog(data);
    views.renderApps(data, false);
    idol.onScanComplete(data);
    switchTab(state.currentTab, false);
  }

  // Theme toggle
  const metaScheme = document.querySelector('meta[name="color-scheme"]');
  const renderedScheme = () => (metaScheme.content === 'light' || metaScheme.content === 'dark') ? metaScheme.content : (window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
  document.getElementById('btn-theme').addEventListener('click', () => {
    const target = renderedScheme() === 'dark' ? 'light' : 'dark';
    prefs.colorScheme = target; persistPrefs(); metaScheme.content = target;
    idol.onThemeChange(target);
  });

  // Header & modals
  document.getElementById('btn-scan').addEventListener('click', startScan);
  document.getElementById('btn-copy').addEventListener('click', () => { if (state.lastData) post({ cmd: 'copy', text: buildTextReport(state.lastData, true) }); });
  document.getElementById('btn-export').addEventListener('click', () => { if (state.lastData) post({ cmd: 'export', text: buildTextReport(state.lastData, false) }); });
  const optDlg = document.getElementById('opt-dialog');
  document.getElementById('btn-open-opt').addEventListener('click', () => optDlg.showModal());
  const logsDlg = document.getElementById('logs-dialog');
  document.getElementById('btn-open-logs').addEventListener('click', () => { document.getElementById('logs-preview').textContent = 'Carregando logs...'; logsDlg.showModal(); post({ cmd: 'get_logs' }); });
  function renderLogsPreview() {
    const pre = document.getElementById('logs-preview');
    const cntEl = document.getElementById('logs-match-cnt');
    if (!pre) return;
    document.querySelectorAll('[data-logs-tab]').forEach(b => b.classList.toggle('active', b.getAttribute('data-logs-tab') === state.logsTab));
    document.querySelectorAll('[data-logs-quick]').forEach(b => b.classList.toggle('active', b.getAttribute('data-logs-quick') === state.logsQuick));
    const src = state.logsTab === 'trace' ? (state.lastTraceText || '') : (state.lastLogsText || '');
    const allLines = src ? src.split(/\r?\n/) : [];
    const q = (state.logsFilter || '').trim().toLowerCase();
    const quick = state.logsQuick || 'all';
    const filtered = allLines.filter(line => {
      if (quick === 'issues' && !/\[(WARN|ACTION|ERROR|FATAL)\]|PS Warnings=|\[WARNING\]/i.test(line)) return false;
      if (quick === 'gpu' && !/MON_DEVMODE|\[GPU\]|mon_hz|mon_max_hz|hags|gpu_|nvidia|amd_|vrr_mpo|Monitor/i.test(line)) return false;
      if (quick === 'games' && !/\[GAMES\]|\[INSTALLED\]|\[OFF\]|valorant|cs2|lol|minecraft|deadlock|roblox|eafc|rocket_league/i.test(line)) return false;
      if (quick === 'raw' && !/^\[(SYS|CPU\/RAM|MON_DEVMODE|GPU|WIN|STORAGE|NET|APPS|GAMES|PHASE)\]/i.test(line)) return false;
      if (q && !line.toLowerCase().includes(q)) return false;
      return true;
    });
    if (cntEl) cntEl.textContent = `${filtered.length} linha(s)`;
    pre.textContent = filtered.length > 0 ? filtered.join('\n') : '(nenhuma linha corresponde ao filtro atual)';
    if (state.logsTab === 'daily' && !q && quick === 'all') pre.scrollTop = pre.scrollHeight;
    else pre.scrollTop = 0;
  }

  document.getElementById('btn-logs-refresh').addEventListener('click', () => post({ cmd: 'get_logs' }));
  document.getElementById('btn-logs-cleanup').addEventListener('click', () => post({ cmd: 'cleanup_logs' }));
  document.getElementById('btn-logs-folder').addEventListener('click', () => post({ cmd: 'open_logs_dir' }));
  document.getElementById('btn-logs-export').addEventListener('click', () => post({ cmd: 'export_bug_report', text: buildBugHeader(document.getElementById('bug-note').value) }));
  document.getElementById('btn-logs-discord').addEventListener('click', () => {
    const header = `**PC Pulse v${APP_VERSION} — Diagnóstico Pro**\n` + buildBugHeader(document.getElementById('bug-note').value) + '\n```\n';
    const footer = '\n```';
    let body = '';
    if (state.logsTab === 'trace' && state.lastTraceText) {
      const important = state.lastTraceText.split(/\r?\n/).filter(l => /\[MON_DEVMODE\]|\[GPU\]|\[SYS\]|\[WARN\]|\[ACTION\]|\[ERROR\]|PS Warnings=|Score:/i.test(l));
      body = important.length > 0 ? important.join('\n') : state.lastTraceText;
    } else {
      body = state.lastLogsText || '(sem logs)';
    }
    const maxLen = Math.max(200, 1900 - header.length - footer.length);
    if (body.length > maxLen) body = '...[cortado]\n' + body.slice(body.length - maxLen + 15);
    post({ cmd: 'copy', text: header + body + footer });
  });

  // Search inputs (live filter without stealing focus)
  document.addEventListener('input', e => {
    if (e.target.id === 'catalog-search') {
      state.catalogSearch = e.target.value;
      const pos = e.target.selectionStart;
      if (state.lastData) views.renderCatalog(state.lastData);
      const n = document.getElementById('catalog-search'); if (n) { n.focus(); n.setSelectionRange(pos, pos); }
    } else if (e.target.id === 'apps-search') {
      state.appsSearch = e.target.value;
      const pos = e.target.selectionStart;
      if (state.lastData) views.renderApps(state.lastData, false);
      const n = document.getElementById('apps-search'); if (n) { n.focus(); n.setSelectionRange(pos, pos); }
    } else if (e.target.id === 'logs-filter') {
      state.logsFilter = e.target.value;
      renderLogsPreview();
    }
  });

  document.addEventListener('change', e => {
    const sel = e.target.closest('[data-goal-select]');
    if (!sel) return;
    const gid = sel.getAttribute('data-goal-select');
    const wrap = document.getElementById('goal-custom-wrap-' + gid);
    if (sel.value === 'custom') {
      if (wrap) wrap.classList.remove('hidden');
      const inp = document.getElementById('goal-custom-in-' + gid); if (inp) inp.focus();
      return;
    }
    if (wrap) wrap.classList.add('hidden');
    setFpsGoal(gid, sel.value);
    if (state.lastData) { views.renderGames(state.lastData); idol.refreshQueue(true); }
  });

  document.addEventListener('keydown', e => {
    if (e.key !== 'Enter') return;
    const inp = e.target.closest('.goal-custom-input');
    if (inp) {
      const m = (inp.id || '').match(/^goal-custom-in-(.+)$/);
      if (m) { e.preventDefault(); applyCustomGoal(m[1]); }
    }
  });

  document.addEventListener('click', e => {
    const t = e.target;
    const topTab = t.closest('[data-tab]'); if (topTab) { switchTab(topTab.getAttribute('data-tab'), true); return; }
    const gotoTab = t.closest('[data-goto-tab]'); if (gotoTab) { switchTab(gotoTab.getAttribute('data-goto-tab'), true); return; }
    const bdTab = t.closest('[data-bd-tab]'); if (bdTab) { state.bdTabUserPicked = true; state.breakdownTab = bdTab.getAttribute('data-bd-tab'); if (state.lastData) views.renderOverview(state.lastData); return; }
    if (t.closest('#btn-bd-wins-more')) { state.showAllWins = !state.showAllWins; if (state.lastData) views.renderOverview(state.lastData); return; }
    const jumpDiag = t.closest('[data-jump-diag]'); if (jumpDiag) { state.diagTab = jumpDiag.getAttribute('data-jump-diag'); if (state.lastData) views.renderDiagnostics(state.lastData); switchTab('diag', true); return; }
    const diagTab = t.closest('[data-diag-tab]'); if (diagTab) { state.diagTab = diagTab.getAttribute('data-diag-tab'); if (state.lastData) views.renderDiagnostics(state.lastData); return; }
    const pcSub = t.closest('[data-pc-sub]'); if (pcSub) { state.pcSubTab = pcSub.getAttribute('data-pc-sub'); if (state.lastData) views.renderPc(state.lastData); return; }
    const openGame = t.closest('[data-open-game]'); if (openGame) { state.selectedGameId = openGame.getAttribute('data-open-game'); state.gameSubTab = 'score'; if (state.lastData) views.renderGames(state.lastData); switchTab('games', true); return; }
    const gPill = t.closest('[data-game-pill]'); if (gPill) { state.selectedGameId = gPill.getAttribute('data-game-pill'); if (state.lastData) { views.renderGames(state.lastData); idol.refreshQueue(true); } return; }
    const gSub = t.closest('[data-game-sub]'); if (gSub) { state.gameSubTab = gSub.getAttribute('data-game-sub'); if (state.lastData) views.renderGames(state.lastData); return; }
    const gCfg = t.closest('[data-gcfg-tab]'); if (gCfg) { state.gameCfgTab = gCfg.getAttribute('data-gcfg-tab'); if (state.lastData) views.renderGames(state.lastData); return; }
    const goalApply = t.closest('[data-goal-apply]'); if (goalApply) { applyCustomGoal(goalApply.getAttribute('data-goal-apply')); return; }
    const catFilt = t.closest('[data-cat-filter]'); if (catFilt) { state.catalogFilter = catFilt.getAttribute('data-cat-filter'); if (state.lastData) views.renderCatalog(state.lastData); return; }
    const togGame = t.closest('[data-toggle-game]'); if (togGame) { catalog.toggleGameSelection(togGame.getAttribute('data-toggle-game')); return; }
    if (t.closest('#btn-cat-installed')) { catalog.selectInstalledOnly(); return; }
    if (t.closest('#btn-cat-default')) { catalog.selectDefaultTop6(); return; }
    const appsFilt = t.closest('[data-apps-filter]'); if (appsFilt) { state.appsFilter = appsFilt.getAttribute('data-apps-filter'); if (state.lastData) views.renderApps(state.lastData, false); return; }
    if (t.closest('#btn-apps-rec')) { if (state.lastData) views.renderApps(state.lastData, true); return; }
    if (t.closest('#btn-apps-clear')) { if (state.lastData) { for (const a of (state.lastData.runningApps || [])) state.appChoices.set(a.name, 'keep'); views.renderApps(state.lastData, false); } return; }
    if (t.closest('#btn-apps-apply')) { apps.applyApps(); return; }
    const appAct = t.closest('[data-app-act]');
    if (appAct) {
      const name = appAct.getAttribute('data-app-name'), act = appAct.getAttribute('data-app-act');
      state.appChoices.set(name, act);
      const seg = appAct.closest('.seg');
      seg.querySelectorAll('button').forEach(b => { const ba = b.getAttribute('data-app-act'); b.className = ba === act ? `active ${ba}` : ''; });
      const card = appAct.closest('.app-card');
      if (card) card.className = `app-card ${act === 'close' ? 'mark-close' : (act === 'lower' ? 'mark-lower' : '')}`;
      apps.syncAppsSummary(); return;
    }
    if (t.closest('#btn-test-valnet')) {
      const btn = t.closest('#btn-test-valnet'); btn.disabled = true; btn.textContent = 'Testando 10 pacotes...';
      showToast('Medindo latência nos servidores do VALORANT...'); post({ cmd: 'test_valorant_net' }); return;
    }
    const fixBtn = t.closest('[data-fix]'); if (fixBtn) { e.stopPropagation(); triggerFix(fixBtn.getAttribute('data-fix')); return; }
    const lTab = t.closest('[data-logs-tab]'); if (lTab) { state.logsTab = lTab.getAttribute('data-logs-tab'); renderLogsPreview(); return; }
    const lQuick = t.closest('[data-logs-quick]'); if (lQuick) { state.logsQuick = lQuick.getAttribute('data-logs-quick'); renderLogsPreview(); return; }
    const tipEl = t.closest('[data-tip-id]'); if (tipEl) { idol.onCheckClick(tipEl.getAttribute('data-tip-id')); return; }
  });

  // OTA Update controls
  document.getElementById('btn-check-update').addEventListener('click', () => {
    const b = document.getElementById('btn-check-update'); b.disabled = true; b.textContent = 'Verificando...';
    post({ cmd: 'check_update', manual: true });
  });
  document.getElementById('btn-update-now').addEventListener('click', () => {
    const u = state.pendingUpdate; if (!u || !u.downloadUrl) return;
    const b = document.getElementById('btn-update-now'); b.disabled = true; b.textContent = 'Baixando v' + u.latest + '...';
    post({ cmd: 'apply_update', url: u.downloadUrl, sha_url: u.shaUrl || '', version: u.latest || '' });
  });
  document.getElementById('btn-update-github').addEventListener('click', () => { if (state.pendingUpdate && state.pendingUpdate.releaseUrl) post({ cmd: 'open_url', url: state.pendingUpdate.releaseUrl }); });
  document.getElementById('btn-update-dismiss').addEventListener('click', () => document.getElementById('update-banner').classList.add('hidden'));

  // Rust host callbacks
  window.__onScanResult = jsonStr => {
    try { render(JSON.parse(jsonStr)); } catch (err) {
      idol.stopScanLines(); document.getElementById('loading-view').classList.add('hidden');
      const b = document.getElementById('btn-scan'); b.disabled = false; b.textContent = 'Analisar PC';
      showToast('Erro ao ler dados: ' + err.message);
    }
  };
  window.__onScanError = msg => {
    idol.stopScanLines(); document.getElementById('loading-view').classList.add('hidden');
    const b = document.getElementById('btn-scan'); b.disabled = false; b.textContent = 'Analisar PC';
    idol.say('Deu erro ao ler o sistema... manda Logs / Bug que a gente vê!', 'pout', false, { tag: 'Erro', anim: 'anim-shake', fx: '!' });
    showToast('Erro na análise: ' + msg);
  };
  window.__onToast = msg => {
    showToast(msg);
    const b = document.getElementById('btn-scan');
    if (b.textContent === 'Aplicando...') { idol.stopScanLines(); b.disabled = false; b.textContent = 'Analisar PC'; idol.refreshQueue(true); }
    const ab = document.getElementById('btn-apps-apply'); if (ab) ab.disabled = false;
  };
  window.__onAppsApplied = msg => {
    showToast(msg + ' Reanalisando...');
    const b = document.getElementById('btn-scan'); b.disabled = true; b.textContent = 'Reanalisando...';
    state.holdMascotUntil = Date.now() + 7000;
    idol.say('Apps ajustados! Já estou reanalisando pra confirmar.', 'pout', false, { tag: 'Feito!', anim: 'anim-bounce', fx: '✦', fxCls: 'good' });
  };
  window.__onFixDone = msg => {
    showToast(msg);
    const b = document.getElementById('btn-scan'); b.disabled = true; b.textContent = 'Reanalisando...';
    state.holdMascotUntil = Date.now() + 7000;
    idol.say('Ajuste aplicado! Reanalisando tudo pra conferir.', 'pout', false, { tag: 'Otimizado!', anim: 'anim-bounce', fx: '✦', fxCls: 'good' });
  };
  window.__onLogsLoaded = jsonStr => {
    try {
      const p = JSON.parse(jsonStr);
      state.lastLogsText = p.content || '';
      state.lastTraceText = p.trace || '';
      const retEl = document.getElementById('logs-retention');
      if (retEl) retEl.textContent = `Retenção: ${p.retentionDays || 3}d · ${p.fileCount || 0} arq (${p.totalKb || 0} KB)`;
      document.getElementById('logs-path').textContent = 'Arquivo: ' + (p.path || '');
      renderLogsPreview();
    } catch {}
  };
  window.__onValNetResult = jsonStr => {
    const b = document.getElementById('btn-test-valnet'); if (b) { b.disabled = false; b.textContent = 'Testar agora (10 pacotes)'; }
    try {
      const list = JSON.parse(jsonStr); if (state.lastData) state.lastData.valorantNet = list;
      const tb = document.getElementById('val-net-tbody'); if (tb) tb.innerHTML = buildValNetRows(list);
      showToast('Teste de rede VALORANT concluído!');
    } catch (err) { showToast('Erro no teste de rede: ' + err.message); }
  };
  window.__onUpdateResult = jsonStr => {
    const b = document.getElementById('btn-check-update'); b.disabled = false; b.textContent = 'Verificar atualizações';
    try {
      const info = JSON.parse(jsonStr);
      if (info.hasUpdate) {
        state.pendingUpdate = info;
        document.getElementById('update-heading').textContent = `PC Pulse v${info.latest} disponível (atual: v${info.current})`;
        const n = document.getElementById('update-notes');
        if (info.notes) { n.textContent = info.notes.replace(/\r?\n/g, ' · ').slice(0, 180); n.classList.remove('hidden'); } else n.classList.add('hidden');
        document.getElementById('update-banner').classList.remove('hidden');
        idol.say(`Saiu versão nova (v${info.latest})! Atualiza aí antes que eu fique brava.`, 'pout', false, { tag: 'Update', anim: 'anim-bounce', fx: '✦' });
      } else if (info.manual) {
        showToast(info.status === 'offline' ? 'Sem conexão com o GitHub.' : `Você já está na última versão (v${info.current}).`);
      }
    } catch {}
  };
  window.__onUpdateError = msg => {
    const b = document.getElementById('btn-update-now'); b.disabled = false; b.textContent = 'Atualizar agora';
    showToast('Erro na atualização: ' + msg);
  };

  window.addEventListener('DOMContentLoaded', () => {
    setTimeout(startScan, 140);
    setTimeout(() => post({ cmd: 'check_update', manual: false }), 1800);
  });
})();
