(function () {
  const { state, findCheckById, getFpsGoal, prefs, persistPrefs } = window.PCP;

  const mascotEl = document.getElementById('mascot');
  const mascotText = document.getElementById('mascot-text');
  const mascotTag = document.getElementById('mascot-tag');
  const mascotFx = document.getElementById('mascot-fx');
  const mascotScanSub = document.getElementById('mascot-scan-sub');
  const mascotRestore = document.getElementById('btn-mascot-show');
  const mascotStage = document.getElementById('mascot-stage');
  const mascotBody = document.getElementById('mascot-body');
  const mascotBreath = document.getElementById('mascot-breath');
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const mascotImgs = [
    document.getElementById('mascot-img-normal'),
    document.getElementById('mascot-img-pout'),
    document.getElementById('mascot-img-point')
  ];

  let userHidMascot = false;
  let scanMsgTimer = null;
  let fxTimer = null;
  let queue = [];
  let queueIdx = 0;

  const CHECK_TIPS = {
    ram_xmp: c => ({ tag: 'BIOS · RAM', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: '', text: `Ei! Sua RAM tá em ${c.value} — sem XMP/EXPO na BIOS você perde 10 a 20% de FPS de graça! B-baka, liga isso!` }),
    vbs: c => ({ tag: 'Latência · VBS', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: '', text: `VBS/Hypervisor ${c.value}! Custa uns 15–60 FPS em jogos competitivos. Se não usa Docker agora, vai de Hyper-V OFF.` }),
    sec_boot: () => ({ tag: 'BIOS · Vanguard', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: '', text: 'Secure Boot desligado! No Win 11 o Vanguard e vários anti-cheats exigem isso ativo em UEFI.' }),
    power: c => ({ tag: 'Energia', pose: 'pout', anim: 'anim-shake', fx: '!', fxCls: 'warn', text: `Plano "${c.value}"? Isso derruba clock e liga economia de PCIe/USB! Troca para Alto Desempenho.` }),
    mmcss: () => ({ tag: 'Windows · MMCSS', pose: 'point', anim: 'anim-nod', fx: '!', fxCls: 'warn', text: 'Prioridade Gaming (MMCSS) ainda no padrão! Roda "Otimizar Win11" pra deixar jogos em High.' }),
    pwr_throttle: () => ({ tag: 'CPU · Throttling', pose: 'pout', anim: 'anim-tilt', fx: '!', fxCls: 'warn', text: 'Power Throttling ativo segurando clock em segundo plano. Desliga no "Otimizar Win11"!' }),
    udp_ports: c => ({ tag: 'Rede · UDP', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: '', text: `Só ${c.value}? Range baixo dá erro Tcpip 4266! Clica em "Otimizar Rede" pra subir pra 55.000.` }),
    tcp_rsc: () => ({ tag: 'Rede · Latência', pose: 'pout', anim: 'anim-tilt', fx: '!', fxCls: 'warn', text: 'TCP RSC ligado agrupa pacotes e sobe o jitter nas trocas de tiro. Desativa em "Otimizar Rede"!' }),
    vpn_warp: () => ({ tag: 'Rede · WARP/VPN', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: 'warn', text: 'Cloudflare WARP/VPN conectado! Em ranked só adiciona rota e jitter — desconecta antes de puxar.' }),
    discord_hw: () => ({ tag: 'Discord', pose: 'pout', anim: 'anim-tilt', fx: '!', fxCls: 'warn', text: 'Discord sem Aceleração HW joga o desenho da tela na sua CPU! Liga em Avançado.' }),
    discord_audio: () => ({ tag: 'Discord · Áudio', pose: 'pout', anim: 'anim-tilt', fx: '!', fxCls: 'warn', text: 'Áudio experimental no Discord pesa no audiodg.exe. Muda para "Padrão" em Voz e Vídeo!' }),
    heavy_apps: c => ({ tag: '2º Plano', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: 'warn', text: `Olha só: ${c.value} abertos! Passa em Apps & Limpeza e tira o peso antes de jogar.` }),
    recorders: c => ({ tag: 'Gravador', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: '', text: `Gravador ativo (${c.value}) consome CPU/GPU/disco o tempo todo. Desativa clipes automáticos se cair FPS.` }),
    gpu_driver_age: c => ({ tag: 'GPU · Driver', pose: 'point', anim: 'anim-nod', fx: '!', fxCls: 'warn', text: `Driver de vídeo com ${c.value}! Atualizar costuma corrigir stutters e melhorar FPS.` }),
    gpu_rebar: () => ({ tag: 'BIOS · ReBAR', pose: 'point', anim: 'anim-nod', fx: '!', fxCls: 'warn', text: 'Resizable BAR desligado! Ativa Above 4G Decoding e Re-Size BAR na BIOS.' }),
    mouse_acc: () => ({ tag: 'Mira · Mouse', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: 'warn', text: 'Aceleração do mouse ligada estraga sua memória muscular! Desmarca "Aprimorar precisão do ponteiro".' }),
    val_raw: () => ({ tag: 'VALORANT', pose: 'point', anim: 'anim-nod', fx: '!', fxCls: 'warn', text: 'Buffer de Entrada Bruta desligado no VALORANT! Liga em Geral → Mouse pra aliviar a CPU nos flicks.' }),
    val_mt: () => ({ tag: 'VALORANT', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: '', text: 'Renderização Multithread desligada?! Liga isso em Vídeo agora — é ganho gigante de FPS!' }),
    rust_gc: c => ({ tag: 'Rust · Stutter', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: 'warn', text: `GC Buffer do Rust em ${c.value}! Sobe para gc.buffer 2048 ou 4096 no console pra cortar travadas.` }),
    mc_mods: () => ({ tag: 'Minecraft', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: 'warn', text: 'Minecraft Java sem Sodium/Lithium nem OptiFine?! Esses mods facilmente dobram seu FPS!' }),
    mc_render: c => ({ tag: 'Minecraft', pose: 'pout', anim: 'anim-tilt', fx: '!', fxCls: 'warn', text: `Render Distance em ${c.value} pesa na CPU! Baixar pra 12–16 chunks melhora muito os 1% lows.` })
  };

  function getTipForCheck(c) {
    if (!c) return null;
    if (c.status === 'ok') {
      return { tag: 'Tudo certo!', pose: 'normal', anim: 'anim-bounce', fx: '✦', fxCls: 'good', text: `Mandou bem em "${c.title}" (${c.value})! Tá certinho, n-não vai ficar convencido.` };
    }
    if (CHECK_TIPS[c.id]) return CHECK_TIPS[c.id](c);
    const id = String(c.id || '');
    if (id.endsWith('_vsync')) {
      return { tag: 'Input Lag', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: '', text: `VSync ligado em ${c.title}! Isso deixa a resposta pesada — desativa nas opções de vídeo do jogo.` };
    }
    if (id.includes('shadow') || id.endsWith('_shq')) {
      return { tag: 'Gráficos · Sombras', pose: 'pout', anim: 'anim-nod', fx: '!', fxCls: 'warn', text: `${c.title} em "${c.value}" pesa bastante na GPU/CPU. Reduzir pra Baixo ou Médio costuma dar ótimos ganhos de FPS!` };
    }
    if (id.includes('bloom') || id.includes('motionblur') || id.endsWith('_mb') || id.includes('dof') || id.includes('flares')) {
      return { tag: 'Gráficos · Nitidez', pose: 'pout', anim: 'anim-tilt', fx: '!', fxCls: 'warn', text: `${c.title} ligado deixa a imagem menos nítida em movimento e ainda gasta GPU. Desliga que fica mais limpo!` };
    }
    if (id.includes('_ao') || id.includes('gi') || id.includes('reflect') || id.includes('vollight') || id.includes('grass')) {
      return { tag: 'Gráficos · GPU', pose: 'point', anim: 'anim-nod', fx: '!', fxCls: 'warn', text: `${c.title} em "${c.value}" é um dos efeitos mais pesados! Baixar um nível costuma subir bem o FPS mínimo.` };
    }
    if (id.includes('reflex')) {
      return { tag: 'NVIDIA Reflex', pose: 'normal', anim: 'anim-nod', fx: '!', fxCls: 'warn', text: 'NVIDIA Reflex desligado! Ativa em Vídeo pra cortar latência entre clique e tela.' };
    }
    if (id.includes('mode')) {
      return { tag: 'Modo de Tela', pose: 'pout', anim: 'anim-tilt', fx: '!', fxCls: 'warn', text: `Rodando em "${c.value}". Tela Cheia Exclusiva costuma dar o menor input lag!` };
    }
    if (id.includes('_rt')) {
      return { tag: 'Ray Tracing', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: 'warn', text: `Ray Tracing em "${c.value}" derruba muito o FPS! Desliga (ou usa DLSS/FSR) se quiser fluidez.` };
    }
    if (id.startsWith('vol_')) {
      return { tag: 'Espaço em disco', pose: 'pout', anim: 'anim-tilt', fx: '!', fxCls: 'warn', text: `${c.title} com pouco espaço livre (${c.value}). Mantém pelo menos 15% livre pro SSD não perder velocidade.` };
    }
    if (id.startsWith('ping_')) {
      return { tag: 'Rede · Ping', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: 'warn', text: `${c.title} marcou ${c.value}. Fecha uploads, desconecta WARP e testa na aba Rede Riot.` };
    }
    return {
      tag: c.status === 'action' ? 'Ação urgente' : 'Dica rápida',
      pose: c.status === 'action' ? 'point' : 'pout',
      anim: c.status === 'action' ? 'anim-shake' : 'anim-nod',
      fx: '!', fxCls: c.status === 'action' ? '' : 'warn',
      text: `${c.title}: ${c.value}. ${c.fix || 'Vale revisar esse ajuste!'}`
    };
  }

  function triggerAnim(animClass, fxChar, fxCls) {
    if (reducedMotion) return;
    if (mascotBreath && animClass) {
      mascotBreath.classList.remove('pop', 'anim-bounce', 'anim-shake', 'anim-nod', 'anim-tilt');
      void mascotBreath.offsetWidth;
      mascotBreath.classList.add(animClass);
    }
    if (mascotFx && fxChar) {
      mascotFx.textContent = fxChar;
      mascotFx.className = 'mascot-fx' + (fxCls ? ' ' + fxCls : '');
      void mascotFx.offsetWidth;
      mascotFx.classList.add('show');
      clearTimeout(fxTimer);
      fxTimer = setTimeout(() => mascotFx.classList.remove('show'), 1100);
    }
  }

  function say(text, pose, isScanning, opts) {
    opts = opts || {};
    mascotText.textContent = text;
    if (!reducedMotion) {
      mascotText.classList.remove('mascot-text-anim');
      void mascotText.offsetWidth;
      mascotText.classList.add('mascot-text-anim');
    }
    if (mascotTag && opts.tag) mascotTag.textContent = opts.tag;
    if (pose) mascotEl.setAttribute('data-pose', pose);
    mascotEl.classList.toggle('scanning', Boolean(isScanning));
    if (isScanning) {
      mascotEl.classList.remove('hidden');
      mascotEl.classList.add('analyzing-hero');
      document.body.classList.add('is-analyzing');
    } else if (opts.anim || opts.fx) {
      triggerAnim(opts.anim || 'pop', opts.fx || '', opts.fxCls || '');
    }
  }

  function speakTip(tip, holdMs) {
    if (!tip) return;
    if (userHidMascot) {
      userHidMascot = false;
      prefs.mascotHidden = false;
      mascotEl.classList.remove('hidden');
      mascotRestore.classList.add('hidden');
      persistPrefs();
    }
    state.holdMascotUntil = Date.now() + (holdMs || 9000);
    say(tip.text, tip.pose, false, { tag: tip.tag, anim: tip.anim, fx: tip.fx, fxCls: tip.fxCls });
  }

  function buildQueue(data) {
    const q = [];
    if (!data) return [{ tag: 'PC Pulse', pose: 'normal', anim: 'anim-nod', fx: '✦', fxCls: '', text: 'Analisando seu setup pra te dar dicas reais!' }];
    const tab = state.currentTab;
    const specs = data.specs || {};
    const shortGpu = String(specs.gpu || 'sua GPU').replace('NVIDIA GeForce ', '').replace('AMD Radeon ', '');
    const shortCpu = String(specs.cpu || 'seu CPU').replace(/12th Gen |13th Gen |14th Gen |Intel\(R\) Core\(TM\) /g, '');

    if (tab === 'games' && data.gameScores && data.gameScores[state.selectedGameId]) {
      const gs = data.gameScores[state.selectedGameId];
      let sessions = [];
      if (gs.id === 'valorant') sessions = (data.games && data.games.valorantSessions) || [];
      else if (gs.id === 'lol') sessions = (data.games && data.games.lol && data.games.lol.sessions) || [];
      else if (gs.id === 'minecraft') sessions = (data.games && data.games.minecraft && data.games.minecraft.sessions) || [];
      if (sessions.length > 0) {
        const avg = Math.round(sessions.reduce((a, s) => a + s.avgFps, 0) / sessions.length);
        const goal = getFpsGoal(gs.id);
        if (avg >= goal) {
          q.push({ tag: `${gs.name} · Meta batida`, pose: 'normal', anim: 'anim-bounce', fx: '✦', fxCls: 'good', text: `Média de ${avg} FPS no ${gs.name} — já bateu sua meta de ${goal}! Hmph, nada mal.` });
        } else {
          q.push({ tag: `${gs.name} · Meta ${goal}`, pose: 'point', anim: 'anim-nod', fx: '!', fxCls: 'warn', text: `No ${gs.name} sua média tá em ${avg} FPS (faltam ${goal - avg} pra meta de ${goal}). Olha a aba Pendências!` });
        }
      }
      for (const d of (gs.deductions || []).slice(0, 6)) q.push(getTipForCheck(d));
      if ((gs.deductions || []).length === 0) {
        q.push({ tag: `${gs.name} · Nota ${gs.grade}`, pose: 'normal', anim: 'anim-bounce', fx: '✦', fxCls: 'good', text: `${gs.name} com ${gs.score}/100! Tudo certinho, agora só carregar o time.` });
      }
      return q;
    }

    if (tab === 'catalog') {
      const inst = (data.supportedGames || []).filter(g => g.installed).length;
      q.push({ tag: 'Catálogo', pose: 'normal', anim: 'anim-nod', fx: '✦', fxCls: '', text: `Temos ${(data.supportedGames || []).length} jogos suportados e detectei ${inst} instalado(s). Seleciona só os que você joga pra deixar tudo limpinho!` });
      return q;
    }

    if (tab === 'apps') {
      const rec = (data.runningApps || []).filter(a => a.suggestedAction === 'close');
      const mb = rec.reduce((s, a) => s + (a.ramMb || 0), 0);
      if (rec.length > 0) {
        q.push({ tag: 'Apps 2º Plano', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: 'warn', text: `${rec.length} app(s) sugeridos pra fechar (~${mb} MB). O maior é ${rec[0].label} (${rec[0].ramMb} MB).` });
      } else {
        q.push({ tag: 'PC Limpinho', pose: 'normal', anim: 'anim-bounce', fx: '✦', fxCls: 'good', text: 'Zero app pesado sugerido pra fechar agora. Bom trabalho!' });
      }
      return q;
    }

    const deds = (data.scoreBreakdown && data.scoreBreakdown.deductions) || [];
    for (const d of deds.slice(0, 8)) q.push(getTipForCheck(d));
    if (deds.length === 0) {
      q.unshift({ tag: `Nota ${data.grade} · 100%`, pose: 'normal', anim: 'anim-bounce', fx: '✦', fxCls: 'good', text: `${data.score}/100 nesse ${shortCpu} + ${shortGpu}! Nem tenho do que reclamar hoje.` });
    } else {
      q.push({ tag: `Score ${data.score}/100`, pose: 'pout', anim: 'anim-tilt', fx: '!', fxCls: 'warn', text: `Seu ${shortCpu} + ${shortGpu} tem potencial! Só falta ajustar ${deds.length} item(ns). Clica em qualquer card que eu explico.` });
    }
    return q;
  }

  function refreshQueue(sayFirst) {
    queue = buildQueue(state.lastData);
    queueIdx = 0;
    if (sayFirst && queue.length > 0 && !mascotEl.classList.contains('scanning')) {
      const it = queue[0];
      say(it.text, it.pose, false, { tag: it.tag, anim: it.anim, fx: it.fx, fxCls: it.fxCls });
    }
  }

  function startScanLines() {
    const steps = [
      { text: 'Espera aí! Analisando BIOS, RAM, GPU e rede — não mexe em nada, b-baka!', sub: 'Verificando hardware, drivers e latência...', pose: 'point' },
      { text: 'Conferindo gráficos e configs dos seus jogos selecionados!', sub: 'Lendo VALORANT, CS2, LoL, Minecraft, Deadlock, Rocket League e +16...', pose: 'pout' },
      { text: 'Calculando as notas isoladas de cada jogo. Calma que já termino...', sub: 'Montando diagnóstico e apps em segundo plano...', pose: 'normal' }
    ];
    let i = 0;
    clearInterval(scanMsgTimer);
    if (mascotScanSub) mascotScanSub.textContent = steps[0].sub;
    say(steps[0].text, steps[0].pose, true);
    scanMsgTimer = setInterval(() => {
      i = (i + 1) % steps.length;
      if (mascotScanSub) mascotScanSub.textContent = steps[i].sub;
      say(steps[i].text, steps[i].pose, true);
    }, 2200);
  }

  function stopScanLines() {
    clearInterval(scanMsgTimer);
    scanMsgTimer = null;
    mascotEl.classList.remove('scanning', 'analyzing-hero');
    document.body.classList.remove('is-analyzing');
    if (userHidMascot) {
      mascotEl.classList.add('hidden');
      mascotRestore.classList.remove('hidden');
    }
  }

  if (prefs.mascotHidden) {
    userHidMascot = true;
    mascotEl.classList.add('hidden');
    mascotRestore.classList.remove('hidden');
  }

  document.getElementById('btn-mascot-hide').addEventListener('click', e => {
    e.stopPropagation();
    userHidMascot = true;
    prefs.mascotHidden = true;
    mascotEl.classList.add('hidden');
    mascotRestore.classList.remove('hidden');
    persistPrefs();
  });
  mascotRestore.addEventListener('click', () => {
    userHidMascot = false;
    prefs.mascotHidden = false;
    mascotEl.classList.remove('hidden');
    mascotRestore.classList.add('hidden');
    refreshQueue(true);
    persistPrefs();
  });
  document.getElementById('mascot-btn').addEventListener('click', () => {
    if (mascotEl.classList.contains('scanning')) { triggerAnim('anim-shake', '!', ''); return; }
    if (queue.length === 0) refreshQueue(false);
    queueIdx = (queueIdx + 1) % queue.length;
    const item = queue[queueIdx];
    const tagTxt = queue.length > 1 ? `${item.tag} (${queueIdx + 1}/${queue.length})` : item.tag;
    state.holdMascotUntil = Date.now() + 9000;
    say(item.text, item.pose, false, { tag: tagTxt, anim: item.anim, fx: item.fx, fxCls: item.fxCls });
  });

  // Gentle 3D tilt following cursor
  let mx = window.innerWidth / 2, my = window.innerHeight / 2, raf = null;
  function updateGaze() {
    raf = null;
    if (reducedMotion || mascotEl.classList.contains('hidden')) return;
    const r = mascotStage.getBoundingClientRect();
    if (!r.width) return;
    const dx = (mx - (r.left + r.width * 0.5)) / Math.max(window.innerWidth * 0.5, 1);
    const dy = (my - (r.top + r.height * 0.5)) / Math.max(window.innerHeight * 0.5, 1);
    const rotY = Math.max(-8, Math.min(8, dx * 9));
    const rotX = Math.max(-7, Math.min(7, -dy * 8));
    mascotBody.style.transform = `perspective(420px) rotateX(${rotX.toFixed(2)}deg) rotateY(${rotY.toFixed(2)}deg)`;
    const px = Math.max(-5, Math.min(5, dx * 5)), py = Math.max(-4, Math.min(4, dy * 4));
    const t = `translate(${px.toFixed(2)}px, ${py.toFixed(2)}px)`;
    for (const im of mascotImgs) if (im) im.style.transform = t;
  }
  document.addEventListener('mousemove', e => { mx = e.clientX; my = e.clientY; if (!raf) raf = requestAnimationFrame(updateGaze); }, { passive: true });
  document.addEventListener('mouseleave', () => {
    mascotBody.style.transform = 'perspective(420px) rotateX(0deg) rotateY(0deg)';
    for (const im of mascotImgs) if (im) im.style.transform = 'translate(0px, 0px)';
  });

  window.PCP.idol = { say, speakTip, getTipForCheck, refreshQueue, startScanLines, stopScanLines, isScanning: () => mascotEl.classList.contains('scanning'), onCheckClick: id => { const c = findCheckById(id); if (c) speakTip(getTipForCheck(c), 10000); } };
})();
