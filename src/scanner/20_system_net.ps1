# ==========================================================
# 5. REDE & LATÊNCIA
# ==========================================================
$netChecks = New-Object System.Collections.Generic.List[object]

$activeNet = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'Virtual|Hyper-V|Hamachi|WARP|Loopback' } | Sort-Object LinkSpeed -Descending | Select-Object -First 1
$netSummary = 'Offline'
if ($activeNet) {
    $isWifi = ($activeNet.MediaType -match '802\.11' -or $activeNet.Name -match 'Wi-Fi|Wireless')
    $netSummary = if ($isWifi) { "Wi-Fi ($($activeNet.LinkSpeed))" } else { "Cabo ($($activeNet.LinkSpeed))" }
    if ($isWifi) {
        [void]$netChecks.Add((New-Check 'net_type' 'Tipo de Conexão' $netSummary 'info' 'Baixo' "$($activeNet.InterfaceDescription) — informação física de rede, não reduz sua nota." 'Dica opcional: cabo Ethernet Cat5e/Cat6 costuma reduzir jitter em jogos competitivos.'))
    } elseif ($activeNet.LinkSpeed -match '^100 ') {
        [void]$netChecks.Add((New-Check 'net_type' 'Tipo de Conexão' $netSummary 'info' 'Baixo' "$($activeNet.InterfaceDescription) em 100 Mbps — informação física, não reduz sua nota." 'Dica opcional: teste outro cabo Cat5e/Cat6 ou porta Gigabit no roteador.'))
    } else {
        [void]$netChecks.Add((New-Check 'net_type' 'Tipo de Conexão' $netSummary 'info' 'Baixo' "$($activeNet.InterfaceDescription)." ''))
    }
}

$udpText = (netsh int ipv4 show dynamicport udp) -join "`n"
$udpMatches = [regex]::Matches($udpText, ':\s*(\d+)')
$udpPorts = 0
if ($udpMatches.Count -ge 2) { $udpPorts = [int]$udpMatches[1].Groups[1].Value }
if ($udpPorts -ge 40000) {
    [void]$netChecks.Add((New-Check 'udp_ports' 'Portas Efêmeras UDP' "$udpPorts portas" 'ok' 'Alto' 'Folga ampla para jogos, Discord e navegação sem erro Tcpip 4266.' ''))
} else {
    [void]$netChecks.Add((New-Check 'udp_ports' 'Portas Efêmeras UDP' "$udpPorts portas" 'action' 'Alto' 'Range padrão baixo (16k) pode causar esgotamento de portas (Tcpip 4266) e travas de rede.' 'Clique em Otimizar Rede (Admin, sem reiniciar).' 'network'))
}

$tcpRsc = ((netsh int tcp show global) | Select-String -Pattern 'Segmento|Coalescing|RSC' | Select-Object -First 1).Line
if ($tcpRsc -match 'disabled|desabilitado|desativado') {
    [void]$netChecks.Add((New-Check 'tcp_rsc' 'TCP RSC (Coalescing)' 'Desativado' 'ok' 'Medio' 'Reduz retenção de pacotes e micro-latência em placas Gigabit/2.5GbE.' ''))
} else {
    [void]$netChecks.Add((New-Check 'tcp_rsc' 'TCP RSC (Coalescing)' 'Ativado' 'action' 'Medio' 'Pode agrupar pacotes e aumentar jitter/micro-lag em jogos online.' 'Clique em Otimizar Rede (Admin, sem reiniciar).' 'network'))
}

$warpCli = 'C:\Program Files\Cloudflare\Cloudflare WARP\warp-cli.exe'
$warpInstalled = Test-Path $warpCli
$warpUp = $false
if ($warpInstalled) {
    $ws = (& $warpCli status 2>&1) -join ' '
    if ($ws -match 'Connected') {
        $warpUp = $true
    }
}

