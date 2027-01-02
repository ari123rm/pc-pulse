# ==========================================================
# GAMES DISCOVERY & CORE 4 GAMES (DEEP CONFIG + GRAPHICS)
# ==========================================================
if ($categories -notcontains ($categories | Where-Object { $_.id -eq 'apps_bg' })) {
    [void]$categories.Add([ordered]@{ id='apps_bg'; title='Apps em 2º Plano'; icon='gamepad'; checks=$appChecks })
}
Add-Trace 'APPS' "Procs=$($allProcSnap.Count) OverwolfMB=$owMb SteamMB=$steamMb BrowserMB=$brMb SpotifyMB=$spMb RGBMB=$rgbMb WE=$weRunning CloudSync='$($csNames -join ',')' HeavyGroups=$($runningHeavy.Count)"
Mark-Phase '6_APPS_COMMS'

$catalogEntries = New-Object System.Collections.Generic.List[object]
$gameProfiles = @{}

function Register-SupportedGame {
    param(
        [string]$id,
        [string]$name,
        [string]$genre,
        [string]$platform,
        [bool]$installed,
        [string]$fpsSupport = 'none',
        [bool]$hasConfig = $false,
        [bool]$hasGraphics = $false,
        [string[]]$pcIds,
        $checksList,
        [string]$configSummary = '',
        [string]$installNote = ''
    )
    $meta = [ordered]@{
        id            = $id
        name          = $name
        genre         = $genre
        platform      = $platform
        installed     = [bool]$installed
        fpsSupport    = $fpsSupport
        hasConfig     = [bool]$hasConfig
        hasGraphics   = [bool]$hasGraphics
        configSummary = $configSummary
        installNote   = $installNote
    }
    [void]$catalogEntries.Add($meta)
    $gameProfiles[$id] = @{
        meta   = $meta
        pcIds  = $pcIds
        checks = $checksList
    }
}

