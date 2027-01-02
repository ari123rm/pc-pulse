(function () {
  const { state, esc, post, showToast } = window.PCP;

  function syncAppsSummary() {
    const apps = (state.lastData && state.lastData.runningApps) || [];
    let closeCnt = 0, closeMb = 0, lowerCnt = 0;
    for (const a of apps) {
      const ch = state.appChoices.get(a.name) || 'keep';
      if (ch === 'close') { closeCnt++; closeMb += a.ramMb; }
      else if (ch === 'lower') lowerCnt++;
    }
    const el = document.getElementById('apps-summary');
    if (!el) return;
    el.innerHTML = (closeCnt === 0 && lowerCnt === 0)
      ? 'Nenhum app marcado. Escolha <strong>Rebaixar</strong> ou <strong>Fechar</strong>.'
      : `<strong>${closeCnt}</strong> para fechar (~<strong>${closeMb} MB</strong>) · <strong>${lowerCnt}</strong> para rebaixar`;
  }

  function renderApps(data, resetChoices) {
    const el = document.getElementById('panel-apps');
    const apps = data.runningApps || [];
    document.getElementById('tab-cnt-apps').textContent = apps.length;

    if (resetChoices || state.appChoices.size === 0) {
      state.appChoices.clear();
      for (const a of apps) state.appChoices.set(a.name, a.suggestedAction || 'keep');
    } else {
      const names = new Set(apps.map(a => a.name));
      for (const k of [...state.appChoices.keys()]) if (!names.has(k)) state.appChoices.delete(k);
      for (const a of apps) if (!state.appChoices.has(a.name)) state.appChoices.set(a.name, a.suggestedAction || 'keep');
    }

    const sugCount = apps.filter(a => a.suggestedAction !== 'keep').length;
    const f = state.appsFilter;
    const q = state.appsSearch.trim().toLowerCase();
    const filtered = apps.filter(a => {
      if (f === 'suggested' && a.suggestedAction === 'keep') return false;
      if (f === 'browser' && a.category !== 'Navegador') return false;
      if (f === 'launcher' && a.category !== 'Launcher') return false;
      if (f === 'overlay' && a.category !== 'Overlay / Gravação') return false;
      if (q && !a.label.toLowerCase().includes(q) && !a.name.toLowerCase().includes(q)) return false;
      return true;
    });

    const filters = [
      ['suggested', `Sugeridos (${sugCount})`],
      ['browser', 'Navegadores'],
      ['launcher', 'Launchers'],
      ['overlay', 'Overlays'],
      ['all', `Todos (${apps.length})`]
    ];

    const cards = filtered.map(a => {
      const ch = state.appChoices.get(a.name) || 'keep';
      const markCls = ch === 'close' ? 'mark-close' : (ch === 'lower' ? 'mark-lower' : '');
      return `
        <div class="app-card ${markCls}" data-app="${esc(a.name)}">
          <div class="app-card-main">
            <div class="app-name" title="${esc(a.label)}">${esc(a.label)}</div>
            <div class="app-meta">
              <span class="badge neutral">${esc(a.category)}</span>
              <span class="num"><strong>${a.ramMb} MB</strong></span>
              <span class="app-proc">${esc(a.name)}.exe${a.count > 1 ? ' ×' + a.count : ''}</span>
            </div>
          </div>
          <div class="seg" role="group" aria-label="Ação para ${esc(a.label)}">
            <button type="button" class="${ch === 'keep' ? 'active keep' : ''}" data-app-act="keep" data-app-name="${esc(a.name)}">Manter</button>
            <button type="button" class="${ch === 'lower' ? 'active lower' : ''}" data-app-act="lower" data-app-name="${esc(a.name)}">Rebaixar</button>
            <button type="button" class="${ch === 'close' ? 'active close' : ''}" data-app-act="close" data-app-name="${esc(a.name)}">Fechar</button>
          </div>
        </div>
      `;
    }).join('');

    const chkEl = document.getElementById('chk-high-power');
    const hpChecked = chkEl ? chkEl.checked : true;

    el.innerHTML = `
      <div class="card apps-bar">
        <div>
          <div class="apps-summary" id="apps-summary"></div>
          <label class="chk-label"><input type="checkbox" id="chk-high-power" ${hpChecked ? 'checked' : ''}> Ativar plano <strong>Alto Desempenho</strong> ao aplicar</label>
        </div>
        <div class="apps-controls">
          <input type="search" class="search-input" id="apps-search" placeholder="Filtrar app..." value="${esc(state.appsSearch)}">
          <button type="button" class="mini" id="btn-apps-rec">Recomendados</button>
          <button type="button" class="mini" id="btn-apps-clear">Limpar</button>
          <button type="button" class="mini primary" id="btn-apps-apply">Aplicar</button>
        </div>
      </div>
      <div class="toolbar">
        <div class="chips">${filters.map(([id, lbl]) => `<button type="button" class="chip ${f === id ? 'active' : ''}" data-apps-filter="${esc(id)}">${esc(lbl)}</button>`).join('')}</div>
      </div>
      <div class="grid-2" style="margin-top:12px;">${cards || '<div class="card section-card empty" style="grid-column:1/-1;">Nenhum app neste filtro. Clique em <strong>Todos</strong> para ver a lista completa.</div>'}</div>
    `;
    syncAppsSummary();
  }

  function applyApps() {
    const data = state.lastData; if (!data) return;
    const close = [], lower = [];
    for (const a of (data.runningApps || [])) {
      const ch = state.appChoices.get(a.name) || 'keep';
      if (ch === 'close') close.push(a.name);
      else if (ch === 'lower') lower.push(a.name);
    }
    const hp = document.getElementById('chk-high-power') ? document.getElementById('chk-high-power').checked : false;
    if (close.length === 0 && lower.length === 0 && !hp) { showToast('Selecione ao menos um app ou o plano de energia.'); return; }
    const applyBtn = document.getElementById('btn-apps-apply');
    if (applyBtn) applyBtn.disabled = true;
    const scanBtn = document.getElementById('btn-scan');
    scanBtn.disabled = true; scanBtn.textContent = 'Aplicando...';
    window.PCP.idol.say('Tsc... segura aqui! Estou limpando isso e já reanaliso seu PC.', 'pout', true);
    post({ cmd: 'manage_apps', close, lower, high_power: hp });
  }

  window.PCP.views = Object.assign(window.PCP.views || {}, { renderApps });
  window.PCP.apps = { syncAppsSummary, applyApps };
})();
