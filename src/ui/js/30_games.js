(function () {
  const { state, esc, FPS_MILESTONES, getFpsGoal, getSelectedGames, renderItemCard } = window.PCP;

  function smoothCurvePath(pts) {
    if (pts.length === 0) return '';
    if (pts.length === 1) return `M ${pts[0][0].toFixed(1)},${pts[0][1].toFixed(1)}`;
    let d = `M ${pts[0][0].toFixed(1)},${pts[0][1].toFixed(1)}`;
    for (let i = 0; i < pts.length - 1; i++) {
      const p0 = pts[Math.max(0, i - 1)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[Math.min(pts.length - 1, i + 2)];
      d += ` C ${(p1[0] + (p2[0] - p0[0]) / 6).toFixed(1)},${(p1[1] + (p2[1] - p0[1]) / 6).toFixed(1)} ${(p2[0] - (p3[0] - p1[0]) / 6).toFixed(1)},${(p2[1] - (p3[1] - p1[1]) / 6).toFixed(1)} ${p2[0].toFixed(1)},${p2[1].toFixed(1)}`;
    }
    return d;
  }

  function buildFpsSvg(sessionsChrono, goalFps) {
    const w = 1040, h = 240, pad = { t: 26, r: 84, b: 34, l: 48 }, iw = w - pad.l - pad.r, ih = h - pad.t - pad.b;
    const avgs = sessionsChrono.map(s => Number(s.avgFps) || 0);
    const mins = sessionsChrono.map(s => Number(s.minFps) || Number(s.avgFps) || 0);
    let rawMax = Math.max(...avgs, 60), rawMin = Math.min(...mins, ...avgs);
    const span = Math.max(40, rawMax - rawMin);
    let step = 50;
    for (const c of [10, 20, 25, 50, 100, 150, 200]) { if (span / c <= 5.5) { step = c; break; } }
    const goalNum = Number(goalFps) || 0;
    if (goalNum > 0 && goalNum >= rawMin - step && goalNum <= rawMax + step) {
      rawMin = Math.min(rawMin, goalNum); rawMax = Math.max(rawMax, goalNum);
    }
    const yMin = Math.max(0, Math.floor((rawMin - step * 0.6) / step) * step);
    const yMax = Math.ceil((rawMax + step * 0.75) / step) * step;
    const y = v => pad.t + ih - ((v - yMin) / Math.max(1, yMax - yMin)) * ih;
    const n = sessionsChrono.length;
    const edgePad = n === 1 ? iw / 2 : Math.min(56, Math.max(30, iw / (n * 2.4)));
    const x = i => n === 1 ? pad.l + iw / 2 : pad.l + edgePad + ((iw - edgePad * 2) / (n - 1)) * i;
    const colW = n === 1 ? 120 : (iw - edgePad * 2) / (n - 1);

    let grid = '';
    for (let v = yMin; v <= yMax; v += step) {
      grid += `<line x1="${pad.l}" y1="${y(v).toFixed(1)}" x2="${w - pad.r}" y2="${y(v).toFixed(1)}" stroke="var(--border)" stroke-dasharray="${v === yMin ? '' : '2 4'}" opacity="${v === yMin ? '0.9' : '0.6'}"/><text x="${pad.l - 9}" y="${(y(v) + 4).toFixed(1)}" text-anchor="end" font-size="11" fill="var(--muted)">${v}</text>`;
    }

    const placed = [];
    let goalLine = '';
    if (goalNum > 0 && goalNum >= yMin && goalNum <= yMax) {
      const gy = y(goalNum); placed.push(gy);
      goalLine = `<line x1="${pad.l}" y1="${gy.toFixed(1)}" x2="${w - pad.r}" y2="${gy.toFixed(1)}" stroke="var(--ok)" stroke-width="2" stroke-dasharray="7 4"/><text x="${w - pad.r + 8}" y="${(gy + 3.5).toFixed(1)}" font-size="11" font-weight="800" fill="var(--ok)">Meta ${goalNum}</text>`;
    }
    const refs = FPS_MILESTONES.filter(m => m > yMin + step * 0.2 && m < yMax - step * 0.2 && m !== goalNum).map(m => {
      const ry = y(m); if (placed.some(py => Math.abs(py - ry) < 20)) return '';
      placed.push(ry);
      return `<line x1="${pad.l}" y1="${ry.toFixed(1)}" x2="${w - pad.r}" y2="${ry.toFixed(1)}" stroke="var(--warn)" stroke-dasharray="4 4" opacity="0.45"/><text x="${w - pad.r + 8}" y="${(ry + 3.5).toFixed(1)}" font-size="10" font-weight="700" fill="var(--muted)">${m} FPS</text>`;
    }).join('');

    const avgPts = sessionsChrono.map((s, i) => [x(i), y(s.avgFps)]);
    const minPts = sessionsChrono.map((s, i) => [x(i), y(s.minFps || s.avgFps)]);
    const avgCurve = smoothCurvePath(avgPts), minCurve = smoothCurvePath(minPts);
    const area = n > 1 ? `${avgCurve} L ${avgPts[n - 1][0].toFixed(1)},${(pad.t + ih).toFixed(1)} L ${avgPts[0][0].toFixed(1)},${(pad.t + ih).toFixed(1)} Z` : '';
    const gid = 'fg_' + Math.random().toString(36).slice(2, 7);

    const pts = sessionsChrono.map((s, i) => {
      const cx = x(i), ya = y(s.avgFps), ym = y(s.minFps || s.avgFps);
      const sl = (s.shortDate || '').split(' ')[0];
      const showMin = Boolean(s.minFps) && Math.abs(ym - ya) > 22;
      return `<g class="fps-pt-group"><title>${esc(s.date)} · Médio ${s.avgFps} | Mín ${s.minFps || '-'} | Máx ${s.maxFps || '-'}</title><rect x="${(cx - colW / 2).toFixed(1)}" y="${pad.t}" width="${colW.toFixed(1)}" height="${ih}" fill="transparent"/><line class="fps-guide" x1="${cx.toFixed(1)}" y1="${pad.t}" x2="${cx.toFixed(1)}" y2="${(pad.t + ih).toFixed(1)}" stroke="var(--accent)" stroke-dasharray="3 3" opacity="0.5"/>${s.minFps ? `<circle cx="${cx.toFixed(1)}" cy="${ym.toFixed(1)}" r="3.2" fill="var(--surface)" stroke="var(--accent-2)" stroke-width="2"/>` : ''}${showMin ? `<text x="${cx.toFixed(1)}" y="${Math.min(pad.t + ih - 4, ym + 15).toFixed(1)}" text-anchor="middle" font-size="10" font-weight="600" fill="var(--muted)">${s.minFps}</text>` : ''}<circle cx="${cx.toFixed(1)}" cy="${ya.toFixed(1)}" r="4.8" fill="var(--accent)" stroke="var(--surface)" stroke-width="2"/><text x="${cx.toFixed(1)}" y="${Math.max(pad.t - 8, ya - 11).toFixed(1)}" text-anchor="middle" font-size="11.5" font-weight="800" fill="var(--text)">${s.avgFps}</text><text x="${cx.toFixed(1)}" y="${h - 9}" text-anchor="middle" font-size="10.8" fill="var(--muted)">${esc(sl)}</text></g>`;
    }).join('');

    return `<svg class="fps-svg" viewBox="0 0 ${w} ${h}" role="img" aria-label="Evolução de FPS"><defs><linearGradient id="${gid}" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" stop-color="var(--accent)" stop-opacity="0.28"/><stop offset="100%" stop-color="var(--accent)" stop-opacity="0"/></linearGradient></defs>${grid}${area ? `<path d="${area}" fill="url(#${gid})"/>` : ''}${refs}${goalLine}${n > 1 ? `<path d="${minCurve}" fill="none" stroke="var(--accent-2)" stroke-width="1.8" stroke-dasharray="5 4" opacity="0.85"/><path d="${avgCurve}" fill="none" stroke="var(--accent)" stroke-width="2.6" stroke-linecap="round"/>` : ''}${pts}</svg>`;
  }

  function buildGoalSelector(gameId, avgFps) {
    const goal = getFpsGoal(gameId), isPreset = FPS_MILESTONES.includes(goal), diff = avgFps > 0 ? avgFps - goal : 0;
    const badge = avgFps > 0 ? (diff >= 0 ? `<span class="badge ok num">Meta atingida (+${diff})</span>` : `<span class="badge warn num">Faltam ${Math.abs(diff)} FPS</span>`) : '';
    return `<div class="goal-controls">${badge}<label class="goal-label" for="goal-sel-${esc(gameId)}">Meta:</label><select class="goal-select" id="goal-sel-${esc(gameId)}" data-goal-select="${esc(gameId)}">${FPS_MILESTONES.map(m => `<option value="${m}" ${goal === m ? 'selected' : ''}>${m} FPS</option>`).join('')}<option value="custom" ${!isPreset ? 'selected' : ''}>Personalizado...</option></select><span class="goal-custom-wrap ${isPreset ? 'hidden' : ''}" id="goal-custom-wrap-${esc(gameId)}"><input type="number" min="30" max="1500" step="10" class="goal-custom-input num" id="goal-custom-in-${esc(gameId)}" value="${goal}" aria-label="Meta personalizada de FPS"><button type="button" class="mini" data-goal-apply="${esc(gameId)}">OK</button></span></div>`;
  }

  function buildValNetRows(list) {
    if (!list || list.length === 0) return '<tr><td colspan="7" style="text-align:center;color:var(--muted);">Clique em "Testar agora (10 pacotes)".</td></tr>';
    return list.map(r => {
      const qb = r.quality === 'excelente' ? ['ok', 'Excelente'] : (r.quality === 'bom' ? ['info', 'Bom'] : (r.quality === 'instavel' ? ['warn', 'Instável'] : ['action', 'Sem resposta']));
      return `<tr><td><strong>${esc(r.name)}</strong><div class="app-proc">${esc(r.host)} · ${esc(r.method)} (${r.sent}x)</div></td><td>${esc(r.region)}</td><td class="text-right num"><strong>${r.avgMs >= 0 ? r.avgMs + ' ms' : '-'}</strong></td><td class="text-right num">${r.avgMs >= 0 ? r.minMs + ' / ' + r.maxMs + ' ms' : '-'}</td><td class="text-right num">${r.jitterMs >= 0 ? r.jitterMs + ' ms' : '-'}</td><td class="text-right num">${r.lossPct}%</td><td class="text-right"><span class="badge ${qb[0]}">${qb[1]}</span></td></tr>`;
    }).join('');
  }

  function renderGames(data) {
    const el = document.getElementById('panel-games');
    const selIds = getSelectedGames(data);
    document.getElementById('tab-cnt-games').textContent = selIds.length;
    if (!selIds.includes(state.selectedGameId)) state.selectedGameId = selIds[0] || 'valorant';

    const gs = data.gameScores && data.gameScores[state.selectedGameId];
    if (!gs) { el.innerHTML = '<div class="card section-card empty">Selecione um jogo em <strong>Jogos Suportados</strong>.</div>'; return; }

    const hasFps = gs.fpsSupport && gs.fpsSupport !== 'none';
    const hasNet = gs.id === 'valorant';
    if (state.gameSubTab === 'fps' && !hasFps) state.gameSubTab = 'score';
    if (state.gameSubTab === 'net' && !hasNet) state.gameSubTab = 'score';

    const pills = selIds.map(id => {
      const g = data.gameScores[id]; if (!g) return '';
      const cls = g.score >= 85 ? 'ok' : (g.score >= 65 ? 'warn' : 'action');
      return `<button type="button" class="game-pill ${id === gs.id ? 'active' : ''}" data-game-pill="${esc(id)}">${g.installed ? '<span class="pill-dot on"></span>' : ''}${esc(g.name)}<span class="badge ${cls} num">${g.score}</span></button>`;
    }).join('');

    const clsRing = gs.score >= 85 ? '' : (gs.score >= 65 ? 'warn' : 'act');
    const hero = `
      <div class="card game-hero">
        <div class="game-hero-left">
          <div class="gs-badge ${clsRing}"><span class="gs-badge-num num">${gs.score}</span><span class="gs-badge-gr">${esc(gs.grade)}</span></div>
          <div>
            <div class="game-hero-title">
              ${esc(gs.name)}
              <span class="badge ${gs.installed ? 'ok' : 'neutral'}">${gs.installed ? 'Instalado' : 'Não instalado'}</span>
              <span class="badge neutral">${esc(gs.genre)}</span>
            </div>
            <div class="game-hero-sub">${esc(gs.configSummary || gs.installNote || gs.platform)} · <span class="num">${gs.earnedPts}/${gs.maxPts} pts</span></div>
          </div>
        </div>
        <div class="subtabs" role="tablist">
          <button type="button" class="subtab ${state.gameSubTab === 'score' ? 'active' : ''}" data-game-sub="score">Nota &amp; Configs</button>
          ${hasFps ? `<button type="button" class="subtab ${state.gameSubTab === 'fps' ? 'active' : ''}" data-game-sub="fps">FPS &amp; Meta</button>` : ''}
          ${hasNet ? `<button type="button" class="subtab ${state.gameSubTab === 'net' ? 'active' : ''}" data-game-sub="net">Rede Riot</button>` : ''}
        </div>
      </div>`;

    let body = '';
    if (state.gameSubTab === 'score') {
      const cfg = gs.configChecks || [], gfx = gs.graphicsChecks || [], pc = gs.pcChecks || [], deds = gs.deductions || [];
      const tab = state.gameCfgTab;
      const list = tab === 'config' ? cfg : (tab === 'graphics' ? gfx : (tab === 'pc' ? pc : deds));
      const emptyMsg = tab === 'pending'
        ? '<div class="game-ok-note">Nenhuma pendência para este jogo!</div>'
        : (!gs.installed ? '<div class="empty">Instale este jogo para analisar arquivos locais de config/gráficos. A nota acima reflete o perfil de PC.</div>' : '<div class="empty">Nenhum item específico encontrado nesta categoria.</div>');

      body = `
        <div class="card section-card">
          <div class="card-head">
            <div class="subtabs" role="tablist">
              <button type="button" class="subtab ${tab === 'config' ? 'active' : ''}" data-gcfg-tab="config">Config do Jogo (${cfg.length})</button>
              <button type="button" class="subtab ${tab === 'graphics' ? 'active' : ''}" data-gcfg-tab="graphics">Gráficos (${gfx.length})</button>
              <button type="button" class="subtab ${tab === 'pc' ? 'active' : ''}" data-gcfg-tab="pc">Ajustes do PC (${pc.length})</button>
              <button type="button" class="subtab ${tab === 'pending' ? 'active' : ''}" data-gcfg-tab="pending">Pendências (${deds.length})</button>
            </div>
            <span class="badge neutral num">${gs.okCount} OK · ${gs.warnCount} avisos · ${gs.actionCount} ações</span>
          </div>
          ${list.length > 0 ? `<div class="grid-2">${list.map(c => renderItemCard(c, { showPts: tab === 'pending', showImpact: tab === 'pending' })).join('')}</div>` : emptyMsg}
        </div>`;
    } else if (state.gameSubTab === 'fps') {
      let sessions = [], sourceNote = '', colsHtml = '', rowsHtml = '';
      if (gs.id === 'valorant') {
        sessions = (data.games && data.games.valorantSessions) || []; sourceNote = 'ShooterGame*.log (automático)';
        colsHtml = '<th>Data</th><th class="text-right">Rounds</th><th class="text-right">Médio</th><th class="text-right">Mín</th><th class="text-right">Máx</th><th class="text-right">≥300</th><th class="text-right">GPU ms</th>';
        rowsHtml = sessions.map(s => `<tr><td class="num">${esc(s.date)}</td><td class="text-right num">${s.rounds}</td><td class="text-right num"><strong>${s.avgFps}</strong></td><td class="text-right num">${s.minFps}</td><td class="text-right num">${s.maxFps}</td><td class="text-right num"><span class="badge ${s.pct300 >= 50 ? 'ok' : (s.pct300 >= 25 ? 'warn' : 'neutral')}">${s.pct300}%</span></td><td class="text-right num">${s.avgGpuMs}</td></tr>`).join('');
      } else if (gs.id === 'lol') {
        sessions = (data.games && data.games.lol && data.games.lol.sessions) || []; sourceNote = 'r3dlog.txt (automático)';
        colsHtml = '<th>Data</th><th class="text-right">Médio</th><th class="text-right">Mín (~p99)</th><th class="text-right">Máx (~p05)</th><th class="text-right">Frame ms</th><th class="text-right">GPU ms</th>';
        rowsHtml = sessions.map(s => `<tr><td class="num">${esc(s.date)}</td><td class="text-right num"><strong>${s.avgFps}</strong></td><td class="text-right num">${s.minFps || '-'}</td><td class="text-right num">${s.maxFps || '-'}</td><td class="text-right num">${s.avgFrameMs || '-'}</td><td class="text-right num">${s.avgGpuMs || '-'}</td></tr>`).join('');
      } else if (gs.id === 'minecraft') {
        sessions = (data.games && data.games.minecraft && data.games.minecraft.sessions) || []; sourceNote = 'logs/telemetry (performance_metrics)';
        colsHtml = '<th>Data</th><th>Versão</th><th class="text-right">Amostras</th><th class="text-right">Médio</th><th class="text-right">Mín</th><th class="text-right">Máx</th>';
        rowsHtml = sessions.map(s => `<tr><td class="num">${esc(s.date)}</td><td>${esc(s.version || '-')}${s.modded ? ' (modded)' : ''}</td><td class="text-right num">${s.samples}</td><td class="text-right num"><strong>${s.avgFps}</strong></td><td class="text-right num">${s.minFps}</td><td class="text-right num">${s.maxFps}</td></tr>`).join('');
      }

      if (sessions.length > 0) {
        const avgAll = Math.round(sessions.reduce((a, s) => a + s.avgFps, 0) / sessions.length);
        const latest = sessions[0];
        const maxEver = Math.max(...sessions.map(s => s.maxFps || s.avgFps));
        const goal = getFpsGoal(gs.id);
        body = `
          <div class="kpi-grid">
            <div class="card kpi"><div class="kpi-k">Média (${sessions.length})</div><div class="kpi-v num" style="color:var(--accent)">${avgAll}</div><div class="kpi-sub">Meta: ${goal} FPS</div></div>
            <div class="card kpi"><div class="kpi-k">Última sessão</div><div class="kpi-v num">${latest.avgFps}</div><div class="kpi-sub">${esc(latest.shortDate)}</div></div>
            <div class="card kpi"><div class="kpi-k">Mínimo recente</div><div class="kpi-v num">${latest.minFps || '-'}</div><div class="kpi-sub">Pior faixa</div></div>
            <div class="card kpi"><div class="kpi-k">Pico máximo</div><div class="kpi-v num" style="color:var(--ok)">${maxEver}</div><div class="kpi-sub">Melhor registro</div></div>
            <div class="card kpi"><div class="kpi-k">Fonte</div><div class="kpi-v" style="font-size:13.5px;margin-top:8px;">${esc(gs.fpsSupport === 'auto' ? 'Automática' : 'Opt-in')}</div><div class="kpi-sub">${esc(sourceNote)}</div></div>
          </div>
          <div class="card section-card">
            <div class="card-head"><h2>Evolução de FPS — ${esc(gs.name)}</h2>${buildGoalSelector(gs.id, avgAll)}</div>
            <div class="chart-legend" style="margin-bottom:6px;"><span><span class="leg-dot" style="background:var(--accent)"></span>FPS Médio</span><span><span class="leg-line"></span>Mínimo</span><span><span class="leg-dot" style="background:var(--ok)"></span>Meta ${goal} FPS</span></div>
            <div class="chart-wrap">${buildFpsSvg([...sessions].reverse(), goal)}</div>
          </div>
          <div class="card section-card" style="padding:12px 14px 6px;">
            <h2>Histórico (${sessions.length})</h2>
            <div class="table-wrap"><table><thead><tr>${colsHtml}</tr></thead><tbody>${rowsHtml}</tbody></table></div>
          </div>`;
      } else {
        const mcInfo = data.games && data.games.minecraft;
        const msg = gs.id === 'minecraft'
          ? (mcInfo && mcInfo.telemetryOptIn ? 'Telemetria ativa — jogue em um mundo para gerar amostras <code>performance_metrics</code>.' : 'No Minecraft Java, ative <strong>Opções → Coleta de Dados de Telemetria → Todos</strong> para gravar FPS em <code>logs\\telemetry</code>. A edição Bedrock não grava logs locais.')
          : 'Ainda não há sessões salvas neste PC. Termine uma partida para gerar o gráfico automaticamente!';
        body = `<div class="card section-card"><div class="game-note-card" style="margin-top:0;">${msg}</div></div>`;
      }
    } else if (state.gameSubTab === 'net') {
      body = `
        <div class="card section-card">
          <div class="card-head"><h2>Teste de Rede — Servidores VALORANT / Riot</h2><button type="button" class="mini primary" id="btn-test-valnet">Testar agora (10 pacotes)</button></div>
          <div class="table-wrap"><table><thead><tr><th>Servidor</th><th>Região</th><th class="text-right">Média</th><th class="text-right">Mín / Máx</th><th class="text-right">Jitter</th><th class="text-right">Perda</th><th class="text-right">Qualidade</th></tr></thead><tbody id="val-net-tbody">${buildValNetRows(data.valorantNet || [])}</tbody></table></div>
        </div>`;
    }

    el.innerHTML = `
      <div class="games-bar">
        <div class="games-pills">${pills}</div>
        <button type="button" class="mini" data-goto-tab="catalog">+ Gerenciar jogos</button>
      </div>
      ${hero}
      ${body}
    `;
  }

  window.PCP.buildValNetRows = buildValNetRows;
  window.PCP.views = Object.assign(window.PCP.views || {}, { renderGames });
})();