# ---- Discover Steam, Epic, Riot libraries ----
$steamDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($cand in @('C:\Program Files (x86)\Steam\steamapps','C:\Program Files\Steam\steamapps')) {
    if (Test-Path $cand) { [void]$steamDirs.Add($cand) }
}
$vdfPath = 'C:\Program Files (x86)\Steam\steamapps\libraryfolders.vdf'
if (Test-Path $vdfPath) {
    $vdfTxt = Get-Content -LiteralPath $vdfPath -Raw -ErrorAction SilentlyContinue
    foreach ($m in [regex]::Matches($vdfTxt, '"path"\s+"([^"]+)"')) {
        $lib = ($m.Groups[1].Value -replace '\\\\', '\') + '\steamapps'
        if (Test-Path $lib) { [void]$steamDirs.Add($lib) }
    }
}
foreach ($fv in $fixedVols) {
    $lib = "$($fv.DriveLetter):\SteamLibrary\steamapps"
    if (Test-Path $lib) { [void]$steamDirs.Add($lib) }
}

$steamAppIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$steamGamePaths = @{}
$detectedMap = @{}
function Add-DetectedGame([string]$name, [string]$platform) {
    $clean = ([string]$name).Trim()
    if (-not $clean) { return }
    if ($clean -match 'Steamworks Common Redistributables|Proton |Steam Linux Runtime') { return }
    $key = "$platform|$($clean.ToLowerInvariant())"
    if (-not $detectedMap.ContainsKey($key)) {
        $detectedMap[$key] = [ordered]@{ name = $clean; platform = $platform }
    }
}

foreach ($sd in $steamDirs) {
    foreach ($acf in (Get-ChildItem $sd -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue)) {
        $acfTxt = Get-Content -LiteralPath $acf.FullName -Raw -ErrorAction SilentlyContinue
        $aid = ''
        $gname = ''
        $idir = ''
        $stateFlags = 0
        if ($acfTxt -match '"appid"\s+"(\d+)"') { $aid = $matches[1] }
        if ($acfTxt -match '"name"\s+"([^"]+)"') { $gname = $matches[1] }
        if ($acfTxt -match '"StateFlags"\s+"(\d+)"') { $stateFlags = [int]$matches[1] }
        if ($acfTxt -match '"installdir"\s+"([^"]+)"') { $idir = Join-Path $sd ("common\" + $matches[1]) }
        $isFullyInstalled = (($stateFlags -band 4) -ne 0) -and $idir -and (Test-Path -LiteralPath $idir)
        if ($isFullyInstalled) {
            if ($aid) { [void]$steamAppIds.Add($aid) }
            if ($gname) { Add-DetectedGame $gname 'Steam' }
            if ($aid -and $idir) { $steamGamePaths[$aid] = $idir }
        }
    }
}

$epicNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$epicDir = 'C:\ProgramData\Epic\EpicGamesLauncher\Data\Manifests'
if (Test-Path $epicDir) {
    foreach ($item in (Get-ChildItem $epicDir -Filter '*.item' -ErrorAction SilentlyContinue)) {
        try {
            $ej = Get-Content -LiteralPath $item.FullName -Raw | ConvertFrom-Json
            if ($ej.DisplayName -and $ej.InstallLocation -and (Test-Path -LiteralPath $ej.InstallLocation)) {
                $exeOk = (-not $ej.LaunchExecutable) -or (Test-Path -LiteralPath (Join-Path $ej.InstallLocation $ej.LaunchExecutable))
                if ($exeOk) {
                    $dn = [string]$ej.DisplayName
                    [void]$epicNames.Add($dn)
                    Add-DetectedGame $dn 'Epic Games'
                }
            }
        } catch {}
    }
}

# Scan Windows Uninstall Registry once for reliable install verification
$uninstallEntries = New-Object System.Collections.Generic.List[object]
foreach ($up in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
    try {
        foreach ($ent in (Get-ItemProperty -Path $up -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName })) {
            [void]$uninstallEntries.Add([PSCustomObject]@{
                DisplayName     = [string]$ent.DisplayName
                InstallLocation = [string]$ent.InstallLocation
                DisplayIcon     = [string]$ent.DisplayIcon
            })
        }
    } catch {}
}

function Test-UninstallGame {
    param([string]$pattern, [string]$excludePattern = '')
    foreach ($u in $uninstallEntries) {
        if ($u.DisplayName -notmatch $pattern) { continue }
        if ($excludePattern -and $u.DisplayName -match $excludePattern) { continue }
        if ($u.InstallLocation) {
            if (Test-Path -LiteralPath $u.InstallLocation) { return $true }
            continue
        }
        if ($u.DisplayIcon) {
            $iconExe = ($u.DisplayIcon -replace ',\-?\d+$', '').Trim().Trim('"')
            if ($iconExe -match '\.exe$') {
                if (Test-Path -LiteralPath $iconExe) { return $true }
                continue
            }
        }
        return $true
    }
    return $false
}

function Get-UninstallInstallLoc {
    param([string]$pattern, [string]$excludePattern = '')
    foreach ($u in $uninstallEntries) {
        if ($u.DisplayName -notmatch $pattern) { continue }
        if ($excludePattern -and $u.DisplayName -match $excludePattern) { continue }
        if ($u.InstallLocation -and (Test-Path -LiteralPath $u.InstallLocation)) {
            return $u.InstallLocation
        }
    }
    return ''
}

# Riot Client associated installations
$riotValDir = ''
$riotLolDir = ''
$rciPath = 'C:\ProgramData\Riot Games\RiotClientInstalls.json'
if (Test-Path -LiteralPath $rciPath) {
    try {
        $rci = Get-Content -LiteralPath $rciPath -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json -ErrorAction SilentlyContinue
        if ($rci -and $rci.associated_client) {
            foreach ($prop in $rci.associated_client.PSObject.Properties) {
                $rp = ($prop.Name -replace '/', '\').TrimEnd('\')
                if ($rp -match 'VALORANT' -and (Test-Path -LiteralPath $rp)) { $riotValDir = $rp }
                if ($rp -match 'League of Legends' -and (Test-Path -LiteralPath $rp)) { $riotLolDir = $rp }
            }
        }
    } catch {}
}

# Reusable parsers for Unreal / Source 2 configs
function Get-IniSection([string]$txt, [string]$sectionName) {
    if (-not $txt) { return '' }
    $esc = [regex]::Escape($sectionName)
    $m = [regex]::Match($txt, "(?ms)^\s*\[$esc\]\s*\r?\n(.*?)(?=^\s*\[|\z)")
    if ($m.Success) { return $m.Groups[1].Value }
    return $txt
}

function Get-IniValue([string]$txt, [string]$key) {
    $m = [regex]::Match($txt, "(?m)^\s*$([regex]::Escape($key))\s*=\s*([^\r\n;]+)")
    if ($m.Success) { return $m.Groups[1].Value.Trim() }
    return $null
}

function Parse-UeGameUserSettings {
    param([string]$prefix, [string]$iniPath, $checksList)
    $parsed = $false
    try {
        $txt = Get-Content -LiteralPath $iniPath -Raw -ErrorAction SilentlyContinue
        if (-not $txt) { return $false }
        $vsync = Get-IniValue $txt 'bUseVSync'
        if ($null -ne $vsync) {
            $parsed = $true
            if ($vsync -match '^(True|1)$') {
                [void]$checksList.Add((New-GameCheck "${prefix}_vsync" 'VSync' 'Ligado' 'warn' 'Alto' 'VSync adiciona atraso de resposta e pode travar o FPS.' 'Vídeo -> desative Sincronização Vertical (VSync).' '' 'config'))
            } else {
                [void]$checksList.Add((New-GameCheck "${prefix}_vsync" 'VSync' 'Desligado' 'ok' 'Alto' 'Sem atraso de sincronização vertical.' '' '' 'config'))
            }
        }
        $fsm = Get-IniValue $txt 'FullscreenMode'
        if ($null -ne $fsm) {
            $parsed = $true
            if ($fsm -eq '0') {
                [void]$checksList.Add((New-GameCheck "${prefix}_mode" 'Modo de Tela' 'Tela Cheia Exclusiva' 'ok' 'Medio' 'Menor latência de apresentação.' '' '' 'config'))
            } elseif ($fsm -eq '1') {
                [void]$checksList.Add((New-GameCheck "${prefix}_mode" 'Modo de Tela' 'Sem Bordas' 'info' 'Baixo' 'Bom para Alt+Tab; Tela Cheia Exclusiva pode dar um pouco menos de latência.' 'Opcional: teste Tela Cheia Exclusiva.' '' 'config'))
            } else {
                [void]$checksList.Add((New-GameCheck "${prefix}_mode" 'Modo de Tela' 'Janela' 'warn' 'Medio' 'Modo Janela adiciona overhead do compositor.' 'Use Tela Cheia.' '' 'config'))
            }
        }
        $frl = Get-IniValue $txt 'FrameRateLimit'
        if ($null -ne $frl) {
            $fv = 0.0
            if ([double]::TryParse($frl, [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$fv)) {
                $parsed = $true
                if ($fv -le 0 -or $fv -ge 240) {
                    $lbl = if ($fv -le 0) { 'Ilimitado' } else { "$([int]$fv) FPS" }
                    [void]$checksList.Add((New-GameCheck "${prefix}_fpscap" 'Limite de FPS' $lbl 'ok' 'Medio' 'Limite alto ou ilimitado.' '' '' 'config'))
                } elseif ($fv -lt 120) {
                    [void]$checksList.Add((New-GameCheck "${prefix}_fpscap" 'Limite de FPS' "$([int]$fv) FPS" 'warn' 'Alto' 'Limite baixo reduz fluidez em monitores rápidos.' 'Aumente ou deixe o limite de FPS ilimitado.' '' 'config'))
                } else {
                    [void]$checksList.Add((New-GameCheck "${prefix}_fpscap" 'Limite de FPS' "$([int]$fv) FPS" 'info' 'Baixo' 'Limite intermediário configurado.' '' '' 'config'))
                }
            }
        }
        $sgMap = @(
            @{ Key='sg.ShadowQuality';             Id='shadows';    Name='Sombras';              MaxOk=1; Imp='Alto';  Tip='Sombras no Baixo/Médio costumam dar +15% a +30% FPS.' },
            @{ Key='sg.EffectsQuality';            Id='effects';    Name='Efeitos';              MaxOk=1; Imp='Medio'; Tip='Reduzir Efeitos melhora 1% lows em lutas com explosões/skills.' },
            @{ Key='sg.PostProcessQuality';        Id='postproc';   Name='Pós-Processamento';    MaxOk=1; Imp='Medio'; Tip='Baixar Pós-Processamento limpa a imagem e alivia a GPU.' },
            @{ Key='sg.FoliageQuality';            Id='foliage';    Name='Folhagem';             MaxOk=1; Imp='Medio'; Tip='Folhagem alta pesa na GPU e atrapalha visibilidade.' },
            @{ Key='sg.GlobalIlluminationQuality'; Id='gi';         Name='Iluminação Global';    MaxOk=1; Imp='Alto';  Tip='Iluminação Global / Lumen é um dos ajustes mais pesados no Unreal Engine.' },
            @{ Key='sg.ReflectionQuality';         Id='reflect';    Name='Reflexos';             MaxOk=1; Imp='Medio'; Tip='Reflexos altos consomem muita GPU com pouco ganho competitivo.' },
            @{ Key='sg.ShadingQuality';            Id='shading';    Name='Shaders';              MaxOk=2; Imp='Baixo'; Tip='Shaders em Médio/Baixo aliviam a placa de vídeo.' },
            @{ Key='sg.AntiAliasingQuality';       Id='aa';         Name='Anti-Aliasing';        MaxOk=2; Imp='Baixo'; Tip='AA extremo pode deixar a imagem borrada e pesar na GPU.' }
        )
        foreach ($sg in $sgMap) {
            $rv = Get-IniValue $txt $sg.Key
            if ($null -eq $rv) { continue }
            $iv = 0
            if (-not [int]::TryParse($rv, [ref]$iv)) { continue }
            $parsed = $true
            $lvlName = switch ($iv) { 0 { 'Baixo' } 1 { 'Médio' } 2 { 'Alto' } 3 { 'Épico' } 4 { 'Cinemático' } default { "Nível $iv" } }
            if ($iv -le $sg.MaxOk) {
                [void]$checksList.Add((New-GameCheck "${prefix}_${($sg.Id)}" $sg.Name $lvlName 'ok' $sg.Imp 'Configuração equilibrada para boa fluidez.' '' '' 'graphics'))
            } else {
                [void]$checksList.Add((New-GameCheck "${prefix}_${($sg.Id)}" $sg.Name $lvlName 'warn' $sg.Imp $sg.Tip "Reduza $($sg.Name) para Baixo ou Médio nas configurações de gráfico." '' 'graphics'))
            }
        }
        $mb = Get-IniValue $txt 'bMotionBlur'
        if ($null -ne $mb) {
            $parsed = $true
            if ($mb -match '^(True|1)$') {
                [void]$checksList.Add((New-GameCheck "${prefix}_motionblur" 'Motion Blur' 'Ligado' 'warn' 'Baixo' 'Desfoque de movimento reduz clareza visual em giros rápidos.' 'Desative Motion Blur em Vídeo.' '' 'graphics'))
            } else {
                [void]$checksList.Add((New-GameCheck "${prefix}_motionblur" 'Motion Blur' 'Desligado' 'ok' 'Baixo' 'Imagem mais nítida em movimento.' '' '' 'graphics'))
            }
        }
    } catch {}
    return $parsed
}

function Parse-Source2Video {
    param([string]$prefix, [string]$vidPath, $checksList, [bool]$strictCompetitive = $true)
    $metaOut = @{ res = 'Padrão'; mode = 'Desconhecido'; vsync = $false; msaa = 'Padrão'; reflex = 'Padrão'; parsed = $false }
    try {
        $txt = Get-Content -LiteralPath $vidPath -Raw -ErrorAction SilentlyContinue
        if (-not $txt) { return $metaOut }
        $metaOut.parsed = $true
        if ($txt -match '"setting\.defaultres"\s+"(\d+)"' -and $txt -match '"setting\.defaultresheight"\s+"(\d+)"') {
            $rw = ([regex]::Match($txt, '"setting\.defaultres"\s+"(\d+)"')).Groups[1].Value
            $rh = ([regex]::Match($txt, '"setting\.defaultresheight"\s+"(\d+)"')).Groups[1].Value
            $metaOut.res = "${rw}x${rh}"
        }
        if ($txt -match '"setting\.mat_vsync"\s+"1"') {
            $metaOut.vsync = $true
            [void]$checksList.Add((New-GameCheck "${prefix}_vsync" 'VSync' 'Ligado' 'action' 'Alto' 'Sincronização vertical adiciona atraso de resposta.' 'Vídeo -> Esperar Sincronização Vertical = Desativado.' '' 'config'))
        } else {
            [void]$checksList.Add((New-GameCheck "${prefix}_vsync" 'VSync' 'Desligado' 'ok' 'Alto' 'Sem atraso de sincronização vertical.' '' '' 'config'))
        }
        if ($txt -match '"setting\.fullscreen"\s+"1"') {
            $metaOut.mode = 'Tela Cheia Exclusiva'
            [void]$checksList.Add((New-GameCheck "${prefix}_mode" 'Modo de Tela' $metaOut.mode 'ok' 'Medio' 'Menor latência e melhor entrega de frames.' '' '' 'config'))
        } elseif ($txt -match '"setting\.coop_fullscreen"\s+"1"') {
            $metaOut.mode = 'Tela Cheia em Janela'
            [void]$checksList.Add((New-GameCheck "${prefix}_mode" 'Modo de Tela' $metaOut.mode 'warn' 'Medio' 'Tela Cheia Exclusiva costuma dar menor input lag.' 'Vídeo -> Modo de Exibição = Tela Cheia.' '' 'config'))
        } else {
            $metaOut.mode = 'Janela'
            [void]$checksList.Add((New-GameCheck "${prefix}_mode" 'Modo de Tela' $metaOut.mode 'warn' 'Medio' 'Modo Janela adiciona overhead do compositor do Windows.' 'Vídeo -> Modo de Exibição = Tela Cheia.' '' 'config'))
        }
        if ($txt -match '"setting\.r_low_latency"\s+"(\d+)"') {
            $lv = $matches[1]
            $metaOut.reflex = switch ($lv) { '1' { 'Ligado' } '2' { 'Ligado + Boost' } '0' { 'Desligado' } default { 'Padrão' } }
            if ($hasNvidia) {
                if ($lv -eq '0') {
                    [void]$checksList.Add((New-GameCheck "${prefix}_reflex" 'NVIDIA Reflex' 'Desligado' 'warn' 'Medio' 'Reflex reduz latência entre clique e quadro exibido em GPUs NVIDIA.' 'Vídeo Avançado -> NVIDIA Reflex Baixa Latência = Ligado (+ Boost).' '' 'config'))
                } else {
                    [void]$checksList.Add((New-GameCheck "${prefix}_reflex" 'NVIDIA Reflex' $metaOut.reflex 'ok' 'Medio' 'Baixa latência ativa.' '' '' 'config'))
                }
            }
        }
        if ($txt -match '"setting\.msaa_samples"\s+"(\d+)"') {
            $mv = [int]$matches[1]
            $metaOut.msaa = if ($mv -eq 0) { 'Desativado' } else { "${mv}x" }
            if ($mv -ge 8) {
                [void]$checksList.Add((New-GameCheck "${prefix}_msaa" 'MSAA' "${mv}x" 'warn' 'Medio' 'MSAA 8x pesa bastante na GPU em smokes e tiroteios.' 'Use 2x ou 4x MSAA (ou CMAA2) para FPS mais alto.' '' 'graphics'))
            } else {
                [void]$checksList.Add((New-GameCheck "${prefix}_msaa" 'MSAA' $metaOut.msaa 'ok' 'Baixo' 'Nível saudável de anti-aliasing.' '' '' 'graphics'))
            }
        }
        if ($txt -match '"setting\.shaderquality"\s+"(\d+)"') {
            $sv = [int]$matches[1]
            $sl = if ($sv -eq 0) { 'Baixo' } else { 'Alto' }
            $st = if ($strictCompetitive -and $sv -gt 0) { 'warn' } else { 'ok' }
            $fx = if ($st -eq 'warn') { 'Vídeo Avançado -> Detalhe dos Shaders = Baixo.' } else { '' }
            [void]$checksList.Add((New-GameCheck "${prefix}_shaders" 'Detalhe de Shaders' $sl $st 'Medio' 'Shaders altos custam GPU em efeitos e reflexos.' $fx '' 'graphics'))
        }
        if ($txt -match '"setting\.videocfg_shadow_quality"\s+"(\d+)"' -or $txt -match '"setting\.globalshadowquality"\s+"(\d+)"') {
            $shv = [int]$matches[1]
            $shl = switch ($shv) { 0 { 'Baixo' } 1 { 'Médio' } 2 { 'Alto' } default { 'Muito Alto' } }
            $st = if ($shv -ge 3) { 'warn' } else { 'ok' }
            $fx = if ($st -eq 'warn') { 'Sombras no Alto/Médio mantêm vantagem competitiva com bem mais FPS.' } else { '' }
            [void]$checksList.Add((New-GameCheck "${prefix}_shadows" 'Sombras Globais' $shl $st 'Medio' 'Muito Alto tem custo alto de GPU/CPU.' $fx '' 'graphics'))
        }
        if ($txt -match '"setting\.videocfg_particle_detail"\s+"(\d+)"' -or $txt -match '"setting\.particlequality"\s+"(\d+)"') {
            $pv = [int]$matches[1]
            $pl = switch ($pv) { 0 { 'Baixo' } 1 { 'Médio' } 2 { 'Alto' } default { 'Muito Alto' } }
            $st = if ($pv -ge 2) { 'warn' } else { 'ok' }
            $fx = if ($st -eq 'warn') { 'Vídeo Avançado -> Detalhe de Partículas = Baixo.' } else { '' }
            [void]$checksList.Add((New-GameCheck "${prefix}_particles" 'Partículas' $pl $st 'Medio' 'Partículas altas derrubam 1% lows em molotovs/explosões.' $fx '' 'graphics'))
        }
        if ($txt -match '"setting\.videocfg_ao_detail"\s+"(\d+)"' -or $txt -match '"setting\.ambientocclusion"\s+"(\d+)"') {
            $av = [int]$matches[1]
            $al = switch ($av) { 0 { 'Desativado' } 1 { 'Médio' } default { 'Alto' } }
            $st = if ($av -ge 2) { 'warn' } else { 'ok' }
            $fx = if ($st -eq 'warn') { 'Vídeo Avançado -> Oclusão Ambiental = Desativado ou Médio.' } else { '' }
            [void]$checksList.Add((New-GameCheck "${prefix}_ao" 'Oclusão Ambiental' $al $st 'Medio' 'AO no Alto pesa na GPU com pouco impacto na leitura de inimigos.' $fx '' 'graphics'))
        }
        if ($txt -match '"setting\.videocfg_fsr_detail"\s+"(\d+)"') {
            $fv = [int]$matches[1]
            $fl = switch ($fv) { 0 { 'Desativado (Nativo)' } 1 { 'Ultra Qualidade' } 2 { 'Qualidade' } 3 { 'Equilibrado' } default { 'Desempenho' } }
            [void]$checksList.Add((New-GameCheck "${prefix}_fsr" 'FidelityFX FSR' $fl 'info' 'Baixo' 'Nativo entrega imagem mais nítida; Qualidade ajuda se a GPU estiver no limite.' '' '' 'graphics'))
        }
    } catch {}
    return $metaOut
}

# ==========================================================
# 1. VALORANT (Riot Games) — Config + Graphics + Auto FPS
# ==========================================================
$valGameChecks = New-Object System.Collections.Generic.List[object]
$valCfgDir = "$env:LOCALAPPDATA\VALORANT\Saved\Config"
$valCands = New-Object System.Collections.Generic.List[string]
if ($riotValDir) { [void]$valCands.Add($riotValDir) }
$uValLoc = Get-UninstallInstallLoc '^VALORANT$'
if ($uValLoc) { [void]$valCands.Add($uValLoc) }
foreach ($fv in $fixedVols) {
    [void]$valCands.Add("$($fv.DriveLetter):\Riot Games\VALORANT\live")
}
$valInstalled = $false
foreach ($vc in $valCands) {
    if (-not $vc) { continue }
    $vExe1 = Join-Path $vc 'VALORANT.exe'
    $vExe2 = Join-Path $vc 'ShooterGame\Binaries\Win64\VALORANT-Win64-Shipping.exe'
    if ((Test-Path -LiteralPath $vExe1) -or (Test-Path -LiteralPath $vExe2)) {
        $valInstalled = $true
        break
    }
}
$valConfig = $null
$valSessions = New-Object System.Collections.Generic.List[object]

if ($valInstalled -and (Test-Path -LiteralPath $valCfgDir)) {
    Add-DetectedGame 'VALORANT' 'Riot Games'

    # Find active Riot account PUUID from RiotLocalMachine.ini
    $activeValUser = ''
    $valRlm = Join-Path $valCfgDir 'Windows\RiotLocalMachine.ini'
    if (Test-Path -LiteralPath $valRlm) {
        $rlmTxt = Get-Content -LiteralPath $valRlm -Raw -ErrorAction SilentlyContinue
        if ($rlmTxt -match 'LastKnownUser\s*=\s*([0-9a-fA-F\-]+)') {
            $activeValUser = $matches[1].Trim()
        }
    }

    $valIni = $null
    if ($activeValUser) {
        $valIni = Get-ChildItem -LiteralPath $valCfgDir -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like "${activeValUser}*" } |
            ForEach-Object { Join-Path $_.FullName 'Windows\RiotUserSettings.ini' } |
            Where-Object { Test-Path -LiteralPath $_ } |
            ForEach-Object { Get-Item -LiteralPath $_ } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
    }
    if (-not $valIni) {
        $valIni = Get-ChildItem -LiteralPath $valCfgDir -Recurse -Filter 'RiotUserSettings.ini' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
    }

    if ($valIni) {
        $iniTxt = Get-Content -LiteralPath $valIni.FullName -Raw -ErrorAction SilentlyContinue
        $fpsLimitStr = 'Ilimitado'
        $isCapped = $false
        if ($iniTxt -match '(?m)^(?:EAres\w+::)?LimitFramerateAlways=True') {
            $isCapped = $true
            $capVal = if ($iniTxt -match '(?m)^(?:EAres\w+::)?MaxFramerateAlways=([\d\.]+)') { $matches[1] } else { '?' }
            $fpsLimitStr = "Travado em $capVal"
            [void]$valGameChecks.Add((New-GameCheck 'val_cap' 'Limite de FPS' $fpsLimitStr 'warn' 'Alto' 'O jogo não passa do limite configurado, aumentando a latência.' 'VALORANT -> Vídeo -> Limitar FPS Sempre = Desligado.' '' 'config'))
        } else {
            [void]$valGameChecks.Add((New-GameCheck 'val_cap' 'Limite de FPS' 'Ilimitado' 'ok' 'Alto' 'FPS liberado para máxima fluidez e menor latência.' '' '' 'config'))
        }

        # Riot removed the Raw Input Buffer toggle and made it always active natively
        if ($iniTxt -match '(?m)^(?:EAres\w+::)?RawInputBuffer=False') {
            [void]$valGameChecks.Add((New-GameCheck 'val_raw' 'Raw Input Buffer' 'Desligado' 'warn' 'Medio' 'Configuração antiga com RawInputBuffer=False encontrada no arquivo INI.' 'Remova a linha RawInputBuffer=False do RiotUserSettings.ini (a Riot já mantém ativo nativamente).' '' 'config'))
        } else {
            [void]$valGameChecks.Add((New-GameCheck 'val_raw' 'Raw Input Buffer' 'Ativo (Nativo no VALORANT)' 'ok' 'Baixo' 'A Riot tornou o Buffer de Entrada Bruta nativo e sempre ativo no VALORANT.' '' '' 'config'))
        }

        $reflexStr = 'Padrão'
        if ($iniTxt -match '(?m)^(?:EAres\w+::)?NvidiaReflexLowLatencySetting=(\d+)') {
            $rv = $matches[1]
            $reflexStr = switch ($rv) { '0' { 'Desligado' } '1' { 'Ligado' } '2' { 'Ligado + Boost' } default { "Modo $rv" } }
        } elseif ($iniTxt -match '(?m)^(?:EAres\w+::)?NvidiaReflex=(\w+)') {
            $reflexStr = $matches[1]
        }
        if ($hasNvidia) {
            if ($reflexStr -match '^(Ligado|Ligado \+ Boost|On|OnPlusBoost)$') {
                [void]$valGameChecks.Add((New-GameCheck 'val_reflex' 'NVIDIA Reflex' $reflexStr 'ok' 'Medio' 'Fila de renderização reduzida para menor input lag.' '' '' 'config'))
            } elseif ($reflexStr -match '^(Desligado|Off)$') {
                [void]$valGameChecks.Add((New-GameCheck 'val_reflex' 'NVIDIA Reflex' 'Desligado' 'warn' 'Medio' 'Reflex reduz latência entre clique e quadro exibido em GPUs NVIDIA.' 'VALORANT -> Vídeo -> Geral -> NVIDIA Reflex Baixa Latência = Ligado (+ Boost).' '' 'config'))
            } else {
                [void]$valGameChecks.Add((New-GameCheck 'val_reflex' 'NVIDIA Reflex' $reflexStr 'info' 'Baixo' 'Confira em VALORANT -> Vídeo -> Geral -> NVIDIA Reflex.' '' '' 'config'))
            }
        }

        if ($iniTxt -match '(?m)^(?:EAres\w+::)?(?:bUseMultithreadedRendering|MultithreadedRendering)=(True|False)') {
            $mtOn = ($matches[1] -eq 'True')
            if ($mtOn) {
                [void]$valGameChecks.Add((New-GameCheck 'val_mt' 'Renderização Multithread' 'Ligada' 'ok' 'Alto' 'Aproveita múltiplos núcleos da CPU para FPS bem mais alto.' '' '' 'config'))
            } else {
                [void]$valGameChecks.Add((New-GameCheck 'val_mt' 'Renderização Multithread' 'Desligada' 'action' 'Alto' 'Desligar isso causa perda severa de FPS em CPUs multi-core.' 'VALORANT -> Vídeo -> Qualidade dos Gráficos -> Renderização Multithread = Ligado.' '' 'config'))
            }
        }

        # Real VALORANT graphics settings (from RiotUserSettings.ini EAres* keys — NOT UE5 ScalabilityGroups!)
        $valRealIntGfx = @(
            @{ Key='MaterialQuality'; Id='val_mat'; Name='Qualidade de Material';  MaxOk=1; Imp='Medio' },
            @{ Key='TextureQuality';  Id='val_tex'; Name='Qualidade de Textura';   MaxOk=1; Imp='Baixo' },
            @{ Key='DetailQuality';   Id='val_det'; Name='Qualidade de Detalhes';  MaxOk=1; Imp='Medio' },
            @{ Key='UIQuality';       Id='val_ui';  Name='Qualidade da Interface'; MaxOk=1; Imp='Baixo' }
        )
        foreach ($vg in $valRealIntGfx) {
            if ($iniTxt -match "(?m)^(?:EAres\w+::)?$($vg.Key)=(\d+)") {
                $iv = [int]$matches[1]
                $ln = switch ($iv) { 0 { 'Baixo' } 1 { 'Médio' } 2 { 'Alto' } default { "Nível $iv" } }
                $st = if ($iv -le $vg.MaxOk) { 'ok' } else { 'warn' }
                $fx = if ($st -eq 'warn') { "VALORANT -> Vídeo -> Qualidade dos Gráficos -> $($vg.Name) = Baixo." } else { '' }
                [void]$valGameChecks.Add((New-GameCheck $vg.Id $vg.Name $ln $st $vg.Imp 'Configuração real lida do RiotUserSettings.ini.' $fx '' 'graphics'))
            }
        }

        if ($iniTxt -match '(?m)^(?:EAres\w+::)?(?:ShadowsEnabled|CastShadows)=(True|False)') {
            $csOn = ($matches[1] -eq 'True')
            [void]$valGameChecks.Add((New-GameCheck 'val_shadows' 'Projetar Sombras' $(if ($csOn) { 'Ligado' } else { 'Desligado' }) $(if ($csOn) { 'warn' } else { 'ok' }) 'Medio' 'Sombras dinâmicas pesam em CPU/GPU no VALORANT.' $(if ($csOn) { 'VALORANT -> Vídeo -> Qualidade dos Gráficos -> Projetar Sombras = Desligado.' } else { '' }) '' 'graphics'))
        }

        if ($iniTxt -match '(?m)^(?:EAres\w+::)?BloomQuality=(\d+)') {
            $bmOn = ([int]$matches[1] -gt 0)
            [void]$valGameChecks.Add((New-GameCheck 'val_bloom' 'Bloom' $(if ($bmOn) { 'Ligado' } else { 'Desligado' }) $(if ($bmOn) { 'warn' } else { 'ok' }) 'Baixo' 'Bloom adiciona brilho extra e um pequeno custo de GPU.' $(if ($bmOn) { 'VALORANT -> Vídeo -> Qualidade dos Gráficos -> Bloom = Desligado.' } else { '' }) '' 'graphics'))
        } elseif ($iniTxt -match '(?m)^(?:EAres\w+::)?Bloom=(True|False)') {
            $bmOn = ($matches[1] -eq 'True')
            [void]$valGameChecks.Add((New-GameCheck 'val_bloom' 'Bloom' $(if ($bmOn) { 'Ligado' } else { 'Desligado' }) $(if ($bmOn) { 'warn' } else { 'ok' }) 'Baixo' 'Bloom adiciona brilho extra e um pequeno custo de GPU.' $(if ($bmOn) { 'VALORANT -> Vídeo -> Qualidade dos Gráficos -> Bloom = Desligado.' } else { '' }) '' 'graphics'))
        }

        $valRealBoolGfx = @(
            @{ Key='Distortion';             Id='val_distortion'; Name='Distorção';             Imp='Baixo'; Tip='Efeitos de distorção atrapalham leitura limpa em habilidades.' },
            @{ Key='Vignette';               Id='val_vignette';   Name='Vinheta';               Imp='Baixo'; Tip='Vinheta escurece as bordas da tela sem vantagem competitiva.' },
            @{ Key='ImproveClarity';         Id='val_clarity';    Name='Melhorar Nitidez';      Imp='Baixo'; Tip='Consome GPU extra e adiciona contraste artificial.' },
            @{ Key='ExperimentalSharpening'; Id='val_sharpen';    Name='Nitidez Experimental';  Imp='Baixo'; Tip='Pós-processamento opcional com pequeno custo de GPU.' }
        )
        foreach ($vb in $valRealBoolGfx) {
            if ($iniTxt -match "(?m)^(?:EAres\w+::)?$($vb.Key)=(True|False)") {
                $isOn = ($matches[1] -eq 'True')
                [void]$valGameChecks.Add((New-GameCheck $vb.Id $vb.Name $(if ($isOn) { 'Ligado' } else { 'Desligado' }) $(if ($isOn) { 'warn' } else { 'ok' }) $vb.Imp $vb.Tip $(if ($isOn) { "VALORANT -> Vídeo -> Qualidade dos Gráficos -> $($vb.Name) = Desligado." } else { '' }) '' 'graphics'))
            }
        }

        $valConfig = [ordered]@{
            fpsLimit       = $fpsLimitStr
            isCapped       = $isCapped
            rawInputBuffer = $true
            reflex         = $reflexStr
        }
    }

    # Only read real display keys (VSync & FullscreenMode) from GameUserSettings.ini
    # NEVER read [ScalabilityGroups] sg.* in VALORANT — UE5 writes unused default =3 values there!
    $valGus = $null
    if ($activeValUser) {
        $valGus = Get-ChildItem -LiteralPath $valCfgDir -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like "${activeValUser}*" } |
            ForEach-Object {
                Join-Path $_.FullName 'WindowsClient\GameUserSettings.ini'
                Join-Path $_.FullName 'Windows\GameUserSettings.ini'
            } |
            Where-Object { Test-Path -LiteralPath $_ } |
            ForEach-Object { Get-Item -LiteralPath $_ } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
    }
    if (-not $valGus) {
        $valGus = Get-ChildItem -LiteralPath $valCfgDir -Recurse -Filter 'GameUserSettings.ini' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
    }
    if ($valGus) {
        $gTxt = Get-Content -LiteralPath $valGus.FullName -Raw -ErrorAction SilentlyContinue
        if ($gTxt) {
            $bvs = Get-IniValue $gTxt 'bUseVSync'
            if ($null -ne $bvs) {
                [void]$valGameChecks.Add((New-GameCheck 'val_vsync' 'VSync' $(if ($bvs -eq 'True') { 'Ligado' } else { 'Desligado' }) $(if ($bvs -eq 'True') { 'action' } else { 'ok' }) 'Alto' 'VSync aumenta consideravelmente o input lag no VALORANT.' $(if ($bvs -eq 'True') { 'VALORANT -> Vídeo -> Geral -> VSync = Desligado.' } else { '' }) '' 'config'))
            }
            $fm = Get-IniValue $gTxt 'FullscreenMode'
            if ($null -eq $fm) { $fm = Get-IniValue $gTxt 'LastConfirmedFullscreenMode' }
            if ($null -eq $fm) { $fm = Get-IniValue $gTxt 'PreferredFullscreenMode' }
            if ($null -ne $fm) {
                $fmLbl = switch ($fm) { '0' { 'Tela Cheia' } '1' { 'Sem Bordas' } default { 'Janela' } }
                $fmSt = if ($fm -eq '0') { 'ok' } elseif ($fm -eq '1') { 'info' } else { 'warn' }
                [void]$valGameChecks.Add((New-GameCheck 'val_mode' 'Modo de Exibição' $fmLbl $fmSt 'Medio' 'Tela Cheia Exclusiva reduz a latência de apresentação.' $(if ($fmSt -eq 'warn') { 'VALORANT -> Vídeo -> Geral -> Modo de Exibição = Tela Cheia.' } else { '' }) '' 'config'))
            }
        }
    }

    $valLogDir = "$env:LOCALAPPDATA\VALORANT\Saved\Logs"
    if (Test-Path $valLogDir) {
        $valLogs = @(Get-ChildItem $valLogDir -Filter 'ShooterGame*.log' -ErrorAction SilentlyContinue |
            Where-Object { $_.Length -gt 102400 } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 10)
        foreach ($lf in $valLogs) {
            $blocks = Select-String -Path $lf.FullName -Pattern 'Total Time\(secs\):' -Context 15,6 -ErrorAction SilentlyContinue
            if (-not $blocks) { continue }
            $fpsList = @(); $gpuMsList = @(); $sysCpuList = @()
            $over240 = 0; $over300 = 0; $over360 = 0; $totalF = 0
            foreach ($b in $blocks) {
                $txt = ($b.Context.PreContext + $b.Line + $b.Context.PostContext) -join "`n"
                if ($txt -match 'Total Time\(secs\):\s*([\d\.]+)') { $secs = [double]$matches[1] } else { continue }
                if ($secs -lt 25) { continue }
                $sumF = 0
                foreach ($line in $b.Context.PreContext) {
                    if ($line -match 'Work \+ Slack Frames .*:\s*(\d+)') { $sumF += [int]$matches[1] }
                    if ($line -match 'Work \+ Slack Frames Over 240fps:\s*(\d+)') { $over240 += [int]$matches[1] }
                    if ($line -match 'Work \+ Slack Frames Over 300fps:\s*(\d+)') { $over300 += [int]$matches[1] }
                    if ($line -match 'Work \+ Slack Frames Over 360fps:\s*(\d+)') { $over360 += [int]$matches[1] }
                }
                if ($sumF -gt 0) { $fpsList += [math]::Round($sumF / $secs, 0); $totalF += $sumF }
                foreach ($pline in $b.Context.PostContext) {
                    if ($pline -match 'GPU Time\(mean\):\s*([\d\.]+)') { $gpuMsList += [double]$matches[1] }
                    if ($pline -match 'System CPU Util\(mean\):\s*([\d\.]+)') { $sysCpuList += [double]$matches[1] }
                }
            }
            if ($fpsList.Count -gt 0) {
                [void]$valSessions.Add([ordered]@{
                    date      = $lf.LastWriteTime.ToString('dd/MM/yyyy HH:mm')
                    shortDate = $lf.LastWriteTime.ToString('dd/MM HH:mm')
                    fileName  = $lf.Name
                    rounds    = $fpsList.Count
                    avgFps    = [int][math]::Round(($fpsList | Measure-Object -Average).Average, 0)
                    minFps    = [int](($fpsList | Measure-Object -Minimum).Minimum)
                    maxFps    = [int](($fpsList | Measure-Object -Maximum).Maximum)
                    pct240    = $(if ($totalF -gt 0) { [math]::Round((($over240 + $over300 + $over360) / $totalF) * 100, 1) } else { 0 })
                    pct300    = $(if ($totalF -gt 0) { [math]::Round((($over300 + $over360) / $totalF) * 100, 1) } else { 0 })
                    pct360    = $(if ($totalF -gt 0) { [math]::Round(($over360 / $totalF) * 100, 1) } else { 0 })
                    avgGpuMs  = $(if ($gpuMsList.Count -gt 0) { [math]::Round(($gpuMsList | Measure-Object -Average).Average, 1) } else { 0 })
                    avgSysCpu = $(if ($sysCpuList.Count -gt 0) { [int][math]::Round(($sysCpuList | Measure-Object -Average).Average, 0) } else { 0 })
                })
            }
        }
    }
}

Register-SupportedGame 'valorant' 'VALORANT' 'FPS / Competitivo' 'Riot Games' $valInstalled 'auto' ($null -ne $valConfig) ((@($valGameChecks | Where-Object { $_.group -eq 'graphics' })).Count -gt 0) @('ram_xmp','vbs','sec_boot','mon_max_hz','power','pwr_sub','mmcss','pwr_throttle','udp_ports','tcp_rsc','vpn_warp','mouse_acc','recorders','heavy_apps') $valGameChecks $(if ($valConfig) { "$($valConfig.fpsLimit) · Reflex $($valConfig.reflex)" } else { '' }) 'Histórico de FPS automático + teste de ping Riot.'

# ==========================================================
# 2. COUNTER-STRIKE 2 (CS2) — Config + Deep Graphics (NO cl_showfps!)
# ==========================================================
$cs2GameChecks = New-Object System.Collections.Generic.List[object]
$cs2Installed = $steamAppIds.Contains('730')
$cs2CfgFiles = @()
if ($cs2Installed -and (Test-Path 'C:\Program Files (x86)\Steam\userdata')) {
    $cs2CfgFiles = @(Get-ChildItem 'C:\Program Files (x86)\Steam\userdata' -Recurse -Filter 'cs2_video.txt' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
}
$cs2Res = 'Padrão'; $cs2Mode = 'Desconhecido'; $cs2Vsync = $false; $cs2Msaa = 'Padrão'; $cs2Reflex = 'Padrão'; $cs2FpsMax = 'Padrão'; $cs2FpsMaxNum = 0; $cs2Parsed = $false
if ($cs2CfgFiles.Count -gt 0) {
    $m = Parse-Source2Video 'cs2' $cs2CfgFiles[0].FullName $cs2GameChecks $true
    $cs2Res = $m.res; $cs2Mode = $m.mode; $cs2Vsync = $m.vsync; $cs2Msaa = $m.msaa; $cs2Reflex = $m.reflex; $cs2Parsed = $m.parsed
    $cs2Dir = Split-Path -Parent $cs2CfgFiles[0].FullName
    $convarFiles = @(Get-ChildItem $cs2Dir -Filter 'cs2_*convars*.vcfg' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    foreach ($cf in $convarFiles) {
        $ct = Get-Content -LiteralPath $cf.FullName -Raw -ErrorAction SilentlyContinue
        if ($ct -match '"fps_max"\s+"([\d\.]+)"') {
            $fm = $matches[1]
            $parsedFm = 0.0
            if ([double]::TryParse($fm, [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$parsedFm)) {
                $cs2FpsMaxNum = [int][math]::Round($parsedFm, 0)
            }
            $cs2FpsMax = if ($fm -eq '0' -or $cs2FpsMaxNum -ge 999) { 'Ilimitado' } else { "$cs2FpsMaxNum FPS" }
            break
        }
    }
    if ($cs2FpsMax -eq 'Ilimitado' -or $cs2FpsMaxNum -ge 300) {
        [void]$cs2GameChecks.Add((New-GameCheck 'cs2_fpsmax' 'Limite fps_max' $cs2FpsMax 'ok' 'Medio' 'Sem limite baixo travando a fluidez no CS2.' '' '' 'config'))
    } elseif ($cs2FpsMaxNum -gt 0) {
        [void]$cs2GameChecks.Add((New-GameCheck 'cs2_fpsmax' 'Limite fps_max' $cs2FpsMax 'warn' 'Medio' 'fps_max abaixo de 300 pode limitar a resposta em monitores rápidos.' 'No console do CS2, use fps_max 0 (ilimitado) ou fps_max 400.' '' 'config'))
    }
}
$cs2Info = [ordered]@{
    installed  = [bool]$cs2Installed
    res        = $cs2Res
    mode       = $cs2Mode
    vsync      = [bool]$cs2Vsync
    msaa       = $cs2Msaa
    reflex     = $cs2Reflex
    fpsMax     = $cs2FpsMax
    fpsSupport = 'none'
}
Register-SupportedGame 'cs2' 'CS2' 'FPS / Competitivo' 'Steam' $cs2Installed 'none' $cs2Parsed (($cs2GameChecks | Where-Object { $_.group -eq 'graphics' }).Count -gt 0) @('ram_xmp','vbs','gpu_driver_age','hags','power','mmcss','pwr_throttle','mouse_acc','recorders','vpn_warp','heavy_apps') $cs2GameChecks "$cs2Res · $cs2Mode · fps_max $cs2FpsMax" 'Análise completa de vídeo e gráficos (CS2 não grava FPS silenciosamente).'

# ==========================================================
# 3. LEAGUE OF LEGENDS — Config + Deep Graphics + Auto FPS
# ==========================================================
$lolGameChecks = New-Object System.Collections.Generic.List[object]
$lolDir = $null
$lolCands = New-Object System.Collections.Generic.List[string]
if ($riotLolDir) { [void]$lolCands.Add($riotLolDir) }
$uLolLoc = Get-UninstallInstallLoc '^League of Legends$'
if ($uLolLoc) { [void]$lolCands.Add($uLolLoc) }
foreach ($fv in $fixedVols) {
    [void]$lolCands.Add("$($fv.DriveLetter):\Riot Games\League of Legends")
}
foreach ($lc in $lolCands) {
    if ($lc -and (Test-Path -LiteralPath (Join-Path $lc 'LeagueClient.exe'))) {
        $lolDir = $lc
        break
    }
}
$lolInstalled = ($null -ne $lolDir)
$lolSessions = New-Object System.Collections.Generic.List[object]
$lolVsync = $false; $lolMode = 'Desconhecido'; $lolFrameCap = 'Padrão'; $lolDx9 = $false; $lolMatches = 0; $lolParsed = $false
if ($lolInstalled) {
    Add-DetectedGame 'League of Legends' 'Riot Games'
    $lolCfg = Join-Path $lolDir 'Config\game.cfg'
    if (Test-Path $lolCfg) {
        $lt = Get-Content -LiteralPath $lolCfg -Raw -ErrorAction SilentlyContinue
        if ($lt) {
            $lolParsed = $true
            if ($lt -match 'WaitForVerticalSync\s*=\s*1') {
                $lolVsync = $true
                [void]$lolGameChecks.Add((New-GameCheck 'lol_vsync' 'VSync' 'Ligado' 'action' 'Alto' 'Sincronização vertical adiciona latência no LoL.' 'LoL -> Vídeo -> desmarque Esperar Sincronização Vertical.' '' 'config'))
            } else {
                [void]$lolGameChecks.Add((New-GameCheck 'lol_vsync' 'VSync' 'Desligado' 'ok' 'Alto' 'Sem atraso de sincronização vertical.' '' '' 'config'))
            }
            if ($lt -match 'WindowMode\s*=\s*(\d+)') {
                $lolMode = switch ($matches[1]) { '0' { 'Tela Cheia' } '1' { 'Janela' } '2' { 'Sem Bordas' } default { 'Desconhecido' } }
                $st = if ($matches[1] -eq '1') { 'warn' } else { 'ok' }
                [void]$lolGameChecks.Add((New-GameCheck 'lol_mode' 'Modo de Tela' $lolMode $st 'Baixo' 'Modo Janela costuma ter pior frame pacing.' $(if ($st -eq 'warn') { 'LoL -> Vídeo -> Tela Cheia ou Sem Bordas.' } else { '' }) '' 'config'))
            }
            if ($lt -match 'FrameCapType\s*=\s*(\d+)') {
                $fc = $matches[1]
                $fcInt = [int]$fc
                $lolFrameCap = switch ($fc) {
                    '0'  { 'Ilimitado' }
                    '2'  { 'Ilimitado' }
                    '3'  { '60 FPS' }
                    '4'  { '80 FPS' }
                    '5'  { '120 FPS' }
                    '6'  { '144 FPS' }
                    '7'  { '200 FPS' }
                    '8'  { '240 FPS' }
                    '9'  { '200 FPS' }
                    '10' { 'Ilimitado' }
                    default { if ($fcInt -ge 6) { "Alto/Ilimitado (Tipo $fc)" } else { "Tipo $fc" } }
                }
                if ($fcInt -eq 0 -or $fcInt -eq 2 -or $fcInt -ge 6) {
                    [void]$lolGameChecks.Add((New-GameCheck 'lol_cap' 'Limite de FPS' $lolFrameCap 'ok' 'Medio' 'Limite alto ou ilimitado para boa fluidez.' '' '' 'config'))
                } elseif ($fc -eq '3' -or $fc -eq '4') {
                    [void]$lolGameChecks.Add((New-GameCheck 'lol_cap' 'Limite de FPS' $lolFrameCap 'warn' 'Medio' 'Limite baixo pode aumentar latência visual em monitores rápidos.' 'LoL -> Vídeo -> Limite de FPS = Sem limite ou 144+.' '' 'config'))
                } else {
                    [void]$lolGameChecks.Add((New-GameCheck 'lol_cap' 'Limite de FPS' $lolFrameCap 'info' 'Baixo' 'Limite intermediário configurado.' '' '' 'config'))
                }
            }
            if ($lt -match 'PreferDX9LegacyMode\s*=\s*1') {
                $lolDx9 = $true
                [void]$lolGameChecks.Add((New-GameCheck 'lol_dx9' 'Modo Gráfico' 'DX9 Legado' 'warn' 'Medio' 'DirectX 9 legado costuma ter menor desempenho em GPUs modernas.' 'LoL -> Cliente -> Jogo -> desative Modo DirectX 9 legado.' '' 'config'))
            } else {
                [void]$lolGameChecks.Add((New-GameCheck 'lol_dx9' 'Modo Gráfico' 'DX11 (Padrão)' 'ok' 'Medio' 'Usando renderizador moderno.' '' '' 'config'))
            }
            # Deep graphics checks
            $lolGfx = @(
                @{ Key='ShadowsQuality';     Id='lol_shadows'; Name='Sombras';              MaxOk=1; Imp='Medio' },
                @{ Key='EffectsQuality';     Id='lol_effects'; Name='Qualidade de Efeitos'; MaxOk=2; Imp='Medio' },
                @{ Key='EnvironmentQuality'; Id='lol_env';     Name='Cenário';              MaxOk=2; Imp='Baixo' }
            )
            foreach ($g in $lolGfx) {
                $rv = Get-IniValue $lt $g.Key
                if ($null -eq $rv) { continue }
                $iv = 0
                if (-not [int]::TryParse($rv, [ref]$iv)) { continue }
                $ln = switch ($iv) { 0 { 'Desativado/Muito Baixo' } 1 { 'Baixo' } 2 { 'Médio' } 3 { 'Alto' } 4 { 'Muito Alto' } default { "Nível $iv" } }
                $st = if ($iv -le $g.MaxOk) { 'ok' } else { 'warn' }
                $fx = if ($st -eq 'warn') { "LoL -> Vídeo -> reduza $($g.Name) para Médio/Baixo para teamfights mais lisas." } else { '' }
                [void]$lolGameChecks.Add((New-GameCheck $g.Id $g.Name $ln $st $g.Imp 'Ajuda a segurar 1% lows em teamfights intensas.' $fx '' 'graphics'))
            }
            $fxaa = Get-IniValue $lt 'EnableFXAA'
            if ($null -ne $fxaa) {
                [void]$lolGameChecks.Add((New-GameCheck 'lol_fxaa' 'Anti-Aliasing (FXAA)' $(if ($fxaa -eq '1') { 'Ligado' } else { 'Desligado' }) $(if ($fxaa -eq '1') { 'warn' } else { 'ok' }) 'Baixo' 'FXAA suaviza bordas com pequeno custo de nitidez e GPU.' $(if ($fxaa -eq '1') { 'LoL -> Vídeo -> desmarque Anti-Aliasing.' } else { '' }) '' 'graphics'))
            }
            $hec = Get-IniValue $lt 'HideEyeCandy'
            if ($null -ne $hec) {
                [void]$lolGameChecks.Add((New-GameCheck 'lol_eyecandy' 'Detalhes Visuais Extras' $(if ($hec -eq '1') { 'Ocultos (Leve)' } else { 'Visíveis' }) $(if ($hec -eq '1') { 'ok' } else { 'info' }) 'Baixo' 'Ocultar enfeites do mapa limpa a leitura de skills.' '' '' 'graphics'))
            }
        }
    }
    $lolLogsDir = Join-Path $lolDir 'Logs\GameLogs'
    if (Test-Path $lolLogsDir) {
        $lolLogFiles = @(Get-ChildItem $lolLogsDir -Recurse -Filter '*r3dlog.txt' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 10)
        $lolMatches = $lolLogFiles.Count
        foreach ($lf in $lolLogFiles) {
            try {
                $tailLines = Get-Content -LiteralPath $lf.FullName -Tail 100 -ErrorAction SilentlyContinue
                if (-not $tailLines) { continue }
                $tailTxt = $tailLines -join "`n"
                $avgFpsVal = 0.0
                if (-not ($tailTxt -match 'Average FPS:\s*([\d\.]+)')) { continue }
                if (-not [double]::TryParse($matches[1], [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$avgFpsVal)) { continue }
                if ($avgFpsVal -le 0) { continue }
                $avgFrameMs = 0.0; if ($tailTxt -match 'Average Frame Time:\s*([\d\.]+)') { [void][double]::TryParse($matches[1], [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$avgFrameMs) }
                $maxFrameMs = 0.0; if ($tailTxt -match 'Max Frame Time:\s*([\d\.]+)') { [void][double]::TryParse($matches[1], [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$maxFrameMs) }
                $avgGpuMs = 0.0; if ($tailTxt -match 'Ave GPU Frame Time:\s*([\d\.]+)') { [void][double]::TryParse($matches[1], [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$avgGpuMs) }
                $minFpsVal = 0; $maxFpsVal = 0
                if ($tailTxt -match 'Histogram Buckets:\s*\[([^\]]+)\]' -and $tailTxt -match 'Frame Time Histogram:\s*\[([^\]]+)\]') {
                    $bArr = ([regex]::Match($tailTxt, 'Histogram Buckets:\s*\[([^\]]+)\]')).Groups[1].Value.Split(',')
                    $hArr = ([regex]::Match($tailTxt, 'Frame Time Histogram:\s*\[([^\]]+)\]')).Groups[1].Value.Split(',')
                    $nBins = [math]::Min($bArr.Count, $hArr.Count)
                    $buckets = @(); $counts = @(); $totalFrames = 0L
                    for ($bi = 0; $bi -lt $nBins; $bi++) {
                        $bv = 0.0; $cv = 0L
                        [void][double]::TryParse($bArr[$bi].Trim(), [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$bv)
                        [void][int64]::TryParse($hArr[$bi].Trim(), [ref]$cv)
                        $buckets += $bv; $counts += $cv; $totalFrames += $cv
                    }
                    if ($totalFrames -gt 0) {
                        $cum = 0L; $p05 = $totalFrames * 0.05; $p99 = $totalFrames * 0.99
                        for ($bi = 0; $bi -lt $nBins; $bi++) {
                            $cum += $counts[$bi]
                            if ($maxFpsVal -eq 0 -and $cum -ge $p05 -and $buckets[$bi] -gt 0.2 -and $buckets[$bi] -lt 1000) { $maxFpsVal = [int][math]::Round(1000.0 / $buckets[$bi], 0) }
                            if ($minFpsVal -eq 0 -and $cum -ge $p99 -and $buckets[$bi] -gt 0.2 -and $buckets[$bi] -lt 5000) { $minFpsVal = [math]::Max(1, [int][math]::Round(1000.0 / $buckets[$bi], 0)) }
                        }
                    }
                }
                if ($minFpsVal -eq 0) {
                    $denom = [math]::Max($maxFrameMs, $avgFrameMs)
                    $minFpsVal = if ($denom -gt 0) { [math]::Max(1, [int][math]::Round(1000.0 / $denom, 0)) } else { [int][math]::Round($avgFpsVal, 0) }
                }
                $avgFpsInt = [int][math]::Round($avgFpsVal, 0)
                if ($maxFpsVal -lt $avgFpsInt -and $maxFpsVal -ne 0) { $maxFpsVal = $avgFpsInt }
                [void]$lolSessions.Add([ordered]@{
                    date       = $lf.LastWriteTime.ToString('dd/MM/yyyy HH:mm')
                    shortDate  = $lf.LastWriteTime.ToString('dd/MM HH:mm')
                    fileName   = $lf.Name
                    avgFps     = $avgFpsInt
                    minFps     = $minFpsVal
                    maxFps     = $maxFpsVal
                    avgFrameMs = [math]::Round($avgFrameMs, 2)
                    maxFrameMs = [math]::Round($maxFrameMs, 1)
                    avgGpuMs   = [math]::Round($avgGpuMs, 2)
                })
            } catch {}
        }
    }
}
$lolInfo = [ordered]@{
    installed  = [bool]$lolInstalled
    mode       = $lolMode
    vsync      = [bool]$lolVsync
    frameCap   = $lolFrameCap
    dx9Legacy  = [bool]$lolDx9
    matches    = [int]$lolMatches
    fpsSupport = 'auto'
    sessions   = $lolSessions.ToArray()
}
Register-SupportedGame 'lol' 'League of Legends' 'MOBA / Esporte' 'Riot Games' $lolInstalled 'auto' $lolParsed (($lolGameChecks | Where-Object { $_.group -eq 'graphics' }).Count -gt 0) @('ram_xmp','vbs','mon_max_hz','power','mmcss','udp_ports','tcp_rsc','vpn_warp','recorders','heavy_apps') $lolGameChecks "$lolMode · Limite $lolFrameCap" 'Histórico de FPS 100% automático (r3dlog.txt).'

# ==========================================================
# 4. MINECRAFT (Java & Bedrock) — Config + Deep Graphics + Opt-In FPS
# ==========================================================
$mcGameChecks = New-Object System.Collections.Generic.List[object]
$mcJavaDir = "$env:APPDATA\.minecraft"
$mcBedrockDir = "$env:LOCALAPPDATA\Packages\Microsoft.MinecraftUWP_8wekyb3d8bbwe"
$mcBedrock = $false
try {
    $mcBedrock = ($null -ne (Get-AppxPackage -Name 'Microsoft.MinecraftUWP' -ErrorAction SilentlyContinue | Select-Object -First 1))
} catch {}
$mcJava = $false
try {
    if ($null -ne (Get-AppxPackage -Name 'Microsoft.4297127D64EC6' -ErrorAction SilentlyContinue | Select-Object -First 1)) { $mcJava = $true }
} catch {}
if (-not $mcJava -and ((Test-Path -LiteralPath 'C:\Program Files (x86)\Minecraft Launcher\MinecraftLauncher.exe') -or (Test-Path -LiteralPath 'C:\XboxGames\Minecraft Launcher\Content\Minecraft.exe') -or (Test-UninstallGame '^Minecraft( Launcher| Java)?$' 'Note Block|Server'))) {
    $mcJava = $true
}
$mcInstalled = ($mcJava -or $mcBedrock)
$mcSessions = New-Object System.Collections.Generic.List[object]
$mcVsync = $false; $mcTelemetryOptIn = $false; $mcMaxFps = 'Padrão'; $mcRenderDist = 0; $mcMods = New-Object System.Collections.Generic.List[string]; $mcJvmRam = 'Padrão'; $mcParsed = $false
if ($mcJava) { Add-DetectedGame 'Minecraft (Java)' 'Minecraft Launcher' }
if ($mcBedrock) { Add-DetectedGame 'Minecraft (Bedrock)' 'Microsoft Store' }
if ($mcJava) {
    $mcOpt = Join-Path $mcJavaDir 'options.txt'
    if (Test-Path $mcOpt) {
        $mt = Get-Content -LiteralPath $mcOpt -Raw -ErrorAction SilentlyContinue
        if ($mt) {
            $mcParsed = $true
            if ($mt -match 'telemetryOptInExtra:true') { $mcTelemetryOptIn = $true }
            if ($mt -match 'enableVsync:true') {
                $mcVsync = $true
                [void]$mcGameChecks.Add((New-GameCheck 'mc_vsync' 'VSync' 'Ligado' 'warn' 'Medio' 'Sincronização vertical pode limitar o FPS.' 'Minecraft -> Opções -> Gráficos -> Usar VSync = Não.' '' 'config'))
            } else {
                [void]$mcGameChecks.Add((New-GameCheck 'mc_vsync' 'VSync' 'Desligado' 'ok' 'Medio' 'FPS livre de travamento por VSync.' '' '' 'config'))
            }
            if ($mt -match 'maxFps:(\d+)') {
                $mf = [int]$matches[1]
                $mcMaxFps = if ($mf -ge 260) { 'Ilimitado' } else { "$mf FPS" }
                $st = if ($mf -ge 144) { 'ok' } else { 'warn' }
                [void]$mcGameChecks.Add((New-GameCheck 'mc_maxfps' 'Max FPS' $mcMaxFps $st 'Medio' 'Limite baixo reduz fluidez em monitores rápidos.' $(if ($st -eq 'warn') { 'Opções -> Gráficos -> Taxa de quadros máx. = 144+ ou Ilimitado.' } else { '' }) '' 'config'))
            }
            if ($mt -match 'renderDistance:(\d+)') {
                $mcRenderDist = [int]$matches[1]
                $st = if ($mcRenderDist -le 16) { 'ok' } else { 'warn' }
                [void]$mcGameChecks.Add((New-GameCheck 'mc_render' 'Render Distance' "$mcRenderDist chunks" $st 'Medio' 'Distância acima de 16 chunks pesa bastante na CPU e RAM.' $(if ($st -eq 'warn') { 'Reduza para 12-16 chunks em Opções -> Gráficos.' } else { '' }) '' 'graphics'))
            }
            if ($mt -match 'simulationDistance:(\d+)') {
                $simD = [int]$matches[1]
                $st = if ($simD -le 12) { 'ok' } else { 'warn' }
                [void]$mcGameChecks.Add((New-GameCheck 'mc_sim' 'Simulation Distance' "$simD chunks" $st 'Medio' 'Simulação alta aumenta carga de ticks na CPU.' $(if ($st -eq 'warn') { 'Reduza para 8-12 chunks para estabilizar FPS.' } else { '' }) '' 'graphics'))
            }
            if ($mt -match 'graphicsMode:(\d+)') {
                $gm = [int]$matches[1]
                $gml = switch ($gm) { 0 { 'Rápidos' } 1 { 'Caprichados' } 2 { 'Fabulosos!' } default { "Modo $gm" } }
                $st = if ($gm -eq 2) { 'warn' } else { 'ok' }
                [void]$mcGameChecks.Add((New-GameCheck 'mc_gfxmode' 'Qualidade Gráfica' $gml $st 'Medio' 'Modo Fabulosos! usa shaders extras e pesa bem mais na GPU.' $(if ($st -eq 'warn') { 'Troque para Caprichados ou Rápidos em Opções -> Gráficos.' } else { '' }) '' 'graphics'))
            }
            if ($mt -match 'entityShadows:(true|false)') {
                $es = ($matches[1] -eq 'true')
                [void]$mcGameChecks.Add((New-GameCheck 'mc_ent_sh' 'Sombras de Entidades' $(if ($es) { 'Ligadas' } else { 'Desligadas' }) $(if ($es) { 'info' } else { 'ok' }) 'Baixo' 'Desligar ajuda um pouco em áreas com muitos mobs.' '' '' 'graphics'))
            }
            if ($mt -match 'biomeBlendRadius:(\d+)') {
                $bb = [int]$matches[1]
                $st = if ($bb -le 2) { 'ok' } else { 'warn' }
                [void]$mcGameChecks.Add((New-GameCheck 'mc_biome' 'Mistura de Biomas' "${bb}x" $st 'Baixo' 'Valores acima de 3x3 aumentam tempo de carregamento de chunks.' $(if ($st -eq 'warn') { 'Use 3x3 (1) ou 5x5 (2) em Opções -> Gráficos.' } else { '' }) '' 'graphics'))
            }
        }
    }
    $modsDir = Join-Path $mcJavaDir 'mods'
    if (Test-Path $modsDir) {
        foreach ($jar in (Get-ChildItem $modsDir -Filter '*.jar' -ErrorAction SilentlyContinue)) {
            if ($jar.Name -match '(?i)(sodium|lithium|ferritecore|optifine|iris|immediatelyfast|entityculling)') { [void]$mcMods.Add($matches[1]) }
        }
    }
    if ($mcMods.Count -eq 0) {
        [void]$mcGameChecks.Add((New-GameCheck 'mc_mods' 'Mods de Performance' 'Nenhum detectado' 'warn' 'Alto' 'Minecraft Java vanilla desperdiça muito desempenho.' 'Instale Sodium + Lithium (Fabric) ou OptiFine.' '' 'config'))
    } else {
        $uMods = @($mcMods | Select-Object -Unique)
        [void]$mcGameChecks.Add((New-GameCheck 'mc_mods' 'Mods de Performance' ($uMods -join ', ') 'ok' 'Alto' 'Mods de otimização detectados.' '' '' 'config'))
    }
    $lp = Join-Path $mcJavaDir 'launcher_profiles.json'
    if (Test-Path $lp) {
        $lpt = Get-Content -LiteralPath $lp -Raw -ErrorAction SilentlyContinue
        if ($lpt -match '-Xmx(\d+[GM])') { $mcJvmRam = $matches[1] }
    }
    $mcTelDir = Join-Path $mcJavaDir 'logs\telemetry'
    if (Test-Path $mcTelDir) {
        $telFiles = @(Get-ChildItem -LiteralPath $mcTelDir -File -ErrorAction SilentlyContinue | Where-Object { ($_.Extension -eq '.json' -or $_.Name -like '*.json.gz') -and $_.Length -le 2097152 } | Sort-Object LastWriteTime -Descending | Select-Object -First 15)
        foreach ($tf in $telFiles) {
            try {
                $content = ''
                if ($tf.Name -like '*.gz') {
                    $fs = [System.IO.File]::OpenRead($tf.FullName)
                    $gs = New-Object System.IO.Compression.GZipStream($fs, [System.IO.Compression.CompressionMode]::Decompress)
                    $sr = New-Object System.IO.StreamReader($gs, [System.Text.Encoding]::UTF8)
                    $content = $sr.ReadToEnd(); $sr.Close(); $gs.Close(); $fs.Close()
                } else {
                    $content = Get-Content -LiteralPath $tf.FullName -Raw -ErrorAction SilentlyContinue
                }
                if (-not $content) { continue }
                $sessSamples = New-Object System.Collections.Generic.List[double]
                $mcVer = ''; $mcModded = $false
                foreach ($line in ($content -split "`r?`n")) {
                    if (-not ($line -match 'performance_metrics' -and $line -match 'frame_rate_samples')) { continue }
                    $obj = $line | ConvertFrom-Json -ErrorAction SilentlyContinue
                    if (-not $obj) { continue }
                    $arr = $null
                    if ($obj.frame_rate_samples) { $arr = @($obj.frame_rate_samples) }
                    elseif ($obj.data -and $obj.data.frame_rate_samples) { $arr = @($obj.data.frame_rate_samples) }
                    if ($arr) {
                        foreach ($sv in $arr) {
                            $dv = 0.0
                            if ([double]::TryParse([string]$sv, [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$dv) -and $dv -gt 0 -and $dv -lt 5000) {
                                [void]$sessSamples.Add($dv)
                            }
                        }
                    }
                    if (-not $mcVer -and $obj.game_version) { $mcVer = [string]$obj.game_version }
                    elseif (-not $mcVer -and $obj.data -and $obj.data.game_version) { $mcVer = [string]$obj.data.game_version }
                    if ($obj.client_modded -eq $true -or ($obj.data -and $obj.data.client_modded -eq $true)) { $mcModded = $true }
                }
                if ($sessSamples.Count -gt 0) {
                    $ms = $sessSamples | Measure-Object -Average -Minimum -Maximum
                    [void]$mcSessions.Add([ordered]@{
                        date      = $tf.LastWriteTime.ToString('dd/MM/yyyy HH:mm')
                        shortDate = $tf.LastWriteTime.ToString('dd/MM HH:mm')
                        samples   = $sessSamples.Count
                        avgFps    = [int][math]::Round($ms.Average, 0)
                        minFps    = [int][math]::Round($ms.Minimum, 0)
                        maxFps    = [int][math]::Round($ms.Maximum, 0)
                        version   = $mcVer
                        modded    = [bool]$mcModded
                    })
                }
            } catch {}
        }
    }
}
$mcInfo = [ordered]@{
    installed      = [bool]$mcInstalled
    java           = [bool]$mcJava
    bedrock        = [bool]$mcBedrock
    vsync          = [bool]$mcVsync
    telemetryOptIn = [bool]$mcTelemetryOptIn
    fpsSupport     = 'opt_in'
    sessions       = $mcSessions.ToArray()
    maxFps         = $mcMaxFps
    renderDistance = [int]$mcRenderDist
    perfMods       = @($mcMods | Select-Object -Unique)
    jvmRam         = $mcJvmRam
}
Register-SupportedGame 'minecraft' 'Minecraft' 'RPG / Mundo Aberto' 'Java / Bedrock' $mcInstalled 'opt_in' $mcParsed (($mcGameChecks | Where-Object { $_.group -eq 'graphics' }).Count -gt 0) @('ram_xmp','ram_usage','gpu_driver_age','power','ssd_trim','recorders','heavy_apps') $mcGameChecks "Max $mcMaxFps · Render ${mcRenderDist}c" 'Java grava FPS se Telemetria = Todos; Bedrock não grava.'
