(function () {
  const { state, esc, getSelectedGames, setSelectedGames, DEFAULT_SELECTED_GAMES, showToast } = window.PCP;

  function renderCatalog(data) {
    const el = document.getElementById('panel-catalog');
    const all = (data && data.supportedGames) || [];
    const sel = new Set(getSelectedGames(data));
    const installedCount = all.filter(g => g.installed).length;
    document.getElementById('tab-cnt-catalog').textContent = all.length;

    const f = state.catalogFilter;
    const q = state.catalogSearch.trim().toLowerCase();
    const filtered = all.filter(g => {
      if (f === 'installed' && !g.installed) return false;
      if (f === 'selected' && !sel.has(g.id)) return false;
      if (f !== 'all' && f !== 'installed' && f !== 'selected' && g.genre !== f) return false;
      if (q && !g.name.toLowerCase().includes(q) && !g.genre.toLowerCase().includes(q) && !g.platform.toLowerCase().includes(q)) return false;
      return true;
    });

    const filters = [
      ['all', `Todos (${all.length})`],
      ['installed', `Instalados (${installedCount})`],
      ['selected', `Selecionados (${sel.size})`],
      ['FPS / Competitivo', 'FPS / Competitivo'],
      ['MOBA / Esporte', 'MOBA / Esporte'],
      ['RPG / Mundo Aberto', 'RPG / Mundo Aberto']
    ];

    const cards = filtered.map(g => {
      const gs = data.gameScores && data.gameScores[g.id];
      const isSel = sel.has(g.id);
      const scoreBadge = gs ? `<span class="badge ${gs.score >= 85 ? 'ok' : (gs.score >= 65 ? 'warn' : 'action')} num">${gs.score} · ${esc(gs.grade)}</span>` : '';
      return `
        <div class="cat-card ${isSel ? 'selected' : ''}">
          <div class="cat-card-top">
            <div>
              <div class="cat-card-name">${g.installed ? '<span class="pill-dot on"></span>' : ''}${esc(g.name)}</div>
              <div class="cat-card-meta">${esc(g.genre)} · ${esc(g.platform)}</div>
            </div>
            ${scoreBadge}
          </div>
          <div class="cat-caps">
            <span class="badge ${g.installed ? 'ok' : 'neutral'}">${g.installed ? 'Instalado' : 'Não instalado'}</span>
            ${g.hasConfig ? '<span class="badge info">Configs</span>' : ''}
            ${g.hasGraphics ? '<span class="badge info">Gráficos</span>' : ''}
            ${g.fpsSupport === 'auto' ? '<span class="badge ok">FPS Auto</span>' : (g.fpsSupport === 'opt_in' ? '<span class="badge warn">FPS Opt-in</span>' : '')}
          </div>
          <div class="cat-card-foot">
            <button type="button" class="mini" data-open-game="${esc(g.id)}">Abrir</button>
            <button type="button" class="mini ${isSel ? 'primary' : ''}" data-toggle-game="${esc(g.id)}">${isSel ? 'Analisando ✓' : '+ Selecionar'}</button>
          </div>
        </div>
      `;
    }).join('');

    el.innerHTML = `
      <div class="card apps-bar">
        <div>
          <div class="apps-summary"><strong>${all.length}</strong> jogos suportados · <strong>${installedCount}</strong> instalado(s) · <strong>${sel.size}</strong> ativo(s) na aba Jogos</div>
        </div>
        <div class="apps-controls">
          <input type="search" class="search-input" id="catalog-search" placeholder="Buscar jogo..." value="${esc(state.catalogSearch)}">
          <button type="button" class="mini" id="btn-cat-installed">Selecionar instalados</button>
          <button type="button" class="mini" id="btn-cat-default">Padrão Top 6</button>
        </div>
      </div>
      <div class="toolbar">
        <div class="chips">${filters.map(([id, lbl]) => `<button type="button" class="chip ${f === id ? 'active' : ''}" data-cat-filter="${esc(id)}">${esc(lbl)}</button>`).join('')}</div>
      </div>
      <div class="grid-3" style="margin-top:12px;">${cards || '<div class="card section-card empty" style="grid-column:1/-1;">Nenhum jogo encontrado para este filtro.</div>'}</div>
    `;
  }

  function toggleGameSelection(gid) {
    const data = state.lastData; if (!data) return;
    const cur = new Set(getSelectedGames(data));
    if (cur.has(gid)) {
      if (cur.size <= 1) { showToast('Mantenha pelo menos 1 jogo selecionado.'); return; }
      cur.delete(gid);
    } else {
      cur.add(gid);
    }
    setSelectedGames([...cur]);
    renderCatalog(data);
    window.PCP.views.renderOverview(data);
    window.PCP.views.renderGames(data);
  }

  function selectInstalledOnly() {
    const data = state.lastData; if (!data) return;
    const inst = (data.supportedGames || []).filter(g => g.installed).map(g => g.id);
    if (inst.length === 0) { showToast('Nenhum jogo suportado detectado como instalado.'); return; }
    setSelectedGames(inst);
    showToast(`${inst.length} jogo(s) instalado(s) selecionado(s).`);
    renderCatalog(data); window.PCP.views.renderOverview(data); window.PCP.views.renderGames(data);
  }

  function selectDefaultTop6() {
    const data = state.lastData; if (!data) return;
    setSelectedGames(DEFAULT_SELECTED_GAMES);
    showToast('Seleção restaurada para os 6 jogos principais.');
    renderCatalog(data); window.PCP.views.renderOverview(data); window.PCP.views.renderGames(data);
  }

  window.PCP.views = Object.assign(window.PCP.views || {}, { renderCatalog });
  window.PCP.catalog = { toggleGameSelection, selectInstalledOnly, selectDefaultTop6 };
})();