if ($activeNet) {
    $dns4 = @((Get-DnsClientServerAddress -InterfaceAlias $activeNet.Name -AddressFamily IPv4).ServerAddresses)
    $dnsStr = if ($dns4.Count -gt 0) { $dns4 -join ', ' } else { 'Automático' }
    if ($warpUp -and ($dnsStr -match '^127\.0\.2\.')) {
        [void]$netChecks.Add((New-Check 'dns' 'DNS IPv4' "$dnsStr (Proxy WARP)" 'ok' 'Baixo' 'DNS interceptado temporariamente pelo Cloudflare WARP. Ao desconectar o WARP, volta para o DNS configurado na placa.' ''))
    } elseif (($dns4 -contains '1.1.1.1') -and ($dns4 -contains '1.0.0.1')) {
        [void]$netChecks.Add((New-Check 'dns' 'DNS IPv4' "$dnsStr (Cloudflare)" 'ok' 'Baixo' 'DNS rápido e estável configurado.' ''))
    } else {
        [void]$netChecks.Add((New-Check 'dns' 'DNS IPv4' $dnsStr 'warn' 'Baixo' 'DNS diferente da Cloudflare (1.1.1.1 / 1.0.0.1).' 'Opcional: clique em Otimizar Rede para aplicar Cloudflare.' 'network'))
    }

    $ethProps = Get-NetAdapterAdvancedProperty -Name $activeNet.Name
    if ($ethProps) {
        $ecoOn = @()
        foreach ($pn in @('Power Saving Mode','Ethernet Verde','Green Ethernet','Gigabit Lite','Energy-Efficient Ethernet','Energia Eficiente Ethernet')) {
            $pr = $ethProps | Where-Object { $_.DisplayName -eq $pn }
            if ($pr -and ($pr.DisplayValue -match '^(Activado|Ativado|Enabled)$')) { $ecoOn += $pn }
        }
        $im = $ethProps | Where-Object { $_.DisplayName -match 'Modera|Interrupt Moderation' } | Select-Object -First 1
        if ($ecoOn.Count -eq 0) {
            $imTxt = if ($im) { " | Moderação: $($im.DisplayValue)" } else { '' }
            [void]$netChecks.Add((New-Check 'nic_eco' 'Economia de Energia da Placa' "OFF$imTxt" 'ok' 'Medio' 'Sem modos de economia derrubando ou atrasando pacotes.' ''))
        } else {
            [void]$netChecks.Add((New-Check 'nic_eco' 'Economia de Energia da Placa' "$($ecoOn.Count) ativa(s)" 'warn' 'Medio' "Ativado: $($ecoOn -join ', ')." 'Desative nas propriedades avançadas da placa no Gerenciador de Dispositivos.'))
        }

        $isHalfDuplex = (-not $isWifi) -and ($null -ne $activeNet.FullDuplex) -and (-not $activeNet.FullDuplex)
        $fc = $ethProps | Where-Object { $_.RegistryKeyword -eq '*FlowControl' -or $_.DisplayName -match 'Flow Control|Control.*Fluxo' } | Select-Object -First 1
        $fcOn = $false
        if ($fc) {
            $fcVals = @($fc.RegistryValue)
            if (($fc.DisplayValue -notmatch 'Desa|Disa|Off') -and ($fcVals -notcontains '0')) { $fcOn = $true }
        }
        if ($isHalfDuplex) {
            [void]$netChecks.Add((New-Check 'nic_advanced' 'Duplex & Controle de Fluxo' 'Half-Duplex detectado!' 'action' 'Alto' 'Conexão em Half-Duplex causa colisões de pacote e perda severa de performance.' 'Troque o cabo de rede e defina Velocidade e Duplex como Auto Negociação nas propriedades da placa.'))
        } elseif ($fcOn) {
            [void]$netChecks.Add((New-Check 'nic_advanced' 'Duplex & Controle de Fluxo' "Flow Control ativo ($($fc.DisplayValue))" 'warn' 'Baixo' 'Controle de fluxo pode pausar pacotes em picos de rede.' 'Opcional: desative Controle de Fluxo (*FlowControl) nas propriedades avançadas da placa de rede para menor latência.'))
        } else {
            [void]$netChecks.Add((New-Check 'nic_advanced' 'Duplex & Controle de Fluxo' 'Full-Duplex · Flow Control OFF' 'ok' 'Baixo' 'Transmissão bidirecional plena sem pausas de controle de fluxo.' ''))
        }
    }
}

