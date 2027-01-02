(function () {
  const { state, findCheckById, getFpsGoal, prefs, persistPrefs } = window.PCP;

  const mascotEl = document.getElementById('mascot');
  const mascotBubble = document.getElementById('mascot-bubble');
  const mascotText = document.getElementById('mascot-text');
  const mascotTag = document.getElementById('mascot-tag');
  const mascotFx = document.getElementById('mascot-fx');
  const mascotScanSub = document.getElementById('mascot-scan-sub');
  const mascotRestore = document.getElementById('btn-mascot-show');
  const mascotModeBtn = document.getElementById('btn-mascot-mode');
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
  let blushTimer = null;
  let typeTimer = null;
  let fullTypingText = '';
  let queue = [];
  let queueIdx = 0;

  // Easter egg timers
  let pokeTimes = [];
  let lastActivityAt = Date.now();
  let lastIdleSayAt = 0;

  const isTsun = () => prefs.mascotMode !== 'pro';
  const pick = arr => arr[Math.floor(Math.random() * arr.length)];

  function syncModeBtn() {
    if (!mascotModeBtn) return;
    const tsun = isTsun();
    mascotModeBtn.textContent = tsun ? 'Tsun' : 'Pro';
    mascotModeBtn.classList.toggle('pro', !tsun);
    mascotModeBtn.title = tsun
      ? 'Modo Tsundere ativo (clique para mudar para Técnico)'
      : 'Modo Técnico ativo (clique para mudar para Tsundere)';
  }

  function finishTyping() {
    if (typeTimer) {
      clearInterval(typeTimer);
      typeTimer = null;
    }
    if (fullTypingText) {
      mascotText.textContent = fullTypingText;
      fullTypingText = '';
    }
  }

  function typeText(text, instant) {
    finishTyping();
    const s = String(text || '');
    if (instant || reducedMotion || s.length < 4) {
      mascotText.textContent = s;
      return;
    }
    fullTypingText = s;
    mascotText.textContent = '';
    let i = 0;
    const step = s.length > 140 ? 2 : 1;
    typeTimer = setInterval(() => {
      i += step;
      if (i >= s.length) {
        finishTyping();
      } else {
        mascotText.textContent = s.slice(0, i);
      }
    }, 13);
  }

  const TSUN_TIPS = {
    mon_max_hz: c => ({ tag: 'Monitor · Hz', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Você comprou monitor rápido pra rodar em ${c.value}?! É sério isso?! Ainda bem que a gênia aqui olhou... sobe esse Hz agora!` }),
    gpu_pcie_width: c => ({ tag: 'GPU · PCIe', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Sua placa tá em ${c.value}! Tá desperdiçando banda PCIe igual amador — confere o slot principal e a BIOS!` }),
    gpu_msi: c => ({ tag: 'GPU · MSI', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `IRQ legado na GPU (${c.value})?! Isso sobe a latência DPC! Ativa MSI Mode que eu fingirei que você já sabia.` }),
    gpu_primary_adapter: c => ({ tag: 'Vídeo · Cabo', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Ei! ${c.value}?! Você tem GPU dedicada e deixou vídeo na iGPU?! Olha atrás do gabinete, b-baka!` }),
    hags: c => ({ tag: 'GPU · HAGS', pose: 'pout', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: `Agendamento de GPU (HAGS) ${c.value}. No Windows moderno isso ajuda a aliviar a CPU — liga lá nas configurações gráficas!` }),
    fast_startup: () => ({ tag: 'Boot · Kernel', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: 'Inicialização Rápida ligada = desligar de mentira! Se quiser limpar drivers de verdade, desativa no Painel de Controle clássico.' }),
    ram_xmp: c => ({ tag: 'BIOS · RAM', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Sua RAM tá em ${c.value}! Sem XMP/EXPO na BIOS você tá jogando 10 a 20% de FPS no lixo! B-baka, liga isso!` }),
    ram_reserved: c => ({ tag: 'RAM · Alerta', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Cadê sua memória?! ${c.value}! Checa o encaixe dos pentes e o msconfig antes que eu surte!` }),
    whea_kp: c => ({ tag: 'Estabilidade', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Opa! ${c.value} nos últimos 7 dias! XMP/undervolt instável ou fonte chorando — revisa isso logo!` }),
    vbs: c => ({ tag: 'Latência · VBS', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `VBS/Hypervisor ${c.value}! Tá doando 15–60 FPS de graça pro Windows! Se não usa Docker agora, vai de Hyper-V OFF.` }),
    sec_boot: () => ({ tag: 'BIOS · Vanguard', pose: 'point', anim: 'anim-shake', fx: '!', fxCls: 'angry', text: 'Secure Boot desligado! No Win 11 o Vanguard e vários anti-cheats exigem isso ativo em UEFI. Vai lá arrumar!' }),
    power: c => ({ tag: 'Energia', pose: 'pout', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: `Plano "${c.value}"?! Quer economizar energia ou ganhar FPS?! Troca pra Alto Desempenho agora!` }),
    pwr_sub: c => ({ tag: 'Energia · PCIe', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `${c.value}! PCIe ASPM e Suspensão USB ficam derrubando clock e polling do mouse. Desativa no Painel de Controle!` }),
    mmcss: () => ({ tag: 'Windows · MMCSS', pose: 'point', anim: 'anim-nod', fx: '!', fxCls: 'warn', text: 'Prioridade Gaming (MMCSS) no padrão ainda?! Tsc... clica em "Otimizar Win11" pra deixar jogos em High!' }),
    win32_prio: c => ({ tag: 'Scheduler', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `Win32Priority em ${c.value}? Alguém mexeu nesse registro! Padrão seguro pra jogos é 2 ou 38 (0x26).` }),
    hpet_bcd: () => ({ tag: 'Timer · HPET', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: 'HPET FORÇADO no bcdedit?! Caiu em tweak furado de internet, né?! Deleta esse useplatformclock agora!' }),
    pwr_throttle: () => ({ tag: 'CPU · Throttling', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: 'Power Throttling ligado segurando clock em segundo plano. Desliga logo no "Otimizar Win11"!' }),
    win_delivery_opt: () => ({ tag: 'Update · P2P', pose: 'pout', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: 'Windows Update P2P ativo! Seu PC tá virando servidor de upload pra estranhos no meio da partida! Desliga no "Otimizar Win11"!' }),
    sticky_keys: () => ({ tag: 'Atalho · Shift', pose: 'pout', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: 'Teclas de Aderência ativas! Imagina apertar Shift 5x no clutch e tomar popup na cara... desliga isso!' }),
    win_uptime: c => ({ tag: 'Uptime', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `Esse PC tá acordado há ${c.value}?! Até eu tenho dó dele! Reinicia logo pra limpar kernel e memória!` }),
    startup_bloat: c => ({ tag: 'Boot · Apps', pose: 'point', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: `${c.value} iniciando com o Windows?! Ninguém precisa dessa bagunça toda no boot. Faz uma limpa!` }),
    antivirus_3p: c => ({ tag: 'Antivírus', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `${c.value} pesando em segundo plano? O Defender nativo já dá conta sem ficar comendo seu CPU!` }),
    nvme_temp: c => ({ tag: 'SSD · Temp', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Seu SSD tá fritando em ${c.value}! Acima de 70°C dá throttling no carregamento. Bota um dissipador M.2 aí!` }),
    temp_size: c => ({ tag: 'Disco · Lixo', pose: 'pout', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: `${c.value} só de lixo em %TEMP%?! Que relaxo! Clica em "Limpar %TEMP%" que eu finjo que não vi.` }),
    udp_ports: c => ({ tag: 'Rede · UDP', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Só ${c.value}? Range baixo dá erro Tcpip 4266! Clica em "Otimizar Rede" pra subir pra 55.000!` }),
    tcp_rsc: () => ({ tag: 'Rede · Latência', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: 'TCP RSC ligado agrupa pacotes e sobe o jitter nas trocas de tiro. Desativa em "Otimizar Rede"!' }),
    nic_advanced: c => ({ tag: 'Rede · NIC', pose: 'point', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: `Na placa de rede: ${c.value}. Pra competitivos, Full-Duplex e Flow Control OFF deixam o ping mais liso!` }),
    vpn_warp: () => ({ tag: 'Rede · WARP/VPN', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: 'Cloudflare WARP/VPN conectado! Em ranked só adiciona rota e jitter — desconecta antes de puxar fila!' }),
    audio_fx: c => ({ tag: 'Áudio · FX', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `Serviço pesado de áudio FX (${c.value})! Isso adora aumentar latência DPC e CPU do audiodg.exe.` }),
    discord_hw: () => ({ tag: 'Discord', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: 'Discord sem Aceleração HW joga o desenho da tela na sua CPU! Liga em Avançado, tá?' }),
    discord_audio: () => ({ tag: 'Discord · Áudio', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: 'Áudio experimental no Discord pesa no audiodg.exe. Muda pra "Padrão" em Voz e Vídeo!' }),
    heavy_apps: c => ({ tag: '2º Plano', pose: 'point', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: `Olha só: ${c.value} abertos e depois reclama de stutter? Tsc... amador! Passa em Apps & Limpeza.` }),
    recorders: c => ({ tag: 'Gravador', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Gravador ativo (${c.value}) comendo CPU/GPU/disco! Desliga clipes automáticos se quiser FPS liso!` }),
    gpu_driver_age: c => ({ tag: 'GPU · Driver', pose: 'point', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: `Driver de vídeo com ${c.value}?! Parece fóssil! Atualiza pra cortar stutters e ganhar FPS.` }),
    gpu_rebar: () => ({ tag: 'BIOS · ReBAR', pose: 'point', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: 'Resizable BAR desligado! Ativa Above 4G Decoding e Re-Size BAR na BIOS — é ganho de graça!' }),
    mouse_acc: () => ({ tag: 'Mira · Mouse', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: 'Aceleração do mouse ligada?! Quer errar todos os flicks?! Desmarca "Aprimorar precisão do ponteiro"!' }),
    val_raw: () => ({ tag: 'VALORANT', pose: 'point', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: 'Buffer de Entrada Bruta desligado no VALORANT! Liga em Geral → Mouse pra aliviar a CPU nos flicks!' }),
    val_mt: () => ({ tag: 'VALORANT', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: 'Renderização Multithread desligada?! Liga isso em Vídeo AGORA — é o maior boost grátis de FPS!' }),
    rust_gc: c => ({ tag: 'Rust · Stutter', pose: 'point', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: `GC Buffer do Rust em ${c.value}! Sobe pra gc.buffer 2048 ou 4096 no console pra cortar travadas.` }),
    mc_mods: () => ({ tag: 'Minecraft', pose: 'point', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: 'Minecraft Java sem Sodium/Lithium nem OptiFine?! Esses mods literalmente dobram seu FPS, sabia?' }),
    mc_render: c => ({ tag: 'Minecraft', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `Render Distance em ${c.value} chora até CPU forte! Baixar pra 12–16 chunks salva os 1% lows.` }),
    cpu_max_state: c => ({ tag: 'CPU · Cap', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `O Estado Máximo da sua CPU tá em ${c.value}?! Você travou o próprio Turbo Boost! Sobe pra 100% agora!` }),
    cpu_turbo_boost: () => ({ tag: 'CPU · Turbo', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: 'Turbo Boost da CPU tá DESATIVADO no plano de energia! Liga isso que você tá perdendo um caminhão de FPS!' }),
    cpu_core_parking: c => ({ tag: 'CPU · Parking', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `${c.value}. Núcleos dormindo = micro-stutter na hora do tiro! Deixa 100% ativos na tomada.` }),
    gpu_vram_idle: c => ({ tag: 'GPU · VRAM', pose: 'pout', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: `Já tem ${c.value} de VRAM usada fora do jogo?! Fecha abas, Wallpaper Engine ou overlays antes de puxar fila!` }),
    gpu_idle_temp: c => ({ tag: 'GPU · Calor', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Sua placa tá em ${c.value} sem nem estar jogando! Limpa essa poeira e melhora o airflow, tsc!` }),
    gpu_shader_cache: c => ({ tag: 'GPU · Cache', pose: 'pout', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: `Cache de shaders em ${c.value}! Já virou lixeira — limpa o DXCache antigo se começar a travar.` }),
    nvidia_overlay: c => ({ tag: 'NVIDIA Overlay', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `${c.value} rodando por baixo dos panos! Se não tá gravando clipe, desliga pra suavizar o frametime.` }),
    overwolf_audit: c => ({ tag: 'Overwolf', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Overwolf (${c.value}) adora devorar CPU e dar stutter em FPS! Se não precisa agora, fecha ou tira do boot.` }),
    discord_overlay: c => ({ tag: 'Discord', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `Discord tá com ${c.value}! Minimiza pra bandeja e desativa o Overlay em jogo que já dá fôlego.` }),
    teamspeak_audit: c => ({ tag: 'TeamSpeak', pose: 'pout', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: `TeamSpeak: ${c.value}. Plugin de overlay em cima do jogo só serve pra atrapalhar o frametime!` }),
    steam_bg_overlay: c => ({ tag: 'Steam · Web', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `Steam WebHelper tá sugando ${c.value}! Jogando fora da Steam? Fecha ela sem dó!` }),
    browsers_bg: c => ({ tag: 'Navegadores', pose: 'point', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: `Navegadores em 2º plano: ${c.value}! É sério que você quer 20 abas competindo com seu jogo?!` }),
    wallpaper_engine: () => ({ tag: 'Wallpaper Engine', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: 'Wallpaper Engine tá rodando atrás do jogo em Tela Cheia?! Coloca em "Pausar" agora, b-baka!' }),
    cloud_sync_bg: c => ({ tag: 'Nuvem · Sync', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `${c.value} sincronizando! Nada pior que perder troca de tiro por causa de upload da nuvem.` }),
    steelseries_audio_apps: c => ({ tag: 'Suite Áudio', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `${c.value} ativo! Clipes/IA de áudio pesam na CPU e GPU — desativa Moments na ranked.` }),
    rgb_periph_bloat: c => ({ tag: 'RGB · Bloat', pose: 'pout', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: `Softwares RGB comendo ${c.value}! Luzinha não dá +10 FPS — fecha o que não precisa!` }),
    win_diagtrack: () => ({ tag: 'Telemetria', pose: 'pout', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: 'Serviço DiagTrack (telemetria) ativo no fundo. Desativar ajuda a cortar picos aleatórios de disco/CPU!' }),
    win_gamebar_cap: () => ({ tag: 'Game Bar', pose: 'point', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: 'Captura do Xbox Game Bar ativa! Desliga isso pra não perder FPS gravando o nada.' }),
    hiberfil_space: () => ({ tag: 'SSD · Hiberfil', pose: 'pout', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: 'Arquivo hiberfil.sys comendo vários GB no C:! Se não usa Hibernação, roda powercfg /h off.' }),
    disk_write_cache: () => ({ tag: 'SSD · Crítico', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: 'Windows rodando em HDD mecânico?! Amigão, um SSD vai mudar sua vida — sério!' }),
    net_lso: () => ({ tag: 'Rede · LSO', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: 'Large Send Offload v2 ligado na placa de rede. Desligar costuma deixar a resposta mais previsível!' }),
    net_pkt_drops: c => ({ tag: 'Rede · Perda', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Sua placa registrou ${c.value}! Testa outro cabo Ethernet e atualiza o driver da NIC.` }),
    win_app_crashes: c => ({ tag: 'Estabilidade', pose: 'pout', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: `${c.value} registrados no Windows! Dá uma olhada nos drivers e no XMP se tá crashando direto.` })
  };

  function getProTip(c) {
    return {
      tag: c.status === 'ok' ? 'OK' : (c.status === 'info' ? 'Info' : (c.status === 'action' ? 'Ação' : 'Aviso')),
      pose: c.status === 'ok' ? 'normal' : (c.status === 'action' ? 'point' : 'pout'),
      anim: 'anim-nod',
      fx: c.status === 'ok' ? '✦' : '!',
      fxCls: c.status === 'ok' ? 'good' : (c.status === 'action' ? 'angry' : 'warn'),
      text: `${c.title}: ${c.value}.${c.fix ? ' ' + c.fix : (c.detail ? ' ' + c.detail : '')}`
    };
  }

  function getTipForCheck(c) {
    if (!c) return null;
    if (!isTsun()) return getProTip(c);
    if (c.status === 'info') {
      return {
        tag: 'Info · Hardware',
        pose: 'normal',
        anim: 'anim-nod',
        fx: '✦',
        fxCls: '',
        text: `${c.title}: ${c.value}. Relaxa, isso aqui é informativo e NÃO tira ponto da sua nota!`
      };
    }
    if (c.status === 'ok') {
      return {
        tag: 'Mandou bem!',
        pose: 'normal',
        anim: 'anim-bounce',
        fx: '✨',
        fxCls: 'good',
        blush: true,
        text: pick([
          `"${c.title}" (${c.value}) tá impecável! N-não vai achar que tô te elogiando, tá?!`,
          `Hmph, "${c.title}" certinho (${c.value}). Até que você aprende rápido... quando me obedece!`,
          `Olha só, "${c.title}" tá nota dez! ...t-tá, eu deixo você ficar feliz por 5 segundos.`
        ])
      };
    }
    if (TSUN_TIPS[c.id]) return TSUN_TIPS[c.id](c);
    const id = String(c.id || '');
    if (id.endsWith('_vsync')) {
      return { tag: 'Input Lag', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `VSync ligado em ${c.title}?! Tá jogando em câmera lenta de propósito? Desliga isso nas opções de vídeo!` };
    }
    if (id.includes('shadow') || id.endsWith('_shq')) {
      return { tag: 'Gráficos · Sombras', pose: 'pout', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: `${c.title} em "${c.value}" devora GPU/CPU! Baixa pra Baixo/Médio que o FPS agradece.` };
    }
    if (id.includes('bloom') || id.includes('motionblur') || id.endsWith('_mb') || id.includes('dof') || id.includes('flares')) {
      return { tag: 'Gráficos · Nitidez', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `${c.title} ligado só borra a tela e gasta GPU! Desliga que fica mil vezes mais limpo!` };
    }
    if (id.includes('_ao') || id.includes('gi') || id.includes('reflect') || id.includes('vollight') || id.includes('grass')) {
      return { tag: 'Gráficos · GPU', pose: 'point', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: `${c.title} em "${c.value}" é pesado demais! Baixar um nível melhora bem os 1% lows.` };
    }
    if (id.includes('reflex')) {
      return { tag: 'NVIDIA Reflex', pose: 'point', anim: 'anim-nod', fx: '💦', fxCls: 'warn', text: 'NVIDIA Reflex desligado?! Liga em Vídeo pra cortar latência entre clique e tela!' };
    }
    if (id.includes('mode')) {
      return { tag: 'Modo de Tela', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `Rodando em "${c.value}". Tela Cheia Exclusiva costuma dar o menor input lag!` };
    }
    if (id.includes('_rt')) {
      return { tag: 'Ray Tracing', pose: 'point', anim: 'anim-shake', fx: '💢', fxCls: 'angry', text: `Ray Tracing em "${c.value}" derrete FPS! Desliga (ou usa DLSS/FSR) se quiser fluidez de verdade!` };
    }
    if (id.startsWith('vol_')) {
      return { tag: 'Espaço em disco', pose: 'pout', anim: 'anim-tilt', fx: '💦', fxCls: 'warn', text: `${c.title} tá apertado (${c.value})! Deixa pelo menos 15% livre pro SSD não ficar lerdo.` };
    }
    if (id.startsWith('ping_')) {
      return { tag: 'Rede · Ping', pose: 'point', anim: 'anim-shake', fx: '💦', fxCls: 'warn', text: `${c.title} marcou ${c.value}. Fecha uploads, desliga WARP e testa na aba Rede Riot!` };
    }
    return {
      tag: c.status === 'action' ? 'Ação urgente' : 'Pulse-chan',
      pose: c.status === 'action' ? 'point' : 'pout',
      anim: c.status === 'action' ? 'anim-shake' : 'anim-nod',
      fx: c.status === 'action' ? '💢' : '💦',
      fxCls: c.status === 'action' ? 'angry' : 'warn',
      text: `${c.title}: ${c.value}. ${c.fix || 'Vale revisar esse ajuste — confia na profissional!'}`
    };
  }

  function triggerAnim(animClass, fxChar, fxCls, blush) {
    if (blush) {
      mascotEl.setAttribute('data-blush', 'true');
      clearTimeout(blushTimer);
      blushTimer = setTimeout(() => mascotEl.removeAttribute('data-blush'), 2600);
    } else {
      mascotEl.removeAttribute('data-blush');
    }
    if (reducedMotion) return;
    if (mascotBreath && animClass) {
      mascotBreath.classList.remove('pop', 'anim-bounce', 'anim-shake', 'anim-nod', 'anim-tilt', 'anim-fluster');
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
    typeText(text, Boolean(isScanning || opts.instant));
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
      mascotEl.removeAttribute('data-blush');
      mascotEl.classList.add('analyzing-hero');
      document.body.classList.add('is-analyzing');
    } else if (opts.anim || opts.fx || opts.blush) {
      triggerAnim(opts.anim || 'pop', opts.fx || '', opts.fxCls || '', Boolean(opts.blush));
    } else {
      mascotEl.removeAttribute('data-blush');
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
    say(tip.text, tip.pose, false, {
      tag: tip.tag,
      anim: tip.anim,
      fx: tip.fx,
      fxCls: tip.fxCls,
      blush: tip.blush
    });
  }

  function buildHardwareRoasts(data) {
    const out = [];
    if (!isTsun() || !data) return out;
    const specs = data.specs || {};
    const shortGpu = String(specs.gpu || '').replace('NVIDIA GeForce ', '').replace('AMD Radeon ', '');
    const hour = new Date().getHours();
    if (hour >= 1 && hour <= 5) {
      out.push({
        tag: 'Madrugada · Ei!',
        pose: 'pout',
        anim: 'anim-tilt',
        fx: '💦',
        fxCls: 'warn',
        text: `Jogando às ${hour}h da manhã?! Depois perde PDL por sono e coloca a culpa no FPS, né?!`
      });
    }
    const find = id => findCheckById(id);
    const xmp = find('ram_xmp');
    const monMax = find('mon_max_hz');
    const heavy = find('heavy_apps');
    const strongGpu = /RTX|RX 6[7-9]|RX 7[7-9]|RX 90|4070|4080|4090|3070|3080|3090|3060 Ti/i.test(shortGpu);
    if (strongGpu && xmp && xmp.status !== 'ok') {
      out.push({
        tag: 'Roast · Combo',
        pose: 'point',
        anim: 'anim-shake',
        fx: '💢',
        fxCls: 'angry',
        text: `${shortGpu} e RAM sem XMP... parabéns, você capou o próprio PC! Anda, liga isso na BIOS, b-baka!`
      });
    }
    if (monMax && monMax.status !== 'ok') {
      out.push(TSUN_TIPS.mon_max_hz(monMax));
    }
    if (heavy && heavy.status !== 'ok' && /\d{4}\s*MB/.test(String(heavy.value || ''))) {
      out.push({
        tag: 'Roast · 2º Plano',
        pose: 'pout',
        anim: 'anim-shake',
        fx: '💦',
        fxCls: 'warn',
        text: `Um monte de app pesado (${heavy.value}) aberto e ainda reclama de micro-stutter? Deixa que eu resolvo!`
      });
    }
    return out;
  }

  function buildGradeIntro(data) {
    const score = Number(data.score || 0);
    const grade = data.grade || '?';
    if (!isTsun()) {
      return {
        tag: `Nota ${grade} · ${score}/100`,
        pose: 'normal',
        anim: 'anim-nod',
        fx: '✦',
        fxCls: score >= 85 ? 'good' : '',
        text: `Diagnóstico concluído: ${score}/100 (Nota ${grade}). ${((data.scoreBreakdown && data.scoreBreakdown.deductions) || []).length} pendência(s) encontrada(s).`
      };
    }
    if (grade === 'S') {
      return {
        tag: `Nota S · ${score}/100`,
        pose: 'normal',
        anim: 'anim-bounce',
        fx: '👑',
        fxCls: 'gold',
        blush: true,
        text: `N-nota S (${score}/100)?! Hmph... óbvio que só conseguiu porque obedeceu às MINHAS dicas! N-não vai ficar se achando agora, tá?!`
      };
    }
    if (grade === 'A') {
      return {
        tag: `Nota A · ${score}/100`,
        pose: 'normal',
        anim: 'anim-bounce',
        fx: '✨',
        fxCls: 'good',
        blush: true,
        text: `${score}/100 (Nota A)... nada mal! Mas eu não me contento com quase perfeito — bora pegar esse S!`
      };
    }
    if (grade === 'B') {
      return {
        tag: `Nota B · ${score}/100`,
        pose: 'pout',
        anim: 'anim-nod',
        fx: '💦',
        fxCls: 'warn',
        text: `Nota B (${score}/100)? Dá pro gasto, mas tem FPS sobrando na mesa. Clica nos cards que eu te mostro!`
      };
    }
    if (grade === 'C') {
      return {
        tag: `Nota C · ${score}/100`,
        pose: 'point',
        anim: 'anim-shake',
        fx: '💢',
        fxCls: 'angry',
        text: `Nota C (${score}/100)... tsc, seu PC tá implorando por ajuda! Segue minha lista antes que eu perca a paciência!`
      };
    }
    return {
      tag: `Nota D · ${score}/100`,
      pose: 'point',
      anim: 'anim-fluster',
      fx: '💢',
      fxCls: 'angry',
      text: `O-o quê?! ${score}/100?! Como essa máquina ainda dá vídeo?! Fica quietinho aí que a profissional vai fazer milagre!`
    };
  }

  function buildQueue(data) {
    const q = [];
    if (!data) {
      return [{
        tag: 'Pulse-chan',
        pose: 'normal',
        anim: 'anim-nod',
        fx: '✦',
        fxCls: '',
        text: isTsun()
          ? 'Deixa comigo! Vou auditar cada canto desse PC pra te provar quem entende de verdade.'
          : 'Analisando seu setup para exibir dicas personalizadas.'
      }];
    }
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
          q.push({
            tag: `${gs.name} · Meta batida`,
            pose: 'normal',
            anim: 'anim-bounce',
            fx: '✨',
            fxCls: 'good',
            blush: isTsun(),
            text: isTsun()
              ? `Média de ${avg} FPS no ${gs.name} — bateu a meta de ${goal}! Hmph, nada mal... só não esquece que eu ajudei!`
              : `Média de ${avg} FPS no ${gs.name} (meta de ${goal} atingida).`
          });
        } else {
          q.push({
            tag: `${gs.name} · Meta ${goal}`,
            pose: 'point',
            anim: 'anim-nod',
            fx: '💦',
            fxCls: 'warn',
            text: isTsun()
              ? `No ${gs.name} sua média tá em ${avg} FPS (faltam ${goal - avg} pra meta de ${goal}). Olha Pendências que eu resolvo!`
              : `No ${gs.name} sua média está em ${avg} FPS (faltam ${goal - avg} para a meta de ${goal}).`
          });
        }
      }
      for (const d of (gs.deductions || []).slice(0, 6)) q.push(getTipForCheck(d));
      if ((gs.deductions || []).length === 0) {
        q.push({
          tag: `${gs.name} · Nota ${gs.grade}`,
          pose: 'normal',
          anim: 'anim-bounce',
          fx: '👑',
          fxCls: 'gold',
          blush: isTsun(),
          text: isTsun()
            ? `${gs.name} com ${gs.score}/100! Tudo perfeito — se perder agora a culpa é só da sua mira, viu?`
            : `${gs.name}: ${gs.score}/100 — nenhuma pendência encontrada.`
        });
      }
      return q;
    }

    if (tab === 'catalog') {
      const inst = (data.supportedGames || []).filter(g => g.installed).length;
      q.push({
        tag: 'Catálogo',
        pose: 'normal',
        anim: 'anim-nod',
        fx: '✦',
        fxCls: '',
        text: isTsun()
          ? `${(data.supportedGames || []).length} jogos suportados e achei ${inst} instalado(s). Seleciona só os que você realmente joga, tá?`
          : `${(data.supportedGames || []).length} jogos suportados (${inst} instalados detectados).`
      });
      return q;
    }

    if (tab === 'apps') {
      const rec = (data.runningApps || []).filter(a => a.suggestedAction === 'close');
      const mb = rec.reduce((s, a) => s + (a.ramMb || 0), 0);
      if (rec.length > 0) {
        q.push({
          tag: 'Apps 2º Plano',
          pose: 'point',
          anim: 'anim-shake',
          fx: '💦',
          fxCls: 'warn',
          text: isTsun()
            ? `${rec.length} app(s) sobrando (~${mb} MB)! O maior é ${rec[0].label} (${rec[0].ramMb} MB). Deixa que eu faço a faxina!`
            : `${rec.length} app(s) sugeridos para fechar (~${mb} MB). Maior: ${rec[0].label} (${rec[0].ramMb} MB).`
        });
      } else {
        q.push({
          tag: 'PC Limpinho',
          pose: 'normal',
          anim: 'anim-bounce',
          fx: '✨',
          fxCls: 'good',
          blush: isTsun(),
          text: isTsun()
            ? 'Zero app pesado sugerido pra fechar agora! ...hmph, tá ficando organizado, né?'
            : 'Nenhum aplicativo pesado pendente para fechamento.'
        });
      }
      return q;
    }

    const deds = (data.scoreBreakdown && data.scoreBreakdown.deductions) || [];
    q.push(buildGradeIntro(data));
    for (const r of buildHardwareRoasts(data)) q.push(r);
    for (const d of deds.slice(0, 8)) q.push(getTipForCheck(d));
    if (deds.length > 0 && isTsun()) {
      q.push({
        tag: `Setup · ${data.score}/100`,
        pose: 'pout',
        anim: 'anim-tilt',
        fx: '✨',
        fxCls: 'warn',
        text: `Esse ${shortCpu} + ${shortGpu} tem potencial! Só faltam ${deds.length} ajuste(s). Clica em qualquer card que eu te ensino!`
      });
    }
    return q;
  }

  function refreshQueue(sayFirst) {
    queue = buildQueue(state.lastData);
    queueIdx = 0;
    if (sayFirst && queue.length > 0 && !mascotEl.classList.contains('scanning')) {
      const it = queue[0];
      say(it.text, it.pose, false, {
        tag: it.tag,
        anim: it.anim,
        fx: it.fx,
        fxCls: it.fxCls,
        blush: it.blush
      });
    }
  }

  function onScanComplete(data) {
    const prevScore = prefs.lastScore;
    const newScore = (data && typeof data.score === 'number') ? data.score : null;
    prefs.scanCount = (prefs.scanCount || 0) + 1;

    let deltaTip = null;
    if (prevScore !== null && newScore !== null && newScore !== prevScore) {
      const diff = newScore - prevScore;
      if (diff >= 3) {
        deltaTip = {
          tag: `Evolução +${diff} pts`,
          pose: 'normal',
          anim: 'anim-bounce',
          fx: '✨',
          fxCls: 'good',
          blush: isTsun(),
          text: isTsun()
            ? `Subiu +${diff} pontos (${prevScore} -> ${newScore})?! Tsc... até que você não é tão caso perdido assim quando me escuta!`
            : `Score subiu +${diff} pontos (de ${prevScore} para ${newScore}).`
        };
      } else if (diff <= -3) {
        deltaTip = {
          tag: `Queda ${diff} pts`,
          pose: 'pout',
          anim: 'anim-shake',
          fx: '💢',
          fxCls: 'angry',
          text: isTsun()
            ? `EI!! Sua nota CAIU ${Math.abs(diff)} pontos (${prevScore} -> ${newScore})! O que você instalou aí enquanto eu não tava olhando?!`
            : `Score caiu ${Math.abs(diff)} pontos (de ${prevScore} para ${newScore}).`
        };
      }
    }

    if (newScore !== null) {
      prefs.lastScore = newScore;
      prefs.lastGrade = data.grade || prefs.lastGrade;
    }
    persistPrefs();

    queue = buildQueue(data);
    queueIdx = 0;
    if (deltaTip) {
      queue.unshift(deltaTip);
      speakTip(deltaTip, 10000);
    } else {
      refreshQueue(true);
    }
  }

  function onThemeChange(scheme) {
    if (mascotEl.classList.contains('scanning')) return;
    if (!isTsun()) return;
    if (scheme === 'light') {
      speakTip({
        tag: 'AI MEUS OLHOS',
        pose: 'pout',
        anim: 'anim-shake',
        fx: '💦',
        fxCls: 'warn',
        text: 'AI MEUS OLHOS!! Modo claro?! Você quer me cegar?!'
      }, 6500);
    } else {
      speakTip({
        tag: 'Ufa!',
        pose: 'normal',
        anim: 'anim-nod',
        fx: '✨',
        fxCls: 'good',
        text: 'Ufa, modo escuro... finalmente uma decisão decente hoje!'
      }, 5500);
    }
  }

  function startScanLines() {
    const steps = isTsun()
      ? [
          { text: 'Espera aí! Auditando BIOS, RAM, GPU, PCIe e rede — não mexe em nada, b-baka!', sub: 'Verificando hardware, drivers, HAGS, Hz e latência...', pose: 'point' },
          { text: 'Conferindo gráficos e configs dos seus jogos selecionados!', sub: 'Lendo VALORANT, CS2, LoL, Minecraft, Deadlock, Rocket League e +16...', pose: 'pout' },
          { text: 'Calculando as notas isoladas... calma que a profissional já termina!', sub: 'Montando diagnóstico, roasts e apps em segundo plano...', pose: 'normal' }
        ]
      : [
          { text: 'Analisando hardware, BIOS, energia e drivers...', sub: 'Verificando CPU, RAM, GPU, PCIe, HAGS e monitor...', pose: 'point' },
          { text: 'Verificando configurações dos jogos suportados...', sub: 'Lendo arquivos de vídeo e telemetria local...', pose: 'pout' },
          { text: 'Calculando score global e scores por jogo...', sub: 'Montando diagnóstico completo...', pose: 'normal' }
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

  // Initial state
  syncModeBtn();
  if (prefs.mascotHidden) {
    userHidMascot = true;
    mascotEl.classList.add('hidden');
    mascotRestore.classList.remove('hidden');
  }

  if (mascotBubble) {
    mascotBubble.addEventListener('click', e => {
      if (e.target.closest('button')) return;
      if (typeTimer) finishTyping();
    });
  }

  if (mascotModeBtn) {
    mascotModeBtn.addEventListener('click', e => {
      e.stopPropagation();
      prefs.mascotMode = isTsun() ? 'pro' : 'tsundere';
      syncModeBtn();
      persistPrefs();
      refreshQueue(false);
      if (isTsun()) {
        speakTip({
          tag: 'Pulse-chan · Tsun',
          pose: 'pout',
          anim: 'anim-fluster',
          fx: '💢',
          fxCls: 'angry',
          blush: true,
          text: 'Hmph! Sentiu falta do meu charme, né? Pode deixar que eu volto a puxar sua orelha!'
        }, 7000);
      } else {
        speakTip({
          tag: 'Modo Técnico',
          pose: 'normal',
          anim: 'anim-nod',
          fx: '✦',
          fxCls: '',
          text: 'Modo técnico ativado. Exibindo diagnósticos diretos e objetivos.'
        }, 6000);
      }
    });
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
    refreshQueue(false);
    persistPrefs();
    if (isTsun()) {
      speakTip({
        tag: 'Pulse-chan',
        pose: 'pout',
        anim: 'anim-bounce',
        fx: '✨',
        fxCls: '',
        blush: true,
        text: 'Hmph! Voltou correndo pra mim, né? Sabia que você não aguenta 5 minutos sem a minha genialidade!'
      }, 7500);
    } else {
      refreshQueue(true);
    }
  });

  document.getElementById('mascot-btn').addEventListener('click', () => {
    lastActivityAt = Date.now();
    if (mascotEl.classList.contains('scanning')) {
      triggerAnim('anim-shake', isTsun() ? '💢' : '!', isTsun() ? 'angry' : '');
      return;
    }
    if (typeTimer) {
      finishTyping();
      return;
    }

    // Spam-poke easter egg
    const now = Date.now();
    pokeTimes = pokeTimes.filter(t => now - t < 2600);
    pokeTimes.push(now);
    if (isTsun() && pokeTimes.length >= 7) {
      state.holdMascotUntil = now + 8000;
      say(
        'T-tá bom, CHEGA!! Mais um clique e eu tiro 10 pontos da sua nota! (...hmph, brincadeira, sou justa demais pra isso!)',
        'point',
        false,
        { tag: 'EI!! CHEGA!', anim: 'anim-fluster', fx: '💢', fxCls: 'angry', blush: true }
      );
      return;
    }
    if (isTsun() && pokeTimes.length >= 4) {
      state.holdMascotUntil = now + 6500;
      say(
        'Ei! Para de ficar me cutucando! Vai arrumar seu PC em vez de me irritar!',
        'pout',
        false,
        { tag: 'Cutucão!', anim: 'anim-shake', fx: '💢', fxCls: 'angry', blush: true }
      );
      return;
    }

    if (queue.length === 0) refreshQueue(false);
    queueIdx = (queueIdx + 1) % queue.length;
    const item = queue[queueIdx];
    const tagTxt = queue.length > 1 ? `${item.tag} (${queueIdx + 1}/${queue.length})` : item.tag;
    state.holdMascotUntil = Date.now() + 9000;
    say(item.text, item.pose, false, {
      tag: tagTxt,
      anim: item.anim,
      fx: item.fx,
      fxCls: item.fxCls,
      blush: item.blush
    });
  });

  // Idle chatter every 15s (fires after 55s inactivity)
  const markActive = () => { lastActivityAt = Date.now(); };
  document.addEventListener('pointerdown', markActive, { passive: true });
  document.addEventListener('keydown', markActive, { passive: true });
  setInterval(() => {
    const now = Date.now();
    if (!isTsun() || userHidMascot || mascotEl.classList.contains('scanning')) return;
    if (now < state.holdMascotUntil || now - lastActivityAt < 55000 || now - lastIdleSayAt < 65000) return;
    if (!state.lastData) return;
    lastIdleSayAt = now;
    const line = pick([
      'Ei, dormiu no teclado? Esses 1% lows não vão subir sozinhos...',
      'Ficar me encarando assim é estranho, tá? Clica logo num card!',
      'Se tá achando que eu vou deixar esse PC desregulado, tá muito enganado!'
    ]);
    say(line, pick(['pout', 'normal']), false, { tag: 'Pulse-chan', anim: 'anim-tilt', fx: '💦', fxCls: 'warn' });
  }, 15000);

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

  window.PCP.idol = {
    say,
    speakTip,
    getTipForCheck,
    refreshQueue,
    onScanComplete,
    onThemeChange,
    startScanLines,
    stopScanLines,
    isScanning: () => mascotEl.classList.contains('scanning'),
    onCheckClick: id => {
      const c = findCheckById(id);
      if (c) speakTip(getTipForCheck(c), 10000);
    }
  };
})();
