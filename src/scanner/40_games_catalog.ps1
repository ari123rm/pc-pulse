# ==========================================================
# EXTENDED SUPPORTED GAMES CATALOG (18 MORE = 22 TOTAL)
# Deadlock, Rocket League + Top 16 Popular Games
# ==========================================================
$pcProfileFps = @('ram_xmp','vbs','mon_max_hz','power','pwr_sub','mmcss','pwr_throttle','udp_ports','tcp_rsc','vpn_warp','mouse_acc','recorders','heavy_apps')
$pcProfileMoba = @('ram_xmp','vbs','mon_max_hz','power','mmcss','udp_ports','tcp_rsc','vpn_warp','recorders','heavy_apps')
$pcProfileUeBr = @('ram_xmp','vbs','mon_max_hz','gpu_driver_age','hags','power','pwr_sub','mmcss','pwr_throttle','udp_ports','vpn_warp','recorders','heavy_apps')
$pcProfileAaaGpu = @('ram_xmp','mon_max_hz','gpu_driver_age','hags','gpu_rebar','power','windowed_opt','ssd_trim','recorders','heavy_apps')
$pcProfileSandbox = @('ram_xmp','ram_usage','gpu_driver_age','power','ssd_trim','recorders','heavy_apps')

$docsDir = [Environment]::GetFolderPath('MyDocuments')
$savedGamesDir = Join-Path $env:USERPROFILE 'Saved Games'
$userDataRoot = 'C:\Program Files (x86)\Steam\userdata'