if ($warpInstalled) {
    if ($warpUp) {
        [void]$netChecks.Add((New-Check 'vpn_warp' 'Cloudflare WARP / VPN' 'Conectado' 'warn' 'Alto' 'Túneis VPN/WARP podem adicionar jitter, erros de pacote e perda de conexão em jogos.' 'Desconecte o WARP na bandeja antes de jogar competitivo.'))
    } else {
        [void]$netChecks.Add((New-Check 'vpn_warp' 'Cloudflare WARP / VPN' 'Desconectado' 'ok' 'Alto' 'Sem túnel interceptando o tráfego de jogos.' ''))
    }
} else {
    [void]$netChecks.Add((New-Check 'vpn_warp' 'Cloudflare WARP / VPN' 'Não instalado' 'ok' 'Baixo' 'Sem overhead de VPN local.' ''))
}

$ago12 = (Get-Date).AddHours(-12)
$netEventStart = if ($bootTime -gt $ago12) { $bootTime } else { $ago12 }
$tcpEvList = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Tcpip'; Id=4227,4266; StartTime=$netEventStart} -ErrorAction SilentlyContinue | Sort-Object TimeCreated -Descending)
$whea17 = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'; Id=17; StartTime=$netEventStart} -ErrorAction SilentlyContinue).Count

$ev4266 = @($tcpEvList | Where-Object { $_.Id -eq 4266 })
$ev4227 = @($tcpEvList | Where-Object { $_.Id -eq 4227 })
$lastTcpEv = if ($tcpEvList.Count -gt 0) { $tcpEvList[0] } else { $null }
$lastTcpStr = if ($lastTcpEv) { $lastTcpEv.TimeCreated.ToString('dd/MM HH:mm') } else { '' }
$lastTcpAgeMin = if ($lastTcpEv) { ((Get-Date) - $lastTcpEv.TimeCreated).TotalMinutes } else { 9999 }

if ($tcpEvList.Count -eq 0) {
    [void]$netChecks.Add((New-Check 'tcp_errs' 'Erros Tcpip 4266/4227 (recentes)' '0 eventos (recentes)' 'ok' 'Medio' 'Nenhum esgotamento de porta registrado desde o último boot (últimas 12h).' ''))
} elseif ($ev4266.Count -eq 0 -and $ev4227.Count -le 2) {
    [void]$netChecks.Add((New-Check 'tcp_errs' 'Erros Tcpip 4266/4227 (recentes)' "$($ev4227.Count) TCP isolado(s)" 'ok' 'Medio' "Último em $lastTcpStr — eventos 4227 isolados (ex.: reconexão de VPN/navegador/sync) são normais e não indicam esgotamento." ''))
} elseif ($ev4266.Count -le 2 -and $udpPorts -ge 40000 -and $lastTcpAgeMin -gt 30) {
    [void]$netChecks.Add((New-Check 'tcp_errs' 'Erros Tcpip 4266/4227 (recentes)' "Resolvido ($udpPorts portas)" 'ok' 'Medio' "Último 4266 em $lastTcpStr (antes/durante ajuste); com $udpPorts portas UDP já está protegido." ''))
} else {
    [void]$netChecks.Add((New-Check 'tcp_errs' 'Erros Tcpip 4266/4227 (recentes)' "$($tcpEvList.Count) evento(s) · último $lastTcpStr" 'warn' 'Medio' "Recorrência recente: $($ev4266.Count) erro(s) 4266 (UDP) e $($ev4227.Count) erro(s) 4227 (TCP) desde $($netEventStart.ToString('dd/MM HH:mm'))." 'Clique em Otimizar Rede e feche apps P2P/VPN/WARP se estiverem abrindo muitas conexões.' 'network'))
}
if ($whea17 -eq 0) {
    [void]$netChecks.Add((New-Check 'whea17' 'Erros PCIe WHEA-17 (recentes)' '0 eventos' 'ok' 'Medio' 'Sem erros corrigidos de barramento PCIe desde o último boot (últimas 12h).' ''))
} else {
    [void]$netChecks.Add((New-Check 'whea17' 'Erros PCIe WHEA-17 (recentes)' "$whea17 evento(s)" 'warn' 'Medio' 'Erro de hardware PCIe corrigido recente (comum com driver Realtek antigo).' 'Atualize driver da placa de rede/chipset e BIOS.'))
}

