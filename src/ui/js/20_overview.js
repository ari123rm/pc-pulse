(function () {
  const { state, esc, getSelectedGames, renderItemCard } = window.PCP;

  function renderOverview(data) {
    const el = document.getElementById('panel-overview');
    const circ = 2 * Math.PI * 46;
    const offset = circ - (Math.max(0, Math.min(100, data.score)) / 100) * circ;
    const ringCol = data.score >= 85 ? 'var(--ok)' : (data.score >= 65 ? 'var(--warn)' : 'var(--act)');

    const specs = [
      ['CPU', `${data.specs.cpu} (${data.specs.cpuCores})`],
      ['GPU', `${data.specs.gpu} · ${data.specs.gpuTemp}`],
      ['RAM', data.specs.ram],
      ['BIOS', `${data.specs.motherboard} · ${data.specs.bios}`],
      ['Monitor', data.specs.monitor],
      ['Rede', data.specs.network]
    ];

    const selIds = getSelectedGames(data);
    const gsHtml = selIds.map(gid => {
      const gs = data.gameScores && data.gameScores[gid];
      if (!gs) return '';
      const cls = gs.score >= 85 ? '' : (gs.score >= 65 ? 'warn' : 'act');
      const deds = (gs.deductions || []).length;
      const sub = !gs.installed ? 'Não instalado' : (deds === 0 ? 'Tudo otimizado!' : `${deds} pendência(s)`);
      return `
        <button type="button" class="gs-card" data-open-game="${esc(gid)}">
          <div class="gs-info">
            <div class="gs-name">${gs.installed ? '<span class="pill-dot on"></span>' : ''}${esc(gs.name)}</div>
            <div class="gs-sub">${esc(sub)}</div>
          </div>
          <div class="gs-badge ${cls}">
            <span class="gs-badge-num num">${gs.score}</span>
            <span class="gs-badge-gr">${esc(gs.grade)}</span>
          </div>
        </button>
      `;
    }).join('');

    const bd = data.scoreBreakdown || { earnedPts: 0, maxPts: 0, perCategory: [], deductions: [], wins: [] };
    const losses = bd.deductions || [];
    const wins = bd.wins || [];
    if (!state.bdTabUserPicked) state.breakdownTab = losses.length > 0 ? 'loss' : 'win';

    let bdBody = '';
    if (state.breakdownTab === 'loss') {
      bdBody = losses.length > 0
        ? `<div class="grid-2">${losses.map(l => renderItemCard(l, { showPts: true, showImpact: true, extraMeta: l.category })).join('')}</div>`
        : '<div class="game-ok-note">Nenhum ponto perdido — PC impecável!</div>';
    } else if (state.breakdownTab === 'win') {
      const shown = state.showAllWins ? wins : wins.slice(0, 12);
      bdBody = shown.length > 0
        ? `<div class="grid-2">${shown.map(w => renderItemCard(Object.assign({ status: 'ok' }, w), { showPts: true, extraMeta: w.category })).join('')}</div>` +
          (wins.length > 12 ? `<div style="text-align:center;margin-top:10px;"><button type="button" class="mini" id="btn-bd-wins-more">${state.showAllWins ? 'Mostrar menos' : `Mostrar todos (${wins.length})`}</button></div>` : '')
        : '<div class="empty">Nenhum acerto ainda.</div>';
    } else {
      bdBody = `<div class="cat-bars">${(bd.perCategory || []).map(c => {
        const cls = c.pct >= 85 ? '' : (c.pct >= 65 ? 'warn' : 'act');
        return `
          <button type="button" class="cat-bar-card" data-jump-diag="${esc(c.id)}">
            <div class="cat-bar-top"><span>${esc(c.title)}</span><span class="cat-bar-pts num">${c.earned}/${c.max} (${c.pct}%)</span></div>
            <div class="prog-track"><div class="prog-fill ${cls}" style="width:${Math.max(0, Math.min(100, c.pct))}%"></div></div>
          </button>
        `;
      }).join('')}</div>`;
    }

    el.innerHTML = `
      <div class="hero">
        <div class="card score-card">
          <div class="ring-wrap">
            <svg viewBox="0 0 118 118" aria-hidden="true">
              <circle class="ring-bg" cx="59" cy="59" r="46"></circle>
              <circle class="ring-fg" cx="59" cy="59" r="46" stroke="${ringCol}" stroke-dasharray="${circ.toFixed(2)}" stroke-dashoffset="${offset.toFixed(2)}"></circle>
            </svg>
            <div class="ring-center">
              <span class="score-num num">${data.score}</span>
              <span class="score-grade">Nota ${esc(data.grade)}</span>
            </div>
          </div>
          <div class="score-meta">${esc(data.computerName)} · ${esc(data.timestamp)}</div>
        </div>
        <div class="card overview-card">
          <div class="counters">
            <div class="counter ok"><span class="counter-label">Tudo OK</span><span class="counter-val num">${data.counts.ok}</span></div>
            <div class="counter warn"><span class="counter-label">Avisos</span><span class="counter-val num">${data.counts.warn}</span></div>
            <div class="counter act"><span class="counter-label">Ações</span><span class="counter-val num">${data.counts.action}</span></div>
          </div>
          <div class="specs-grid">${specs.map(([k, v]) => `<div class="spec" title="${esc(v)}"><div class="spec-k">${esc(k)}</div><div class="spec-v num">${esc(v)}</div></div>`).join('')}</div>
        </div>
      </div>

      <div class="game-scores-strip">${gsHtml}</div>

      <section class="card section-card">
        <div class="card-head">
          <h2>Raio-X da Nota do PC</h2>
          <span class="badge neutral num">${bd.earnedPts} / ${bd.maxPts} pts (${data.score}%)</span>
        </div>
        <details class="formula-details">
          <summary>Como a nota é calculada</summary>
          <div class="formula-body">
            Ajustes de <strong>software ou BIOS</strong> valem <strong>Alto = 5</strong> · <strong>Médio = 3</strong> · <strong>Baixo = 1</strong>. <strong>OK</strong> = 100%, <strong>Aviso</strong> = 55%, <strong>Ação</strong> = 0%. Itens físicos (monitor, 1 pente de RAM, Wi-Fi) são <strong>Info</strong> e não descontam pontos. Cada jogo tem sua própria nota isolada.
          </div>
        </details>
        <div class="subtabs" role="tablist" style="margin-bottom:10px;">
          <button type="button" class="subtab ${state.breakdownTab === 'loss' ? 'active' : ''}" data-bd-tab="loss">Perdendo pontos <span class="badge warn num">${losses.length}</span></button>
          <button type="button" class="subtab ${state.breakdownTab === 'win' ? 'active' : ''}" data-bd-tab="win">Onde acertou <span class="badge ok num">${wins.length}</span></button>
          <button type="button" class="subtab ${state.breakdownTab === 'cats' ? 'active' : ''}" data-bd-tab="cats">Por categoria</button>
        </div>
        ${bdBody}
      </section>
    `;
  }

  function renderDiagnostics(data) {
    const el = document.getElementById('panel-diag');
    const cats = data.categories || [];
    const issues = [];
    for (const cat of cats) {
      for (const c of (cat.checks || [])) {
        if (c.status === 'action' || c.status === 'warn') issues.push(Object.assign({ category: cat.title }, c));
      }
    }
    issues.sort((a, b) => (a.status === 'action' ? 0 : 1) - (b.status === 'action' ? 0 : 1));
    document.getElementById('tab-cnt-diag').textContent = issues.length;

    const pills = [
      ['issues', `Problemas (${issues.length})`],
      ...cats.map(cat => [cat.id, `${cat.title} (${cat.checks.length})`])
    ];

    let body = '';
    if (state.diagTab === 'issues') {
      body = issues.length > 0
        ? `<div class="grid-2">${issues.map(c => renderItemCard(c, { showImpact: true, showDetail: false, extraMeta: c.category })).join('')}</div>`
        : '<div class="game-ok-note">Nenhum aviso ou ação pendente no sistema!</div>';
    } else {
      const cat = cats.find(c => c.id === state.diagTab) || cats[0];
      body = cat
        ? `<div class="grid-2">${cat.checks.map(c => renderItemCard(c, { showImpact: false, showDetail: true })).join('')}</div>`
        : '<div class="empty">Categoria não encontrada.</div>';
    }

    el.innerHTML = `
      <div class="toolbar">
        <div class="chips" role="group" aria-label="Categorias do diagnóstico">
          ${pills.map(([id, lbl]) => `<button type="button" class="chip ${state.diagTab === id ? 'active' : ''}" data-diag-tab="${esc(id)}">${esc(lbl)}</button>`).join('')}
        </div>
      </div>
      <div class="card section-card">${body}</div>
    `;
  }

  function kv(k, v) {
    return `<div class="kv"><div class="kv-k">${esc(k)}</div><div class="kv-v num">${esc(v || '-')}</div></div>`;
  }

  function renderPc(data) {
    const el = document.getElementById('panel-pc');
    const sf = data.specsFull;
    if (!sf) { el.innerHTML = '<div class="card section-card empty">Dados completos de hardware não disponíveis.</div>'; return; }
    const cpu = sf.cpu || {}, mb = sf.motherboard || {}, ram = sf.ram || {}, gpus = sf.gpus || [];
    const mons = sf.monitors || [], disks = sf.disks || [], vols = sf.volumes || [], net = sf.network || {}, sys = sf.system || {};
    const tab = state.pcSubTab;

    let body = '';
    if (tab === 'cpu_mb') {
      const l2 = cpu.l2Kb ? `${(cpu.l2Kb / 1024).toFixed(1)} MB` : '-';
      const l3 = cpu.l3Kb ? `${(cpu.l3Kb / 1024).toFixed(0)} MB` : '-';
      body = `
        <div class="grid-2">
          <div class="card section-card" style="margin-top:0;">
            <div class="card-head"><h2>Processador (CPU)</h2><span class="badge info num">${cpu.cores}C / ${cpu.threads}T</span></div>
            <div class="kv-list">
              ${kv('Modelo', cpu.name)}${kv('Socket', cpu.socket)}
              ${kv('Clock Base/Máx', cpu.maxClockMhz ? cpu.maxClockMhz + ' MHz' : '-')}${kv('Cache L2 / L3', `${l2} / ${l3}`)}
              ${kv('Núcleos / Threads', `${cpu.cores} · ${cpu.threads}`)}${kv('Virtualização BIOS', cpu.virtualization ? 'Ativada' : 'Desativada')}
            </div>
          </div>
          <div class="card section-card" style="margin-top:0;">
            <div class="card-head"><h2>Placa-mãe &amp; BIOS</h2><span class="badge neutral">${esc(mb.biosVersion)}</span></div>
            <div class="kv-list">
              ${kv('Fabricante', mb.manufacturer)}${kv('Modelo', mb.product)}
              ${kv('BIOS', `${mb.biosVersion} (${mb.biosDate})`)}${kv('Secure Boot', mb.secureBoot ? 'Ativo' : 'Desativado')}
              ${kv('TPM', mb.tpm)}${kv('VBS / Hypervisor', mb.vbsStatus === 0 ? 'OFF (Modo Jogo)' : 'Ativo')}
            </div>
          </div>
        </div>`;
    } else if (tab === 'ram_gpu') {
      const ramRows = (ram.sticks || []).map(s => `<tr><td class="num"><strong>${esc(s.slot || '-')}</strong></td><td>${esc(s.manufacturer || '-')}</td><td class="text-right num">${s.capacityGb} GB</td><td class="text-right num">${s.speedMhz} MHz</td><td class="text-right num">${s.voltageMv ? s.voltageMv + ' mV' : '-'}</td><td class="app-proc">${esc(s.partNumber || '-')}</td></tr>`).join('');
      const gpuBlocks = gpus.map(g => `<div class="kv-list" style="margin-bottom:8px;">${kv('Modelo', g.name)}${kv('VRAM', g.vramGb ? g.vramGb + ' GB' : '-')}${kv('Driver', `${g.driverVersion} (${g.driverDate})`)}${kv('Temperatura', g.tempC !== null && g.tempC !== undefined ? g.tempC + '°C' : '-')}${kv('Clocks', g.clocks)}${kv('Consumo / ReBAR', `${g.power} · BAR1 ${g.rebarMb ? g.rebarMb + ' MiB' : 'N/D'} · HAGS ${g.hags ? 'ON' : 'OFF'}`)}</div>`).join('');
      body = `
        <div class="card section-card" style="margin-top:0;">
          <div class="card-head"><h2>Memória RAM</h2><span class="badge info num">${ram.totalGb} GB ${esc(ram.type)} @ ${ram.speedMhz} MHz (${ram.usedPct}% usado)</span></div>
          <div class="table-wrap"><table><thead><tr><th>Slot</th><th>Fabricante</th><th class="text-right">Capacidade</th><th class="text-right">Velocidade</th><th class="text-right">Voltagem</th><th>Part Number</th></tr></thead><tbody>${ramRows || '<tr><td colspan="6">Nenhum pente reportado.</td></tr>'}</tbody></table></div>
        </div>
        <div class="card section-card">
          <div class="card-head"><h2>Placa(s) de Vídeo (GPU)</h2><span class="badge neutral">${gpus.length}</span></div>
          ${gpuBlocks || '<div class="empty">Nenhuma GPU dedicada.</div>'}
        </div>`;
    } else if (tab === 'mon_disk') {
      const monRows = mons.map(m => `<tr><td><strong>${esc(m.name)}</strong> ${m.primary ? '<span class="badge accent">Principal</span>' : ''}</td><td class="text-right num">${esc(m.resolution)}</td><td class="text-right num"><strong>${m.hz} Hz</strong></td></tr>`).join('');
      const diskRows = disks.map(d => `<tr><td><strong>${esc(d.model)}</strong></td><td><span class="badge neutral">${esc(d.bus || d.mediaType)}</span></td><td class="text-right num">${d.sizeGb} GB</td><td class="text-right num">${d.tempC ? d.tempC + '°C' : '-'}</td><td class="text-right"><span class="badge ${d.health === 'Healthy' ? 'ok' : 'action'}">${esc(d.health)}</span></td></tr>`).join('');
      const volBars = vols.map(v => `<div class="vol-item"><div class="vol-top"><span>${esc(v.drive)} ${esc(v.label || '')} (${esc(v.fs)})</span><span class="num">${v.freeGb} / ${v.totalGb} GB livres</span></div><div class="prog-track"><div class="prog-fill ${v.usedPct >= 92 ? 'act' : (v.usedPct >= 85 ? 'warn' : '')}" style="width:${Math.min(100, v.usedPct)}%"></div></div></div>`).join('');
      body = `
        <div class="card section-card" style="margin-top:0;">
          <div class="card-head"><h2>Monitores</h2><span class="badge neutral">${mons.length}</span></div>
          <div class="table-wrap"><table><thead><tr><th>Monitor</th><th class="text-right">Resolução</th><th class="text-right">Taxa</th></tr></thead><tbody>${monRows || '<tr><td colspan="3">Não detectado.</td></tr>'}</tbody></table></div>
        </div>
        <div class="card section-card">
          <div class="card-head"><h2>Discos &amp; Volumes</h2><span class="badge neutral">${disks.length} disco(s)</span></div>
          <div class="table-wrap"><table><thead><tr><th>Disco</th><th>Interface</th><th class="text-right">Tamanho</th><th class="text-right">Temp</th><th class="text-right">Saúde</th></tr></thead><tbody>${diskRows || '<tr><td colspan="5">Nenhum disco.</td></tr>'}</tbody></table></div>
          <div class="vol-list">${volBars}</div>
        </div>`;
    } else {
      const audioChips = (sys.audioDevices || []).map(a => `<span class="badge neutral">${esc(a)}</span>`).join('');
      body = `
        <div class="grid-2">
          <div class="card section-card" style="margin-top:0;">
            <div class="card-head"><h2>Rede &amp; Internet</h2><span class="badge info">${esc(net.linkSpeed)}</span></div>
            <div class="kv-list">
              ${kv('Adaptador', `${net.adapter} · ${net.description}`)}${kv('Driver', net.driverVersion)}
              ${kv('IPv4 Local', net.ipv4)}${kv('Gateway', net.gateway)}
              ${kv('DNS IPv4', (net.dns4 || []).join(', ') || 'Automático')}${kv('Cloudflare WARP', net.warpStatus)}
            </div>
          </div>
          <div class="card section-card" style="margin-top:0;">
            <div class="card-head"><h2>Sistema &amp; Áudio</h2><span class="badge neutral">${esc(sys.displayVersion || sys.build)}</span></div>
            <div class="kv-list">
              ${kv('Windows', `${sys.os} ${sys.displayVersion ? '· ' + sys.displayVersion : ''}`)}${kv('PC / Uptime', `${sys.computerName} · ${sys.uptimeHours}h`)}
              ${kv('Antivírus', sys.antivirus)}${kv('Boot / %TEMP%', `${sys.startupCount} itens · ${sys.tempMb} MB`)}
            </div>
            ${audioChips ? `<div class="audio-chips">${audioChips}</div>` : ''}
          </div>
        </div>`;
    }

    el.innerHTML = `
      <div class="toolbar">
        <div class="subtabs" role="tablist">
          <button type="button" class="subtab ${tab === 'cpu_mb' ? 'active' : ''}" data-pc-sub="cpu_mb">CPU &amp; Placa-mãe</button>
          <button type="button" class="subtab ${tab === 'ram_gpu' ? 'active' : ''}" data-pc-sub="ram_gpu">RAM &amp; GPU</button>
          <button type="button" class="subtab ${tab === 'mon_disk' ? 'active' : ''}" data-pc-sub="mon_disk">Monitores &amp; Discos</button>
          <button type="button" class="subtab ${tab === 'net_sys' ? 'active' : ''}" data-pc-sub="net_sys">Rede &amp; Sistema</button>
        </div>
      </div>
      <div style="margin-top:12px;">${body}</div>
    `;
  }

  window.PCP.views = Object.assign(window.PCP.views || {}, { renderOverview, renderDiagnostics, renderPc });
})();