function Find-SteamUserFile([string]$relPattern) {
    if (-not (Test-Path $userDataRoot)) { return $null }
    return (Get-ChildItem -LiteralPath $userDataRoot -Recurse -Filter $relPattern -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
}

function Parse-IniBoolCheck {
    param($checksList, [string]$txt, [string]$key, [string]$id, [string]$name, [bool]$badWhenTrue, [string]$impact, [string]$detail, [string]$fix, [string]$group = 'graphics')
    $v = Get-IniValue $txt $key
    if ($null -eq $v) { return $false }
    $isTrue = ($v -match '^(True|1|on|enabled)$')
    $isBad = if ($badWhenTrue) { $isTrue } else { -not $isTrue }
    $valTxt = if ($isTrue) { 'Ligado' } else { 'Desligado' }
    $st = if ($isBad) { 'warn' } else { 'ok' }
    $fx = if ($isBad) { $fix } else { '' }
    [void]$checksList.Add((New-GameCheck $id $name $valTxt $st $impact $detail $fx '' $group))
    return $true
}

# ---- 5. DEADLOCK (Steam 1422450, Source 2) ----
$dlChecks = New-Object System.Collections.Generic.List[object]
$dlInstalled = $steamAppIds.Contains('1422450')
$dlParsed = $false; $dlSum = ''
if ($dlInstalled) {
    $dlVid = Find-SteamUserFile 'citadel_video.txt'
    if (-not $dlVid -and $steamGamePaths.ContainsKey('1422450')) {
        $cand = Join-Path $steamGamePaths['1422450'] 'game\citadel\cfg\video.txt'
        if (Test-Path $cand) { $dlVid = Get-Item -LiteralPath $cand }
    }
    if ($dlVid) {
        $m = Parse-Source2Video 'dl' $dlVid.FullName $dlChecks $true
        $dlParsed = $m.parsed
        $dlSum = "$($m.res) · $($m.mode)"
    }
}
Register-SupportedGame 'deadlock' 'Deadlock' 'FPS / Competitivo' 'Steam' $dlInstalled 'none' $dlParsed ((@($dlChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileFps $dlChecks $dlSum 'Configurações Source 2 (vídeo, sombras, shaders, partículas, Reflex).'

# ---- 6. ROCKET LEAGUE (Steam 252950 / Epic) ----
$rlChecks = New-Object System.Collections.Generic.List[object]
$rlIni = Join-Path $docsDir 'My Games\Rocket League\TAGame\Config\TASystemSettings.ini'
$rlInstalled = $steamAppIds.Contains('252950') -or $epicNames.Contains('Rocket League')
$rlParsed = $false; $rlSum = ''
if ($rlInstalled -and (Test-Path $rlIni)) {
    $rTxt = Get-Content -LiteralPath $rlIni -Raw -ErrorAction SilentlyContinue
    if ($rTxt) {
        $rlParsed = $true
        $rlSys = Get-IniSection $rTxt 'SystemSettings'
        if ($rlSys -match '(?m)^\s*Fullscreen\s*=\s*(True|False)') {
            $fsOn = ($matches[1] -eq 'True')
            $bw = Get-IniValue $rlSys 'Borderless'
            $mTxt = if ($fsOn) { 'Tela Cheia' } elseif ($bw -eq 'True') { 'Sem Bordas' } else { 'Janela' }
            $st = if ($fsOn) { 'ok' } elseif ($bw -eq 'True') { 'info' } else { 'warn' }
            [void]$rlChecks.Add((New-GameCheck 'rl_mode' 'Modo de Tela' $mTxt $st 'Medio' 'Tela Cheia reduz input lag nos flips e aéreos.' $(if ($st -eq 'warn') { 'Rocket League -> Vídeo -> Modo de Exibição = Tela Cheia.' } else { '' }) '' 'config'))
            $rlSum = $mTxt
        }
        [void](Parse-IniBoolCheck $rlChecks $rlSys 'UseVsync' 'rl_vsync' 'VSync' $true 'Alto' 'VSync gera atraso perceptível de resposta no controle/teclado.' 'Rocket League -> Vídeo -> desmarque Sincronização Vertical.' 'config')
        [void](Parse-IniBoolCheck $rlChecks $rlSys 'DynamicShadows' 'rl_shadows' 'Sombras Dinâmicas' $true 'Medio' 'Sombras dinâmicas pesam em estádios mais detalhados.' 'Desative Sombras Dinâmicas para mais estabilidade.' 'graphics')
        [void](Parse-IniBoolCheck $rlChecks $rlSys 'Bloom' 'rl_bloom' 'Bloom (Brilho)' $true 'Baixo' 'Brilho excessivo atrapalha leitura limpa da bola.' 'Rocket League -> Vídeo -> desmarque Bloom.' 'graphics')
        [void](Parse-IniBoolCheck $rlChecks $rlSys 'MotionBlur' 'rl_motionblur' 'Motion Blur' $true 'Baixo' 'Desfoque prejudica clareza em giros rápidos.' 'Rocket League -> Vídeo -> desmarque Desfoque de Movimento.' 'graphics')
        [void](Parse-IniBoolCheck $rlChecks $rlSys 'AmbientOcclusion' 'rl_ao' 'Oclusão Ambiental' $true 'Medio' 'Custo extra de GPU sem ganho competitivo.' 'Rocket League -> Vídeo -> desmarque Oclusão Ambiental.' 'graphics')
        [void](Parse-IniBoolCheck $rlChecks $rlSys 'DepthOfField' 'rl_dof' 'Profundidade de Campo' $true 'Baixo' 'Desfoca fundo sem necessidade.' 'Rocket League -> Vídeo -> desmarque Profundidade de Campo.' 'graphics')
        [void](Parse-IniBoolCheck $rlChecks $rlSys 'LensFlares' 'rl_flares' 'Lens Flares' $true 'Baixo' 'Reflexos de lente poluem a visão.' 'Rocket League -> Vídeo -> desmarque Brilho de Lente.' 'graphics')
        [void](Parse-IniBoolCheck $rlChecks $rlSys 'bAllowLightShafts' 'rl_lightshafts' 'Raios de Luz' $true 'Baixo' 'Raios de luz adicionam custo extra de GPU.' 'Rocket League -> Vídeo -> desmarque Raios de Luz.' 'graphics')
        if ($rlSys -match '(?m)^\s*ResX\s*=\s*(\d+)' -and $rlSys -match '(?m)^\s*ResY\s*=\s*(\d+)') {
            $rx = ([regex]::Match($rlSys, '(?m)^\s*ResX\s*=\s*(\d+)')).Groups[1].Value
            $ry = ([regex]::Match($rlSys, '(?m)^\s*ResY\s*=\s*(\d+)')).Groups[1].Value
            $rlSum = "${rx}x${ry}" + $(if ($rlSum) { " · $rlSum" } else { '' })
        }
    }
}
Register-SupportedGame 'rocket_league' 'Rocket League' 'MOBA / Esporte' 'Steam / Epic' $rlInstalled 'none' $rlParsed ((@($rlChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileMoba $rlChecks $rlSum 'Lê TASystemSettings.ini (VSync, Tela Cheia, sombras, Bloom, AO, Motion Blur).'

# ---- 7. FORTNITE (Epic / UE5) ----
$fnChecks = New-Object System.Collections.Generic.List[object]
$fnIni = "$env:LOCALAPPDATA\FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini"
$fnInstalled = $epicNames.Contains('Fortnite')
$fnParsed = $false; $fnSum = ''
if ($fnInstalled -and (Test-Path $fnIni)) {
    $fnParsed = Parse-UeGameUserSettings 'fn' $fnIni $fnChecks
    $fTxt = Get-Content -LiteralPath $fnIni -Raw -ErrorAction SilentlyContinue
    if ($fTxt -match 'PreferredRHI=(\w+)') {
        $rhi = $matches[1]
        $fnSum = "RHI: $rhi"
        $st = if ($rhi -match 'dx12|performance') { 'ok' } else { 'info' }
        [void]$fnChecks.Add((New-GameCheck 'fn_rhi' 'API Gráfica' $rhi $st 'Medio' 'Modo Desempenho ou DirectX 12 costumam entregar os melhores 1% lows.' 'Teste Modo Desempenho (ou DX12) nas opções de vídeo do Fortnite.' '' 'config'))
    }
}
Register-SupportedGame 'fortnite' 'Fortnite' 'FPS / Competitivo' 'Epic Games' $fnInstalled 'none' $fnParsed ((@($fnChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileUeBr $fnChecks $fnSum 'Lê GameUserSettings.ini (UE5, VSync, Lumen/Sombras, Efeitos, RHI).'

# ---- 8. APEX LEGENDS (Steam 1172470 / EA) ----
$apChecks = New-Object System.Collections.Generic.List[object]
$apCfg = Join-Path $savedGamesDir 'Respawn\Apex\local\videoconfig.txt'
$apInstalled = $steamAppIds.Contains('1172470') -or (Test-UninstallGame '^Apex Legends')
$apParsed = $false; $apSum = ''
if ($apInstalled -and (Test-Path $apCfg)) {
    $at = Get-Content -LiteralPath $apCfg -Raw -ErrorAction SilentlyContinue
    if ($at) {
        $apParsed = $true
        if ($at -match '"setting\.fullscreen"\s+"(\d)"') {
            $fs = ($matches[1] -eq '1')
            [void]$apChecks.Add((New-GameCheck 'ap_mode' 'Modo de Tela' $(if ($fs) {'Tela Cheia'} else {'Janela/Sem Bordas'}) $(if ($fs) {'ok'} else {'warn'}) 'Medio' 'Tela Cheia reduz input lag no Apex.' $(if (-not $fs) {'Apex -> Vídeo -> Modo de Exibição = Tela Cheia.'} else {''}) '' 'config'))
        }
        if ($at -match '"setting\.mat_vsync_mode"\s+"(\d)"') {
            $vs = ($matches[1] -ne '0')
            [void]$apChecks.Add((New-GameCheck 'ap_vsync' 'VSync' $(if ($vs) {'Ligado'} else {'Desligado'}) $(if ($vs) {'action'} else {'ok'}) 'Alto' 'VSync aumenta latência em tiroteios.' $(if ($vs) {'Apex -> Vídeo -> V-Sync = Desativado.'} else {''}) '' 'config'))
        }
        if ($at -match '"setting\.csm_enabled"\s+"(\d)"') {
            $sh = ($matches[1] -eq '1')
            [void]$apChecks.Add((New-GameCheck 'ap_shadows' 'Sombras do Sol (CSM)' $(if ($sh) {'Ligadas'} else {'Desligadas'}) $(if ($sh) {'warn'} else {'ok'}) 'Medio' 'Sombras dinâmicas pesam em mapas abertos.' $(if ($sh) {'Apex -> Vídeo -> Cobertura de Sombra do Sol = Baixo.'} else {''}) '' 'graphics'))
        }
        if ($at -match '"setting\.ssao_enabled"\s+"(\d)"') {
            $ao = ($matches[1] -eq '1')
            [void]$apChecks.Add((New-GameCheck 'ap_ao' 'Oclusão Ambiental (SSAO)' $(if ($ao) {'Ligada'} else {'Desligada'}) $(if ($ao) {'warn'} else {'ok'}) 'Medio' 'SSAO tem custo considerável de GPU.' $(if ($ao) {'Apex -> Vídeo -> Oclusão Ambiental = Desativado.'} else {''}) '' 'graphics'))
        }
        if ($at -match '"setting\.volumetric_lighting"\s+"(\d)"') {
            $vl = ($matches[1] -eq '1')
            [void]$apChecks.Add((New-GameCheck 'ap_vollight' 'Iluminação Volumétrica' $(if ($vl) {'Ligada'} else {'Desligada'}) $(if ($vl) {'warn'} else {'ok'}) 'Medio' 'Volumetria pesa bastante na GPU.' $(if ($vl) {'Apex -> Vídeo -> Iluminação Volumétrica = Desativado.'} else {''}) '' 'graphics'))
        }
        $apSum = 'videoconfig.txt lido'
    }
}
Register-SupportedGame 'apex' 'Apex Legends' 'FPS / Competitivo' 'Steam / EA' $apInstalled 'none' $apParsed ((@($apChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileFps $apChecks $apSum 'Lê videoconfig.txt (VSync, Tela Cheia, sombras, SSAO, volumetria).'

# ---- 9. OVERWATCH 2 (Steam 2357570 / Battle.net) ----
$owChecks = New-Object System.Collections.Generic.List[object]
$owIni = Join-Path $docsDir 'Overwatch\Settings\Settings_v0.ini'
$owInstalled = $steamAppIds.Contains('2357570') -or (Test-UninstallGame '^Overwatch')
$owParsed = $false; $owSum = ''
if ($owInstalled -and (Test-Path $owIni)) {
    $ot = Get-Content -LiteralPath $owIni -Raw -ErrorAction SilentlyContinue
    if ($ot) {
        $owParsed = $true
        if ($ot -match 'VerticalSyncEnabled\s*=\s*"(\d)"') {
            $vs = ($matches[1] -eq '1')
            [void]$owChecks.Add((New-GameCheck 'ow_vsync' 'VSync' $(if ($vs) {'Ligado'} else {'Desligado'}) $(if ($vs) {'action'} else {'ok'}) 'Alto' 'VSync adiciona latência de mira no OW2.' $(if ($vs) {'OW2 -> Vídeo -> Sincronização Vertical = Desligado.'} else {''}) '' 'config'))
        }
        if ($ot -match 'ReflexMode\s*=\s*"(\d)"' -and $hasNvidia) {
            $rm = $matches[1]
            $lbl = switch ($rm) { '0' {'Desligado'} '1' {'Ligado'} '2' {'Ligado + Boost'} default {"Modo $rm"} }
            [void]$owChecks.Add((New-GameCheck 'ow_reflex' 'NVIDIA Reflex' $lbl $(if ($rm -eq '0') {'warn'} else {'ok'}) 'Medio' 'Reflex reduz latência no OW2.' $(if ($rm -eq '0') {'OW2 -> Vídeo -> NVIDIA Reflex = Ligado (+ Boost).'} else {''}) '' 'config'))
        }
        if ($ot -match 'ShadowDetail\s*=\s*"(\d)"') {
            $sd = [int]$matches[1]
            [void]$owChecks.Add((New-GameCheck 'ow_shadows' 'Detalhes de Sombra' "Nível $sd" $(if ($sd -le 1) {'ok'} else {'warn'}) 'Medio' 'Sombras baixas liberam FPS em teamfights.' $(if ($sd -gt 1) {'OW2 -> Qualidade Gráfica -> Detalhes de Sombra = Baixo.'} else {''}) '' 'graphics'))
        }
        if ($ot -match 'EffectsQuality\s*=\s*"(\d)"') {
            $eq = [int]$matches[1]
            [void]$owChecks.Add((New-GameCheck 'ow_effects' 'Qualidade de Efeitos' "Nível $eq" $(if ($eq -le 1) {'ok'} else {'warn'}) 'Medio' 'Efeitos altos pesam em ultimates.' $(if ($eq -gt 1) {'OW2 -> Qualidade Gráfica -> Efeitos = Baixo.'} else {''}) '' 'graphics'))
        }
        $owSum = 'Settings_v0.ini lido'
    }
}
Register-SupportedGame 'overwatch2' 'Overwatch 2' 'FPS / Competitivo' 'Battle.net / Steam' $owInstalled 'none' $owParsed ((@($owChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileFps $owChecks $owSum 'Lê Settings_v0.ini (VSync, Reflex, sombras, efeitos).'

# ---- 10. GTA V (Steam 271590 / Enhanced 3240220 / Epic / Rockstar) ----
$gtaChecks = New-Object System.Collections.Generic.List[object]
$gtaXml = Join-Path $docsDir 'Rockstar Games\GTA V\settings.xml'
$gtaInstalled = $steamAppIds.Contains('271590') -or $steamAppIds.Contains('3240220') -or $epicNames.Contains('Grand Theft Auto V') -or (Test-UninstallGame '^Grand Theft Auto V')
$gtaParsed = $false; $gtaSum = ''
if ($gtaInstalled -and (Test-Path $gtaXml)) {
    try {
        [xml]$gx = Get-Content -LiteralPath $gtaXml -Raw -ErrorAction SilentlyContinue
        if ($gx -and $gx.Settings) {
            $gtaParsed = $true
            $vs = $gx.Settings.video.VSync.value
            if ($null -ne $vs) {
                [void]$gtaChecks.Add((New-GameCheck 'gta_vsync' 'VSync' $(if ($vs -eq '0') {'Desligado'} else {'Ligado'}) $(if ($vs -eq '0') {'ok'} else {'warn'}) 'Medio' 'VSync pode limitar o FPS a 60 Hz/metade do monitor.' $(if ($vs -ne '0') {'GTA V -> Gráficos -> VSync = Desligado.'} else {''}) '' 'config'))
            }
            $gs = $gx.Settings.graphics.GrassQuality.value
            if ($null -ne $gs) {
                $gi = [int]$gs
                [void]$gtaChecks.Add((New-GameCheck 'gta_grass' 'Qualidade da Grama' "Nível $gi" $(if ($gi -le 1) {'ok'} else {'warn'}) 'Alto' 'Grama no Alto/Muito Alto é o ajuste mais pesado do GTA V.' $(if ($gi -gt 1) {'GTA V -> Gráficos -> Grama = Normal ou Alto.'} else {''}) '' 'graphics'))
            }
            $sh = $gx.Settings.graphics.ShadowQuality.value
            if ($null -ne $sh) {
                $si = [int]$sh
                [void]$gtaChecks.Add((New-GameCheck 'gta_shadows' 'Sombras' "Nível $si" $(if ($si -le 2) {'ok'} else {'warn'}) 'Medio' 'Sombras muito altas pesam bastante na GPU.' $(if ($si -gt 2) {'GTA V -> Gráficos -> Sombras = Normal/Alto.'} else {''}) '' 'graphics'))
            }
            $msaa = $gx.Settings.graphics.MSAA.value
            if ($null -ne $msaa) {
                $mi = [int]$msaa
                [void]$gtaChecks.Add((New-GameCheck 'gta_msaa' 'MSAA' $(if ($mi -eq 0) {'Desligado'} else {"${mi}x"}) $(if ($mi -le 2) {'ok'} else {'warn'}) 'Alto' 'MSAA 4x/8x derruba FPS drasticamente no GTA V.' $(if ($mi -gt 2) {'Desligue MSAA ou use FXAA/2x.'} else {''}) '' 'graphics'))
            }
            $gtaSum = 'settings.xml lido'
        }
    } catch {}
}
Register-SupportedGame 'gtav' 'GTA V / FiveM' 'RPG / Mundo Aberto' 'Steam / Epic / R*' $gtaInstalled 'none' $gtaParsed ((@($gtaChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileAaaGpu $gtaChecks $gtaSum 'Lê settings.xml (VSync, Grama, Sombras, MSAA).'

# ---- 11. CALL OF DUTY: WARZONE ----
$wzChecks = New-Object System.Collections.Generic.List[object]
$codPlayers = Join-Path $docsDir 'Call of Duty\players'
$wzInstalled = $steamAppIds.Contains('1938090') -or (Test-UninstallGame '^Call of Duty')
$wzParsed = $false; $wzSum = ''
if ($wzInstalled -and (Test-Path $codPlayers)) {
    $cst = Get-ChildItem -LiteralPath $codPlayers -Filter 'options.*.cst' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($cst) {
        $wt = Get-Content -LiteralPath $cst.FullName -Raw -ErrorAction SilentlyContinue
        if ($wt) {
            $wzParsed = $true
            if ($wt -match 'VSyncMenu:\d\.\d\s*=\s*"([^"]+)"') {
                $vs = ($matches[1] -eq 'true')
                [void]$wzChecks.Add((New-GameCheck 'wz_vsync' 'VSync' $(if ($vs) {'Ligado'} else {'Desligado'}) $(if ($vs) {'action'} else {'ok'}) 'Alto' 'VSync adiciona atraso em gunfights.' $(if ($vs) {'Warzone -> Gráficos -> Exibição -> V-Sync = Desligado.'} else {''}) '' 'config'))
            }
            if ($wt -match 'NvidiaReflex:\d\.\d\s*=\s*"([^"]+)"' -and $hasNvidia) {
                $rv = $matches[1]
                [void]$wzChecks.Add((New-GameCheck 'wz_reflex' 'NVIDIA Reflex' $rv $(if ($rv -match 'Off|Disabled') {'warn'} else {'ok'}) 'Medio' 'Reflex reduz latência no Warzone.' $(if ($rv -match 'Off|Disabled') {'Warzone -> Gráficos -> NVIDIA Reflex = Ligado (+ Boost).'} else {''}) '' 'config'))
            }
            if ($wt -match 'RendererWorkerCount:\d\.\d\s*=\s*"(\d+)"') {
                $wc = [int]$matches[1]
                $ideal = [math]::Max(2, [math]::Min(12, $cores))
                [void]$wzChecks.Add((New-GameCheck 'wz_workers' 'RendererWorkerCount' "$wc threads" $(if ([math]::Abs($wc - $ideal) -le 2) {'ok'} else {'warn'}) 'Medio' "Ideal aproximado para seu CPU (${cores}C): $ideal." $(if ([math]::Abs($wc - $ideal) -gt 2) {"Ajuste RendererWorkerCount para $ideal no arquivo .cst."} else {''}) '' 'config'))
            }
            $wzSum = 'options.cst lido'
        }
    }
}
Register-SupportedGame 'warzone' 'Call of Duty: Warzone' 'FPS / Competitivo' 'Steam / Battle.net' $wzInstalled 'none' $wzParsed $false $pcProfileFps $wzChecks $wzSum 'Lê options.*.cst (VSync, Reflex, RendererWorkerCount).'

# ---- 12. PUBG: BATTLEGROUNDS (Steam 578080, UE4) ----
$pubgChecks = New-Object System.Collections.Generic.List[object]
$pubgIni = "$env:LOCALAPPDATA\TslGame\Saved\Config\WindowsNoEditor\GameUserSettings.ini"
$pubgInstalled = $steamAppIds.Contains('578080') -or $epicNames.Contains('PUBG')
$pubgParsed = $false
if ($pubgInstalled -and (Test-Path $pubgIni)) {
    $pubgParsed = Parse-UeGameUserSettings 'pubg' $pubgIni $pubgChecks
}
Register-SupportedGame 'pubg' 'PUBG: Battlegrounds' 'FPS / Competitivo' 'Steam' $pubgInstalled 'none' $pubgParsed ((@($pubgChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileUeBr $pubgChecks $(if ($pubgParsed) {'GameUserSettings.ini lido'} else {''}) 'Lê GameUserSettings.ini (VSync, sombras, folhagem, efeitos, pós-proc).'

# ---- 13. RAINBOW SIX SIEGE (Steam 359550 / Ubisoft) ----
$r6Checks = New-Object System.Collections.Generic.List[object]
$r6Root = Join-Path $docsDir 'My Games\Rainbow Six - Siege'
$r6Installed = $steamAppIds.Contains('359550') -or (Test-UninstallGame 'Rainbow Six.*Siege')
$r6Parsed = $false
if ($r6Installed -and (Test-Path $r6Root)) {
    $r6Ini = Get-ChildItem -LiteralPath $r6Root -Recurse -Filter 'GameSettings.ini' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($r6Ini) {
        $rt = Get-Content -LiteralPath $r6Ini.FullName -Raw -ErrorAction SilentlyContinue
        if ($rt) {
            $r6Parsed = $true
            if ($rt -match '(?m)^\s*VSync\s*=\s*(\d)') {
                $vs = ($matches[1] -ne '0')
                [void]$r6Checks.Add((New-GameCheck 'r6_vsync' 'VSync' $(if ($vs) {'Ligado'} else {'Desligado'}) $(if ($vs) {'action'} else {'ok'}) 'Alto' 'VSync gera atraso de mira no Siege.' $(if ($vs) {'R6 -> Exibição -> V-Sync = Desligado.'} else {''}) '' 'config'))
            }
            if ($rt -match '(?m)^\s*Shadow\s*=\s*(\d)') {
                $sh = [int]$matches[1]
                [void]$r6Checks.Add((New-GameCheck 'r6_shadows' 'Sombras' "Nível $sh" $(if ($sh -le 1) {'ok'} else {'warn'}) 'Medio' 'Médio/Baixo já entrega sombras competitivas com mais FPS.' $(if ($sh -gt 1) {'R6 -> Gráficos -> Qualidade das Sombras = Médio.'} else {''}) '' 'graphics'))
            }
            if ($rt -match '(?m)^\s*AmbientOcclusion\s*=\s*(\d)') {
                $ao = ($matches[1] -ne '0')
                [void]$r6Checks.Add((New-GameCheck 'r6_ao' 'Oclusão Ambiental' $(if ($ao) {'Ligada'} else {'Desligada'}) $(if ($ao) {'warn'} else {'ok'}) 'Medio' 'AO pesa na GPU sem ganho competitivo.' $(if ($ao) {'R6 -> Gráficos -> Oclusão Ambiental = Desativado.'} else {''}) '' 'graphics'))
            }
        }
    }
}
Register-SupportedGame 'r6' 'Rainbow Six Siege' 'FPS / Competitivo' 'Ubisoft / Steam' $r6Installed 'none' $r6Parsed ((@($r6Checks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileFps $r6Checks $(if ($r6Parsed) {'GameSettings.ini lido'} else {''}) 'Lê GameSettings.ini (VSync, sombras, oclusão ambiental).'

# ---- 14. DOTA 2 (Steam 570, Source 2) ----
$dotaChecks = New-Object System.Collections.Generic.List[object]
$dotaInstalled = $steamAppIds.Contains('570')
$dotaParsed = $false; $dotaSum = ''
if ($steamGamePaths.ContainsKey('570')) {
    $dVid = Join-Path $steamGamePaths['570'] 'game\dota\cfg\video.txt'
    if (Test-Path $dVid) {
        $m = Parse-Source2Video 'dota' $dVid $dotaChecks $false
        $dotaParsed = $m.parsed
        $dotaSum = "$($m.res) · $($m.mode)"
    }
}
Register-SupportedGame 'dota2' 'Dota 2' 'MOBA / Esporte' 'Steam' $dotaInstalled 'none' $dotaParsed ((@($dotaChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileMoba $dotaChecks $dotaSum 'Configurações Source 2 (VSync, modo tela, sombras, shaders).'

# ---- 15. MARVEL RIVALS (Steam 2767030, UE5) ----
$mrChecks = New-Object System.Collections.Generic.List[object]
$mrIni = "$env:LOCALAPPDATA\Marvel\Saved\Config\Windows\GameUserSettings.ini"
$mrInstalled = $steamAppIds.Contains('2767030') -or $epicNames.Contains('Marvel Rivals')
$mrParsed = $false
if ($mrInstalled -and (Test-Path $mrIni)) {
    $mrParsed = Parse-UeGameUserSettings 'mr' $mrIni $mrChecks
}
Register-SupportedGame 'marvel_rivals' 'Marvel Rivals' 'FPS / Competitivo' 'Steam / Epic' $mrInstalled 'none' $mrParsed ((@($mrChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileUeBr $mrChecks $(if ($mrParsed) {'GameUserSettings.ini lido'} else {''}) 'Lê GameUserSettings.ini (UE5, VSync, Lumen/Sombras, Efeitos).'

# ---- 16. GENSHIN IMPACT ----
$giChecks = New-Object System.Collections.Generic.List[object]
$giInstalled = (Test-Path -LiteralPath 'C:\Program Files\Genshin Impact\Genshin Impact game\GenshinImpact.exe') -or $epicNames.Contains('Genshin Impact') -or (Test-UninstallGame '^Genshin Impact')
Register-SupportedGame 'genshin' 'Genshin Impact' 'RPG / Mundo Aberto' 'HoYoPlay / Epic' $giInstalled 'none' $false $false $pcProfileAaaGpu $giChecks '' 'Configurações ficam no registro criptografado; monitoramos o perfil de PC ideal.'

# ---- 17. ROBLOX ----
$rbxChecks = New-Object System.Collections.Generic.List[object]
$rbxXml = "$env:LOCALAPPDATA\Roblox\GlobalBasicSettings_13.xml"
$rbxInstalled = (Test-UninstallGame '^Roblox Player') -and (@(Get-ChildItem "$env:LOCALAPPDATA\Roblox\Versions" -Recurse -Filter 'RobloxPlayerBeta.exe' -ErrorAction SilentlyContinue).Count -gt 0)
$rbxParsed = $false
if ($rbxInstalled -and (Test-Path $rbxXml)) {
    try {
        [xml]$rx = Get-Content -LiteralPath $rbxXml -Raw -ErrorAction SilentlyContinue
        $gLevel = ($rx.SelectNodes("//*[@name='SavedQualityLevel']") | Select-Object -First 1).InnerText
        if ($null -ne $gLevel) {
            $rbxParsed = $true
            $gl = [int]$gLevel
            $glTxt = if ($gl -eq 0) { 'Automático' } else { "Nível $gl/10" }
            $st = if ($gl -le 7) { 'ok' } else { 'info' }
            [void]$rbxChecks.Add((New-GameCheck 'rbx_gfx' 'Qualidade Gráfica' $glTxt $st 'Medio' 'Níveis 8-10 podem pesar em experiências pesadas.' $(if ($gl -gt 7) {'Se houver queda de FPS, reduza para 5-7.'} else {''}) '' 'graphics'))
        }
        $fs = ($rx.SelectNodes("//*[@name='Fullscreen']") | Select-Object -First 1).InnerText
        if ($null -ne $fs) {
            $rbxParsed = $true
            [void]$rbxChecks.Add((New-GameCheck 'rbx_mode' 'Tela Cheia' $(if ($fs -eq 'true') {'Ligada'} else {'Janela'}) $(if ($fs -eq 'true') {'ok'} else {'info'}) 'Baixo' 'Tela cheia ajuda a manter foco e fluidez.' '' '' 'config'))
        }
    } catch {}
}
Register-SupportedGame 'roblox' 'Roblox' 'RPG / Mundo Aberto' 'Roblox Client' $rbxInstalled 'none' $rbxParsed ((@($rbxChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileSandbox $rbxChecks $(if ($rbxParsed) {'GlobalBasicSettings lido'} else {''}) 'Lê nível gráfico e modo de tela do Roblox.'

# ---- 18. EA SPORTS FC 26 / 25 / 24 ----
$fcChecks = New-Object System.Collections.Generic.List[object]
$fcInstalled = $steamAppIds.Contains('3405690') -or $steamAppIds.Contains('2669320') -or $steamAppIds.Contains('2195250') -or (Test-UninstallGame 'EA SPORTS FC|FC 2[456]')
$fcIni = $null
if ($fcInstalled) {
    $fcIni = @(
        (Join-Path $docsDir 'FC 26\fcsetup.ini'),
        (Join-Path $docsDir 'FC 25\fcsetup.ini'),
        (Join-Path $docsDir 'FC 24\fcsetup.ini')
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
$fcParsed = $false
if ($fcInstalled -and $fcIni) {
    $ft = Get-Content -LiteralPath $fcIni -Raw -ErrorAction SilentlyContinue
    if ($ft) {
        $fcParsed = $true
        if ($ft -match 'WAITFORVSYNC\s*=\s*(\d)') {
            $vs = ($matches[1] -eq '1')
            [void]$fcChecks.Add((New-GameCheck 'fc_vsync' 'VSync' $(if ($vs) {'Ligado'} else {'Desligado'}) $(if ($vs) {'warn'} else {'ok'}) 'Alto' 'VSync pode causar travadinhas em cutscenes e input lag.' $(if ($vs) {'FC -> Vídeo -> Sincronização Vertical = Desligado.'} else {''}) '' 'config'))
        }
        if ($ft -match 'WINDOWMODE\s*=\s*(\d)') {
            $wm = $matches[1]
            $lbl = switch ($wm) { '0' {'Janela'} '1' {'Tela Cheia'} '2' {'Sem Bordas'} default {"Modo $wm"} }
            [void]$fcChecks.Add((New-GameCheck 'fc_mode' 'Modo de Tela' $lbl $(if ($wm -eq '1') {'ok'} else {'info'}) 'Medio' 'Tela Cheia costuma reduzir micro-stutters.' '' '' 'config'))
        }
    }
}
Register-SupportedGame 'eafc' 'EA SPORTS FC 26/25/24' 'MOBA / Esporte' 'EA App / Steam' $fcInstalled 'none' $fcParsed $false $pcProfileMoba $fcChecks $(if ($fcParsed) {'fcsetup.ini lido'} else {''}) 'Lê fcsetup.ini (VSync, modo de tela).'

# ---- 19. RUST (Steam 252490) ----
$rustChecks = New-Object System.Collections.Generic.List[object]
$rustInstalled = $steamAppIds.Contains('252490')
$rustParsed = $false
if ($steamGamePaths.ContainsKey('252490')) {
    $rCfg = Join-Path $steamGamePaths['252490'] 'cfg\client.cfg'
    if (Test-Path $rCfg) {
        $rt = Get-Content -LiteralPath $rCfg -Raw -ErrorAction SilentlyContinue
        if ($rt) {
            $rustParsed = $true
            if ($rt -match 'graphics\.shadowmode\s+"?(\d+)"?') {
                $sm = [int]$matches[1]
                [void]$rustChecks.Add((New-GameCheck 'rust_shadows' 'Sombras' "Modo $sm" $(if ($sm -le 1) {'ok'} else {'warn'}) 'Medio' 'Sombras baixas ajudam muito no FPS em bases grandes.' $(if ($sm -gt 1) {'Rust -> Graphics -> Shadow Quality = Baixo/0.'} else {''}) '' 'graphics'))
            }
            if ($rt -match 'gc\.buffer\s+"?(\d+)"?') {
                $gc = [int]$matches[1]
                $st = if ($gc -ge 2048) { 'ok' } else { 'warn' }
                [void]$rustChecks.Add((New-GameCheck 'rust_gc' 'GC Buffer (RAM)' "$gc MB" $st 'Alto' 'Buffer GC alto (2048-4096) evita travadas de coleta de lixo.' $(if ($st -eq 'warn') {'No console do Rust: gc.buffer 2048 (ou 4096 se tiver 32GB RAM).'} else {''}) '' 'config'))
            }
        }
    }
}
Register-SupportedGame 'rust' 'Rust' 'RPG / Mundo Aberto' 'Steam' $rustInstalled 'none' $rustParsed ((@($rustChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileSandbox $rustChecks $(if ($rustParsed) {'client.cfg lido'} else {''}) 'Lê client.cfg (Sombras, gc.buffer contra stutters).'

# ---- 20. PATH OF EXILE 1/2 (Steam 2694490 / 238960) ----
$poeChecks = New-Object System.Collections.Generic.List[object]
$poeInstalled = $steamAppIds.Contains('2694490') -or $steamAppIds.Contains('238960') -or (Test-UninstallGame '^Path of Exile')
$poeIni = $null
if ($poeInstalled) {
    $poeIni = @(
        (Join-Path $docsDir 'My Games\Path of Exile 2\poe2_production_Config.ini'),
        (Join-Path $docsDir 'My Games\Path of Exile\production_Config.ini')
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
$poeParsed = $false
if ($poeInstalled -and $poeIni) {
    $pt = Get-Content -LiteralPath $poeIni -Raw -ErrorAction SilentlyContinue
    if ($pt) {
        $poeParsed = $true
        [void](Parse-IniBoolCheck $poeChecks $pt 'vsync' 'poe_vsync' 'VSync' $true 'Medio' 'Desativar VSync reduz input lag em mapas cheios.' 'PoE -> Gráficos -> VSync = Desligado.' 'config')
        if ($pt -match 'renderer_type\s*=\s*(\w+)') {
            $ren = $matches[1]
            [void]$poeChecks.Add((New-GameCheck 'poe_renderer' 'Renderizador' $ren $(if ($ren -match 'Vulkan|DirectX12') {'ok'} else {'warn'}) 'Medio' 'Vulkan ou DirectX12 seguram melhor o FPS em mapas densos.' $(if ($ren -notmatch 'Vulkan|DirectX12') {'Teste DirectX12 ou Vulkan nas opções gráficas.'} else {''}) '' 'config'))
        }
        if ($pt -match 'shadows_type\s*=\s*(\w+)') {
            $sh = $matches[1]
            [void]$poeChecks.Add((New-GameCheck 'poe_shadows' 'Sombras' $sh $(if ($sh -match 'Low|NoShadows') {'ok'} else {'warn'}) 'Medio' 'Sombras altas + GI derrubam FPS em lutas.' $(if ($sh -notmatch 'Low|NoShadows') {'Use Sombras = Baixo.'} else {''}) '' 'graphics'))
        }
    }
}
Register-SupportedGame 'poe' 'Path of Exile 1/2' 'RPG / Mundo Aberto' 'Steam / Standalone' $poeInstalled 'none' $poeParsed ((@($poeChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileAaaGpu $poeChecks $(if ($poeParsed) {'production_Config.ini lido'} else {''}) 'Lê VSync, renderizador (DX12/Vulkan) e sombras.'

# ---- 21. ELDEN RING (Steam 1245620) ----
$erChecks = New-Object System.Collections.Generic.List[object]
$erXml = "$env:APPDATA\EldenRing\GraphicsConfig.xml"
$erInstalled = $steamAppIds.Contains('1245620')
$erParsed = $false
if ($erInstalled -and (Test-Path $erXml)) {
    try {
        [xml]$ex = Get-Content -LiteralPath $erXml -Raw -ErrorAction SilentlyContinue
        $rt = $ex.config.RayTracingQuality
        if ($null -ne $rt) {
            $erParsed = $true
            $rtOn = ($rt -ne 'DISABLE')
            [void]$erChecks.Add((New-GameCheck 'er_rt' 'Ray Tracing' $(if ($rtOn) {$rt} else {'Desligado'}) $(if ($rtOn) {'warn'} else {'ok'}) 'Alto' 'Ray Tracing derruba muito o FPS no Elden Ring.' $(if ($rtOn) {'Elden Ring -> Sistema -> Gráficos -> Ray Tracing = Desligado.'} else {''}) '' 'graphics'))
        }
    } catch {}
}
Register-SupportedGame 'elden_ring' 'Elden Ring' 'RPG / Mundo Aberto' 'Steam' $erInstalled 'none' $erParsed ((@($erChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileAaaGpu $erChecks $(if ($erParsed) {'GraphicsConfig.xml lido'} else {''}) 'Lê GraphicsConfig.xml (Ray Tracing).'

# ---- 22. CYBERPUNK 2077 (Steam 1091500 / GOG / Epic) ----
$cpChecks = New-Object System.Collections.Generic.List[object]
$cpJson = "$env:LOCALAPPDATA\CD Projekt Red\Cyberpunk 2077\UserSettings.json"
$cpInstalled = $steamAppIds.Contains('1091500') -or $epicNames.Contains('Cyberpunk 2077') -or (Test-UninstallGame '^Cyberpunk 2077')
$cpParsed = $false
if ($cpInstalled -and (Test-Path $cpJson)) {
    $ct = Get-Content -LiteralPath $cpJson -Raw -ErrorAction SilentlyContinue
    if ($ct) {
        $cpParsed = $true
        if ($ct -match '"name"\s*:\s*"VSync"[^}]*"value"\s*:\s*"([^"]+)"') {
            $vsVal = $matches[1]
            $vsOff = ($vsVal -match 'Off$')
            [void]$cpChecks.Add((New-GameCheck 'cp_vsync' 'VSync' $(if ($vsOff) {'Desligado'} else {$vsVal}) $(if ($vsOff) {'ok'} else {'warn'}) 'Medio' 'VSync adiciona input lag em Cyberpunk 2077.' $(if (-not $vsOff) {'Cyberpunk -> Vídeo -> VSync = Desligado.'} else {''}) '' 'config'))
        }
        if ($ct -match '"name"\s*:\s*"DLSS"[^}]*"value"\s*:\s*"([^"]+)"') {
            $dlssVal = $matches[1]
            [void]$cpChecks.Add((New-GameCheck 'cp_dlss' 'Upscaling DLSS' $dlssVal 'info' 'Baixo' 'DLSS ajuda a manter FPS alto em resoluções pesadas ou com Ray Tracing.' '' '' 'graphics'))
        }
        if ($ct -match '"name"\s*:\s*"RayTracing"[^}]*"value"\s*:\s*(true|false)') {
            $rtOn = ($matches[1] -eq 'true')
            [void]$cpChecks.Add((New-GameCheck 'cp_rt' 'Ray Tracing' $(if ($rtOn) {'Ligado'} else {'Desligado'}) $(if ($rtOn) {'info'} else {'ok'}) 'Alto' 'Ray Tracing pesa muito; use com DLSS/FSR se quiser ligar.' '' '' 'graphics'))
        }
        if ($ct -match '"name"\s*:\s*"MotionBlur"[^}]*"value"\s*:\s*"([^"]+)"') {
            $mb = $matches[1]
            [void]$cpChecks.Add((New-GameCheck 'cp_mb' 'Motion Blur' $mb $(if ($mb -eq 'Off') {'ok'} else {'info'}) 'Baixo' 'Desligar melhora nitidez em movimento.' '' '' 'graphics'))
        }
    }
}
Register-SupportedGame 'cyberpunk' 'Cyberpunk 2077' 'RPG / Mundo Aberto' 'Steam / GOG / Epic' $cpInstalled 'none' $cpParsed ((@($cpChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) $pcProfileAaaGpu $cpChecks $(if ($cpParsed) {'UserSettings.json lido'} else {''}) 'Lê UserSettings.json (Ray Tracing, Motion Blur).'

$detectedGames = @($detectedMap.Values | Sort-Object { $_.name } | Select-Object -First 25)
$instNamesTrace = @($catalogEntries | Where-Object { $_.installed } | ForEach-Object { $_.name }) -join ', '
Add-Trace 'GAMES' "SteamDirs=$($steamDirs.Count) SteamApps=$($steamAppIds.Count) EpicApps=$($epicNames.Count) UninstallEntries=$($uninstallEntries.Count) Installed=[$instNamesTrace]"
Mark-Phase '7_GAMES_CATALOG'