function Measure-HostLatency([string]$targetHost, [string]$label, [string]$region, [int]$count = 3) {
    $times = New-Object System.Collections.Generic.List[double]
    $lost = 0
    $method = 'ICMP'
    $pingObj = New-Object System.Net.NetworkInformation.Ping
    for ($i = 0; $i -lt $count; $i++) {
        try {
            $reply = $pingObj.Send($targetHost, 1200)
            if ($reply -and $reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                [void]$times.Add([double]$reply.RoundtripTime)
            } else {
                $lost++
            }
        } catch {
            $lost++
        }
    }
    $pingObj.Dispose()
    # Fallback to TCP 443 if ICMP was blocked
    if ($times.Count -eq 0 -and $targetHost -match '[a-zA-Z]') {
        $method = 'TCP'
        $lost = 0
        for ($i = 0; $i -lt $count; $i++) {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            try {
                $tc = New-Object System.Net.Sockets.TcpClient
                $ar = $tc.BeginConnect($targetHost, 443, $null, $null)
                if ($ar.AsyncWaitHandle.WaitOne(1200, $false) -and $tc.Connected) {
                    $sw.Stop()
                    [void]$times.Add([double]$sw.ElapsedMilliseconds)
                } else {
                    $lost++
                }
                $tc.Close()
            } catch {
                $lost++
            }
        }
    }
    if ($times.Count -gt 0) {
        $avg = [math]::Round(($times | Measure-Object -Average).Average, 1)
        $min = [math]::Round(($times | Measure-Object -Minimum).Minimum, 1)
        $max = [math]::Round(($times | Measure-Object -Maximum).Maximum, 1)
        $jit = [math]::Round($max - $min, 1)
        $lossPct = [math]::Round(($lost / $count) * 100, 0)
        $quality = if ($lossPct -eq 0 -and $avg -le 35 -and $jit -le 10) { 'excelente' } elseif ($lossPct -le 10 -and $avg -le 75 -and $jit -le 20) { 'bom' } else { 'instavel' }
        return [ordered]@{
            name     = $label
            host     = $targetHost
            region   = $region
            avgMs    = $avg
            minMs    = $min
            maxMs    = $max
            jitterMs = $jit
            lossPct  = [int]$lossPct
            sent     = $count
            quality  = $quality
            method   = $method
        }
    }
    return [ordered]@{
        name     = $label
        host     = $targetHost
        region   = $region
        avgMs    = -1
        minMs    = -1
        maxMs    = -1
        jitterMs = -1
        lossPct  = 100
        sent     = $count
        quality  = 'offline'
        method   = $method
    }
}

$gw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Where-Object { $_.NextHop -ne '0.0.0.0' } | Select-Object -First 1).NextHop
$valorantNet = New-Object System.Collections.Generic.List[object]

$baseTargets = @()
if ($gw) { $baseTargets += @{ Id='ping_gw'; Label="Roteador ($gw)"; Host=$gw; Region='Rede Local'; AddCheck=$true } }
$baseTargets += @{ Id='ping_cf'; Label='Cloudflare (1.1.1.1)'; Host='1.1.1.1'; Region='DNS'; AddCheck=$true }
$baseTargets += @{ Id='ping_val_br'; Label='VALORANT BR — Riot Edge'; Host='glz-br-1.na.a.pvp.net'; Region='Brasil (Riot)'; AddCheck=$true }
$baseTargets += @{ Id='ping_val_sp'; Label='VALORANT BR — AWS São Paulo'; Host='dynamodb.sa-east-1.amazonaws.com'; Region='São Paulo'; AddCheck=$true }
$baseTargets += @{ Id='ping_riot_br'; Label='Riot Direct BR'; Host='br.api.riotgames.com'; Region='Brasil (API)'; AddCheck=$false }
$baseTargets += @{ Id='ping_val_na'; Label='VALORANT NA East'; Host='dynamodb.us-east-1.amazonaws.com'; Region='Virginia'; AddCheck=$false }
$baseTargets += @{ Id='ping_val_eu'; Label='VALORANT EU Central'; Host='dynamodb.eu-central-1.amazonaws.com'; Region='Frankfurt'; AddCheck=$false }

foreach ($t in $baseTargets) {
    $res = Measure-HostLatency $t.Host $t.Label $t.Region 3
    [void]$valorantNet.Add($res)
    if ($t.AddCheck) {
        if ($res.avgMs -ge 0) {
            $maxOkAvg = if ($t.Id -eq 'ping_val_sp') { 85 } else { 60 }
            $st = if ($res.lossPct -eq 0 -and $res.jitterMs -le 15 -and $res.avgMs -le $maxOkAvg) { 'ok' } else { 'warn' }
            $fx = if ($st -ne 'ok') { 'Verifique uploads em paralelo, desconecte VPN/WARP ou teste Bufferbloat.' } else { '' }
            $fa = if ($st -ne 'ok') { 'open_bufferbloat' } else { '' }
            [void]$netChecks.Add((New-Check $t.Id "Ping $($t.Label)" "$($res.avgMs) ms · jitter $($res.jitterMs) ms" $st 'Alto' "Perda: $($res.lossPct)% (Min $($res.minMs)ms / Max $($res.maxMs)ms · $($res.method))." $fx $fa))
        } else {
            [void]$netChecks.Add((New-Check $t.Id "Ping $($t.Label)" 'Sem resposta' 'warn' 'Medio' 'Não respondeu a ICMP nem TCP 443.' 'Verifique conexão, firewall ou VPN/WARP.' 'open_bufferbloat'))
        }
    }
}

[void]$categories.Add([ordered]@{ id='network'; title='Rede & Ping'; icon='wifi'; checks=$netChecks })

# ==========================================================
# 6. APPS EM 2º PLANO & JOGOS
# ==========================================================
$appChecks = New-Object System.Collections.Generic.List[object]

$recorders = @(Get-Process | Where-Object { $_.Name -match '^(ow-obs|obs64|MedalEncoder|Outplayed|BDcam)$' })
if ($recorders.Count -gt 0) {
    $recNames = ($recorders.Name | Select-Object -Unique) -join ', '
    [void]$appChecks.Add((New-Check 'recorders' 'Gravadores de Vídeo Ativos' $recNames 'action' 'Alto' 'Gravação/clipes automáticos ativos consomem CPU, GPU e disco durante as partidas.' 'Desative Highlights/Gravação automática no app (ex.: Valorant Tracker / Outplayed / OBS).'))
} else {
    [void]$appChecks.Add((New-Check 'recorders' 'Gravadores de Vídeo Ativos' 'Nenhum ativo' 'ok' 'Alto' 'Zero captura de vídeo pesando em 2º plano.' ''))
}

# Heavy audio FX services
$fxSvcs = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object { $_.State -eq 'Running' -and $_.Name -match '^(NahimicService|SonicStudio|DolbyDAXAPI|DTSAudioService)$' })
if ($fxSvcs.Count -gt 0) {
    $fxNames = ($fxSvcs | Select-Object -ExpandProperty Name -Unique) -join ', '
    [void]$appChecks.Add((New-Check 'audio_fx' 'Serviços Pesados de Áudio FX' "Ativos: $fxNames" 'warn' 'Baixo' 'Drivers/serviços de efeito de áudio (Nahimic/Dolby/Sonic) costumam elevar latência DPC e CPU do audiodg.exe.' 'Desative aprimoramentos de áudio nas propriedades do dispositivo de som se notar stutters.'))
} else {
    [void]$appChecks.Add((New-Check 'audio_fx' 'Serviços Pesados de Áudio FX' 'Áudio limpo (sem FX pesado)' 'ok' 'Baixo' 'Nenhum serviço pesado de pós-processamento de áudio detectado.' ''))
}

# Multiple overlays / RGB control software running simultaneously
$rgbProcs = @(Get-Process | Where-Object { $_.Name -match '^(iCUE|ArmouryCrate|LGHUB|lghub_agent|RazerSynapse|RazerAppEngine|NZXT CAM|MSI Center|Overwolf|RTSS|Medal|NVIDIA Overlay|GeForceExperience)$' } | Select-Object -ExpandProperty Name -Unique)
if ($rgbProcs.Count -ge 3) {
    [void]$appChecks.Add((New-Check 'overlays_rgb' 'Overlays & Softwares RGB' "$($rgbProcs.Count) simultâneos" 'warn' 'Medio' ("Ativos: " + ($rgbProcs -join ', ') + ". Muitos hooks simultâneos podem aumentar interrupções e stutter.") 'Feche os softwares RGB/overlays que não estiver usando durante jogos competitivos.' 'goto_apps'))
} else {
    $rgbTxt = if ($rgbProcs.Count -gt 0) { $rgbProcs -join ', ' } else { 'Nenhum pesado' }
    [void]$appChecks.Add((New-Check 'overlays_rgb' 'Overlays & Softwares RGB' $rgbTxt 'ok' 'Baixo' 'Sem excesso de overlays/RGB competindo pela CPU.' ''))
}

$discFile = "$env:APPDATA\discord\settings.json"
if (Test-Path $discFile) {
    $dj = Get-Content -LiteralPath $discFile -Raw | ConvertFrom-Json
    if ($dj.enableHardwareAcceleration -eq $false) {
        [void]$appChecks.Add((New-Check 'discord_hw' 'Discord Aceleração HW' 'Desligada (na CPU)' 'warn' 'Medio' 'Com ela desligada e a janela aberta, o Discord usa a CPU dos jogos.' 'Discord -> Avançado -> ligue Aceleração de Hardware (ou minimize para a bandeja ao jogar).'))
    } else {
        [void]$appChecks.Add((New-Check 'discord_hw' 'Discord Aceleração HW' 'Ativada' 'ok' 'Medio' 'Interface renderizada na GPU sem pesar na CPU.' ''))
    }
    if ($dj.audioSubsystem -eq 'experimental') {
        [void]$appChecks.Add((New-Check 'discord_audio' 'Discord Áudio' 'experimental' 'warn' 'Baixo' 'Subsistema experimental pode elevar o uso de CPU do audiodg.exe.' 'Discord -> Voz e Vídeo -> Subsistema de Áudio -> Padrão.'))
    } else {
        [void]$appChecks.Add((New-Check 'discord_audio' 'Discord Áudio' ([string]$dj.audioSubsystem) 'ok' 'Baixo' 'Subsistema estável configurado.' ''))
    }
}

# Dynamic running apps inventory for the "Apps & Limpeza" tab
$excludedProcs = @(
    'System','Idle','Registry','smss','csrss','wininit','winlogon','services','lsass','svchost','dwm',
    'explorer','ctfmon','conhost','sihost','fontdrvhost','taskhostw','RuntimeBroker','SearchHost',
    'SearchIndexer','StartMenuExperienceHost','ShellExperienceHost','TextInputHost',
    'SecurityHealthService','SecurityHealthSystray','MsMpEng','NisSrv','audiodg','WmiPrvSE',
    'spoolsv','dllhost','lsaiso','Memory Compression','SystemSettings','ApplicationFrameHost',
    'UserOOBEBroker','LockApp','backgroundTaskHost','MoUsoCoreWorker','TiWorker','TrustedInstaller',
    'vgc','vgtray','VALORANT','VALORANT-Win64-Shipping','PCPulse','PCPulse_Setup','powershell','pwsh',
    'cmd','OpenConsole','WindowsTerminal','nvcontainer','NVDisplay.Container','RtkAudUService64',
    'dasHost','AggregatorHost','CompPkgSrv','ShellHost','Widgets','smartscreen','unsecapp',
    'WUDFHost','msiexec','sppsvc'
)
$excludedSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($ep in $excludedProcs) { [void]$excludedSet.Add($ep) }

$knownApps = @(
    'steam','steamwebhelper','jetbrains-toolbox','Taskmgr','WidgetBoard','PhoneExperienceHost',
    'CrossDeviceResume','IGCC','TranslucentTB','EpicGamesLauncher','EpicWebHelper','Discord',
    'Overwolf','OverwolfBrowser','OverwolfHelper','OverwolfHelper64','ow-obs','obs64','opera',
    'chrome','msedge','firefox','brave','Spotify','Cloudflare WARP','RiotClientServices',
    'Riot Client','wallpaper64','wallpaper32','iCUE','ArmouryCrate','LGHUB','TRIGGERcmdAgent',
    'Antigravity','Microsoft.CmdPal.UI'
)
$closeList = @(
    'steam','steamwebhelper','jetbrains-toolbox','Taskmgr','WidgetBoard','PhoneExperienceHost',
    'CrossDeviceResume','IGCC','TranslucentTB','EpicGamesLauncher','EpicWebHelper',
    'Microsoft.CmdPal.UI','wallpaper64','wallpaper32','ow-obs'
)
$lowerList = @(
    'Discord','Overwolf','OverwolfBrowser','OverwolfHelper','OverwolfHelper64','opera','chrome',
    'msedge','firefox','brave','Spotify','TRIGGERcmdAgent','Riot Client'
)
$friendlyMap = @{
    'steam'               = 'Steam'
    'steamwebhelper'      = 'Steam Web Helper'
    'jetbrains-toolbox'   = 'JetBrains Toolbox'
    'Taskmgr'             = 'Gerenciador de Tarefas'
    'WidgetBoard'         = 'Widgets do Windows'
    'PhoneExperienceHost' = 'Vincular ao Celular'
    'CrossDeviceResume'   = 'Retomar Dispositivo'
    'IGCC'                = 'Intel Graphics Center'
    'TranslucentTB'       = 'TranslucentTB'
    'EpicGamesLauncher'   = 'Epic Games Launcher'
    'EpicWebHelper'       = 'Epic Web Helper'
    'Discord'             = 'Discord'
    'Overwolf'            = 'Overwolf'
    'OverwolfBrowser'     = 'Overwolf Browser'
    'OverwolfHelper'      = 'Overwolf Helper'
    'OverwolfHelper64'    = 'Overwolf Helper (64-bit)'
    'ow-obs'              = 'Overwolf Gravador (ow-obs)'
    'obs64'               = 'OBS Studio'
    'opera'               = 'Opera Browser'
    'chrome'              = 'Google Chrome'
    'msedge'              = 'Microsoft Edge'
    'firefox'             = 'Mozilla Firefox'
    'brave'               = 'Brave Browser'
    'Spotify'             = 'Spotify'
    'Cloudflare WARP'     = 'Cloudflare WARP'
    'RiotClientServices'  = 'Riot Client Services'
    'Riot Client'         = 'Riot Client'
    'wallpaper64'         = 'Wallpaper Engine (64-bit)'
    'wallpaper32'         = 'Wallpaper Engine (32-bit)'
    'iCUE'                = 'Corsair iCUE'
    'ArmouryCrate'        = 'ASUS Armoury Crate'
    'LGHUB'               = 'Logitech G HUB'
    'TRIGGERcmdAgent'     = 'TRIGGERcmd Agent'
    'Antigravity'         = 'Antigravity'
    'Microsoft.CmdPal.UI' = 'PowerToys Command Palette'
    'msedgewebview2'      = 'WebView2 Runtime'
}

function Get-AppCategory([string]$name) {
    if ($name -match '^(steam|steamwebhelper|EpicGamesLauncher|EpicWebHelper|RiotClientServices|Riot Client)$') { return 'Launcher' }
    if ($name -match '^(opera|chrome|msedge|firefox|brave|msedgewebview2)$') { return 'Navegador' }
    if ($name -match '^(Discord|PhoneExperienceHost|CrossDeviceResume)$') { return 'Comunicação' }
    if ($name -match '^(Overwolf|OverwolfBrowser|OverwolfHelper|OverwolfHelper64|ow-obs|obs64|MedalEncoder|Outplayed|BDcam)$') { return 'Overlay / Gravação' }
    if ($name -match '^(jetbrains-toolbox|PowerToys|Taskmgr|WidgetBoard|IGCC|TranslucentTB|wallpaper|iCUE|ArmouryCrate|LGHUB|TRIGGERcmdAgent|Microsoft\.CmdPal\.UI|Cloudflare WARP|Spotify|Antigravity)') { return 'Utilitário' }
    return 'Outro'
}

$runningApps = New-Object System.Collections.Generic.List[object]
$appGroups = Get-Process | Where-Object { -not $excludedSet.Contains($_.Name) } | Group-Object Name
foreach ($g in $appGroups) {
    $pName = [string]$g.Name
    $ramMb = [math]::Round((($g.Group | Measure-Object WorkingSet64 -Sum).Sum) / 1MB, 0)
    $isKnown = ($knownApps -contains $pName) -or ($pName -like 'PowerToys*')
    if ($ramMb -lt 15 -and -not $isKnown) { continue }
    $cpuSum = 0.0
    foreach ($pr in $g.Group) {
        if ($null -ne $pr.CPU) { $cpuSum += [double]$pr.CPU }
    }
    $cpuSec = [math]::Round($cpuSum, 1)
    $label = if ($friendlyMap.ContainsKey($pName)) { $friendlyMap[$pName] } elseif ($pName -like 'PowerToys*') { $pName -replace '\.', ' ' } else { $pName }
    $suggested = if (($closeList -contains $pName) -or ($pName -like 'PowerToys*')) {
        'close'
    } elseif ($lowerList -contains $pName) {
        'lower'
    } else {
        'keep'
    }
    [void]$runningApps.Add([ordered]@{
        name            = $pName
        label           = $label
        category        = (Get-AppCategory $pName)
        count           = $g.Count
        ramMb           = [int]$ramMb
        cpuSec          = $cpuSec
        suggestedAction = $suggested
    })
}
$runningApps = @($runningApps | Sort-Object { $_.ramMb } -Descending | Select-Object -First 35)

$heavyNames = @('opera','chrome','msedge','steam','steamwebhelper','jetbrains-toolbox','Taskmgr','EpicGamesLauncher','wallpaper64','wallpaper32','iCUE','ArmouryCrate','msedgewebview2')
$runningHeavy = @(Get-Process | Where-Object { ($heavyNames -contains $_.Name) -or ($_.Name -like 'PowerToys*') } |
    Group-Object Name | ForEach-Object {
        $mb = [math]::Round(($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB, 0)
        [PSCustomObject]@{ Name=$_.Name; MB=$mb }
    } | Sort-Object MB -Descending)
if ($runningHeavy.Count -gt 0) {
    $totalHeavyMB = ($runningHeavy | Measure-Object -Property MB -Sum).Sum
    $topList = ($runningHeavy | Select-Object -First 5 | ForEach-Object { "$($_.Name) ($($_.MB) MB)" }) -join ', '
    [void]$appChecks.Add((New-Check 'heavy_apps' 'Apps Pesados Abertos' "$($runningHeavy.Count) grupos · $totalHeavyMB MB" 'warn' 'Medio' "Principais: $topList" 'Abra a aba Apps & Limpeza para escolher exatamente quais fechar ou rebaixar.' 'goto_apps'))
} else {
    [void]$appChecks.Add((New-Check 'heavy_apps' 'Apps Pesados Abertos' 'PC limpo' 'ok' 'Medio' 'Nenhum app extra pesado rodando em segundo plano.' ''))
}

