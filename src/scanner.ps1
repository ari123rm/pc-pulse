param([string]$OutFile = '')
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'SilentlyContinue'
$Error.Clear()
$scanSw = [System.Diagnostics.Stopwatch]::StartNew()

$categories = New-Object System.Collections.Generic.List[object]
$allChecks = New-Object System.Collections.Generic.List[object]

function New-Check {
    param(
        [string]$id,
        [string]$title,
        [string]$value,
        [string]$status,
        [string]$impact,
        [string]$detail,
        [string]$fix = '',
        [string]$fixAction = ''
    )
    $obj = [ordered]@{
        id        = $id
        title     = $title
        value     = $value
        status    = $status
        impact    = $impact
        detail    = $detail
        fix       = $fix
        fixAction = $(if ($fixAction -ne '') { $fixAction } else { $null })
    }
    [void]$allChecks.Add($obj)
    return $obj
}

function New-GameCheck {
    param(
        [string]$id,
        [string]$title,
        [string]$value,
        [string]$status,
        [string]$impact,
        [string]$detail,
        [string]$fix = '',
        [string]$fixAction = ''
    )
    return [ordered]@{
        id        = $id
        title     = $title
        value     = $value
        status    = $status
        impact    = $impact
        detail    = $detail
        fix       = $fix
        fixAction = $(if ($fixAction -ne '') { $fixAction } else { $null })
        scope     = 'game'
    }
}

# Preload core CIM objects once for speed
$os = Get-CimInstance Win32_OperatingSystem
$cs = Get-CimInstance Win32_ComputerSystem
$board = Get-CimInstance Win32_BaseBoard
$bios = Get-CimInstance Win32_BIOS
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$sticks = @(Get-CimInstance Win32_PhysicalMemory)
$gpus = @(Get-CimInstance Win32_VideoController)
$bootTime = $os.LastBootUpTime
$isAdmin = $false
try {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch {}

# ==========================================================
# 1. BIOS, CPU & RAM
# ==========================================================
$biosChecks = New-Object System.Collections.Generic.List[object]

$biosDateStr = 'Desconhecida'
$biosVer = [string]$bios.SMBIOSBIOSVersion
$biosAgeDays = 0
if ($bios.ReleaseDate) {
    $biosDateStr = $bios.ReleaseDate.ToString('dd/MM/yyyy')
    $biosAgeDays = [math]::Round(((Get-Date) - $bios.ReleaseDate).TotalDays, 0)
    if ($biosAgeDays -le 730) {
        [void]$biosChecks.Add((New-Check 'bios_ver' 'BIOS da Placa-mãe' "$biosVer ($biosDateStr)" 'ok' 'Alto' "$($board.Manufacturer) $($board.Product) com BIOS recente ($biosAgeDays dias)." ''))
    } else {
        [void]$biosChecks.Add((New-Check 'bios_ver' 'BIOS da Placa-mãe' "$biosVer ($biosDateStr)" 'warn' 'Alto' "$($board.Product) está com BIOS com mais de 2 anos ($biosAgeDays dias)." 'Atualize a BIOS via Q-Flash/EZ-Flash/M-Flash pelo site da fabricante para melhorar microcode e estabilidade PCIe.'))
    }
} else {
    [void]$biosChecks.Add((New-Check 'bios_ver' 'BIOS da Placa-mãe' "$biosVer" 'warn' 'Medio' "$($board.Manufacturer) $($board.Product) - data não informada." 'Verifique no site da fabricante se há BIOS mais recente.'))
}

$cpuName = ([string]$cpu.Name).Trim()
$cores = [int]$cpu.NumberOfCores
$threads = [int]$cpu.NumberOfLogicalProcessors
$isIntelHybrid = ($cpuName -match 'Intel' -and $cpuName -match '(12[0-9]{3}|13[0-9]{3}|14[0-9]{3})')
if ($isIntelHybrid -and ($threads -eq ($cores * 2)) -and ($cpuName -match '12700|12900|13600|13700|13900|14600|14700|14900')) {
    [void]$biosChecks.Add((New-Check 'cpu_cores' 'CPU & Topologia' "${cores}C / ${threads}T (E-cores OFF)" 'ok' 'Alto' "$cpuName rodando só com P-cores ativos, mantendo o Cache L3/Ring em clock alto." ''))
} elseif ($isIntelHybrid -and ($threads -gt $cores) -and ($threads -lt ($cores * 2))) {
    [void]$biosChecks.Add((New-Check 'cpu_cores' 'CPU & Topologia' "${cores}C / ${threads}T (Híbrida)" 'info' 'Baixo' "$cpuName está com E-cores ativos (configuração padrão de fábrica). Não desconta pontos da nota." 'Opcional: na BIOS, desativar E-cores pode render +20 a +60 FPS em jogos competitivos CPU-bound.'))
} else {
    [void]$biosChecks.Add((New-Check 'cpu_cores' 'CPU & Topologia' "${cores}C / ${threads}T" 'info' 'Baixo' "$cpuName detectado." ''))
}

$pi = Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation | Where-Object { $_.Name -eq '_Total' }
if ($pi) {
    $ints = [int64]$pi.InterruptsPersec
    $util = [int]$pi.PercentProcessorUtility
    $perf = [int]$pi.PercentProcessorPerformance
    if ($ints -le 45000) {
        [void]$biosChecks.Add((New-Check 'cpu_ints' 'Interrupções & Carga CPU' "$ints/s · Util $util%" 'ok' 'Medio' "Performance relativa em $perf% com nível de interrupções saudável." ''))
    } else {
        [void]$biosChecks.Add((New-Check 'cpu_ints' 'Interrupções & Carga CPU' "$ints/s · Util $util%" 'warn' 'Alto' "Muitas interrupções por segundo ($ints/s) — comum com overlays, gravadores, VBS ou apps pesados abertos." 'Feche apps em 2º plano e rode o Modo Competitivo antes de jogar.' 'competitive'))
    }
}

$kpp37 = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Processor-Power'; Id=37; StartTime=$bootTime} -ErrorAction SilentlyContinue).Count
if ($kpp37 -eq 0) {
    [void]$biosChecks.Add((New-Check 'kpp37' 'Throttling de Firmware (ID 37)' '0 eventos desde o boot' 'ok' 'Alto' 'Nenhum núcleo foi limitado pelo firmware/BIOS desde o último boot.' ''))
} else {
    [void]$biosChecks.Add((New-Check 'kpp37' 'Throttling de Firmware (ID 37)' "$kpp37 aviso(s)" 'action' 'Alto' 'O Windows registrou limitação de velocidade de CPU pelo firmware.' 'Atualize a BIOS, revise Turbo Power Limits e cheque a temperatura da CPU no HWiNFO64/Afterburner.'))
}

$ramTotalGB = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
$ramFreeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
$ramUsedPct = [math]::Round((($ramTotalGB - $ramFreeGB) / $ramTotalGB) * 100, 0)
$ramSummary = "$ramTotalGB GB"
if ($sticks.Count -gt 0) {
    $minClk = [int](($sticks | Measure-Object -Property ConfiguredClockSpeed -Minimum).Minimum)
    $volt = [int](($sticks | Select-Object -First 1).ConfiguredVoltage)
    $isDdr5 = ($sticks[0].SMBIOSMemoryType -eq 34) -or ($minClk -ge 4000)
    $ramType = if ($isDdr5) { 'DDR5' } else { 'DDR4' }
    $ramSummary = "$ramTotalGB GB $ramType @ $minClk MHz"
    $makers = @($sticks | ForEach-Object { ([string]$_.Manufacturer).Trim() } | Where-Object { $_ -ne '' } | Select-Object -Unique)

    if ($sticks.Count -eq 1) {
        [void]$biosChecks.Add((New-Check 'ram_channel' 'Canal de Memória (RAM)' '1 pente (Single Channel)' 'info' 'Baixo' 'Limitação física de hardware (apenas 1 pente instalado) — não reduz sua nota.' 'Se algum dia for fazer upgrade, adicionar um 2º pente compatível em Dual Channel melhora 1% lows.'))
    } else {
        [void]$biosChecks.Add((New-Check 'ram_channel' 'Canal de Memória (RAM)' "$($sticks.Count) pentes (Dual Channel)" 'info' 'Baixo' "Capacidade total: $ramTotalGB GB $ramType." ''))
    }

    if ((-not $isDdr5 -and $minClk -ge 3000) -or ($isDdr5 -and $minClk -ge 5200)) {
        [void]$biosChecks.Add((New-Check 'ram_xmp' 'Velocidade / XMP / EXPO' "$minClk MHz (${volt}mV)" 'ok' 'Alto' "$ramType operando na faixa esperada de desempenho." ''))
    } elseif ($minClk -gt 0) {
        [void]$biosChecks.Add((New-Check 'ram_xmp' 'Velocidade / XMP / EXPO' "$minClk MHz (${volt}mV)" 'action' 'Alto' "Sua memória $ramType parece estar sem XMP/EXPO ativado (perda direta de 10-20% de FPS)." 'Ative XMP (Intel) ou EXPO/DOCP (AMD) na BIOS. Depois confira Gear 1 no CPU-Z.' 'open_cpuz'))
    }

    if ($makers.Count -gt 1) {
        [void]$biosChecks.Add((New-Check 'ram_kits' 'Compatibilidade dos Pentes' "$($makers.Count) marcas misturadas" 'info' 'Baixo' "Fabricantes detectados: $($makers -join ', '). Informação de hardware — não reduz sua nota." 'Se o XMP estiver estável em Gear 1 (confira no CPU-Z), pode manter normalmente.' 'open_cpuz'))
    }
}

if ($ramUsedPct -le 75) {
    [void]$biosChecks.Add((New-Check 'ram_usage' 'Uso Atual de RAM' "$ramUsedPct% ($([math]::Round($ramTotalGB - $ramFreeGB,1))/$ramTotalGB GB)" 'ok' 'Medio' "Folga boa de memória disponível ($ramFreeGB GB livres)." ''))
} else {
    [void]$biosChecks.Add((New-Check 'ram_usage' 'Uso Atual de RAM' "$ramUsedPct% ($([math]::Round($ramTotalGB - $ramFreeGB,1))/$ramTotalGB GB)" 'warn' 'Alto' "Memória acima de 75% pode causar travadas por uso de pagefile." 'Feche abas do navegador e apps abertos antes de jogar.' 'competitive'))
}

[void]$categories.Add([ordered]@{ id='bios_cpu'; title='BIOS, CPU & RAM'; icon='cpu'; checks=$biosChecks })

# ==========================================================
# 2. GPU, ReBAR & MONITOR
# ==========================================================
$gpuChecks = New-Object System.Collections.Generic.List[object]
$gpuSpecName = 'Desconhecida'
$gpuSpecDriver = '-'
$gpuSpecTemp = '-'
$hasNvidia = $false

$gpuRebarMb = 0
$gpuClocksStr = '-'
$gpuPowerStr = '-'
$gpuTempNum = $null
$gpuVramGb = 0

if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) {
    $hasNvidia = $true
    $gpuCsv = nvidia-smi --query-gpu=name,driver_version,temperature.gpu,utilization.gpu,memory.used,memory.total,power.draw,clocks.gr,clocks.mem,pstate --format=csv,noheader
    if ($gpuCsv) {
        $p = $gpuCsv.Split(',') | ForEach-Object { $_.Trim() }
        $gpuSpecName = $p[0]
        $gpuSpecDriver = $p[1]
        $gTemp = [double]$p[2]
        $gpuTempNum = [int][math]::Round($gTemp, 0)
        $gpuSpecTemp = "${gpuTempNum}°C"
        $gpuPowerStr = $p[6]
        $gpuClocksStr = "$($p[7]) / $($p[8]) ($($p[9]))"
        if ($p[5] -match '(\d+)') { $gpuVramGb = [math]::Round([double]$matches[1] / 1024, 1) }
        $gStatus = if ($gTemp -le 82) { 'ok' } else { 'warn' }
        $gFix = if ($gTemp -gt 82) { 'Melhore o fluxo de ar, limpe a poeira ou ajuste a curva de fan da GPU.' } else { '' }
        [void]$gpuChecks.Add((New-Check 'gpu_main' 'Placa de Vídeo (NVIDIA)' "$gpuSpecName · $gpuSpecTemp" $gStatus 'Alto' "Driver $($p[1]) | Uso $($p[3]) | VRAM $($p[4])/$($p[5]) | $($p[6]) | $gpuClocksStr." $gFix))
    }

    $barRaw = (nvidia-smi -q | Select-String -Pattern 'BAR1 Memory Usage' -Context 0,3 | Out-String)
    if ($barRaw -match 'Total\s*:\s*(\d+)\s*MiB') {
        $barMB = [int]$matches[1]
        $gpuRebarMb = $barMB
        if ($barMB -ge 4096) {
            [void]$gpuChecks.Add((New-Check 'gpu_rebar' 'Resizable BAR (BAR1)' "$barMB MiB (ATIVO)" 'ok' 'Medio' 'A CPU consegue acessar toda a VRAM da GPU diretamente.' ''))
        } else {
            [void]$gpuChecks.Add((New-Check 'gpu_rebar' 'Resizable BAR (BAR1)' "$barMB MiB (OFF)" 'action' 'Medio' 'Resizable BAR está desativado na BIOS (ou não suportado em modo Legacy).' 'Ative Above 4G Decoding e Re-Size BAR Support na BIOS.'))
        }
    }
} else {
    $primaryG = $gpus | Where-Object { $_.Name -notmatch 'Microsoft Basic' } | Sort-Object AdapterRAM -Descending | Select-Object -First 1
    if ($primaryG) {
        $gpuSpecName = [string]$primaryG.Name
        $gpuSpecDriver = [string]$primaryG.DriverVersion
        if ($primaryG.AdapterRAM) { $gpuVramGb = [math]::Round([double]$primaryG.AdapterRAM / 1GB, 1) }
        [void]$gpuChecks.Add((New-Check 'gpu_main' 'Placa de Vídeo' $gpuSpecName 'ok' 'Alto' "Driver $gpuSpecDriver | Status: $($primaryG.Status)." ''))
    }
}

# Driver age check
$mainGpuCim = $gpus | Where-Object { $_.Name -notmatch 'Microsoft Basic' } | Sort-Object AdapterRAM -Descending | Select-Object -First 1
$gpuDriverDateStr = 'Desconhecida'
if ($mainGpuCim -and $mainGpuCim.DriverDate) {
    $gpuDriverDateStr = $mainGpuCim.DriverDate.ToString('dd/MM/yyyy')
    $drvAge = [int][math]::Round(((Get-Date) - $mainGpuCim.DriverDate).TotalDays, 0)
    if ($drvAge -le 180) {
        [void]$gpuChecks.Add((New-Check 'gpu_driver_age' 'Idade do Driver de Vídeo' "$drvAge dias ($gpuDriverDateStr)" 'ok' 'Medio' 'Driver de vídeo atualizado.' ''))
    } elseif ($drvAge -le 365) {
        [void]$gpuChecks.Add((New-Check 'gpu_driver_age' 'Idade do Driver de Vídeo' "$drvAge dias ($gpuDriverDateStr)" 'warn' 'Medio' 'Driver com mais de 6 meses pode perder otimizações e correções em jogos novos.' 'Atualize pelo NVIDIA App / AMD Adrenalin / Intel Arc Control.'))
    } else {
        [void]$gpuChecks.Add((New-Check 'gpu_driver_age' 'Idade do Driver de Vídeo' "$drvAge dias ($gpuDriverDateStr)" 'action' 'Alto' 'Driver de vídeo com mais de 1 ano — alto risco de bugs e perda de FPS.' 'Baixe o driver mais recente do fabricante da sua GPU.'))
    }
}

# Hardware-accelerated GPU scheduling (HAGS)
$hagsVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -ErrorAction SilentlyContinue).HwSchMode
$hagsOn = ($hagsVal -eq 2)
if ($hagsOn) {
    [void]$gpuChecks.Add((New-Check 'hags' 'Agendamento GPU (HAGS)' 'Ativado' 'ok' 'Medio' 'Hardware-Accelerated GPU Scheduling ativo (reduz overhead de CPU em jogos modernos).' ''))
} else {
    [void]$gpuChecks.Add((New-Check 'hags' 'Agendamento GPU (HAGS)' 'Desativado' 'warn' 'Medio' 'HAGS está desligado (recomendado em Windows 10/11 com GPUs modernas).' 'Configurações -> Tela -> Gráficos -> Configurações padrão -> ative Agendamento de GPU acelerado por hardware.'))
}

$activeDisplays = @($gpus | Where-Object { $_.CurrentRefreshRate -gt 0 })
$monSummary = 'Não detectado'
if ($activeDisplays.Count -gt 0) {
    $d = $activeDisplays | Sort-Object CurrentRefreshRate -Descending | Select-Object -First 1
    $hz = [int]$d.CurrentRefreshRate
    $monSummary = "$($d.CurrentHorizontalResolution)x$($d.CurrentVerticalResolution) @ ${hz}Hz"
    [void]$gpuChecks.Add((New-Check 'mon_hz' 'Taxa de Atualização Principal' $monSummary 'info' 'Baixo' 'Informação do monitor atual — não reduz sua nota.' ''))
}

# List all connected monitors neutrally (info only — zero score penalty)
Add-Type -AssemblyName System.Windows.Forms
$screenInfos = New-Object System.Collections.Generic.List[object]
$wmiMonNames = @()
try {
    $wmiMonNames = @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.UserFriendlyName) { ([System.Text.Encoding]::ASCII.GetString($_.UserFriendlyName) -replace "`0", '').Trim() } else { '' }
    })
} catch {}
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class PcPulseDisp {
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Ansi)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public int dmFields, dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
    }
    [DllImport("user32.dll", CharSet=CharSet.Ansi)]
    public static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);
    public static int GetHz(string dev) {
        DEVMODE dm = new DEVMODE();
        dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        if (EnumDisplaySettings(dev, -1, ref dm)) return dm.dmDisplayFrequency;
        return 0;
    }
}
"@
$scrIdx = 0
foreach ($scr in [System.Windows.Forms.Screen]::AllScreens) {
    $shz = [PcPulseDisp]::GetHz($scr.DeviceName)
    $mName = if ($scrIdx -lt $wmiMonNames.Count -and $wmiMonNames[$scrIdx]) { $wmiMonNames[$scrIdx] } else { "Monitor $($scrIdx + 1)" }
    $scrIdx++
    if ($shz -gt 0) {
        [void]$screenInfos.Add([ordered]@{
            name       = $mName
            width      = [int]$scr.Bounds.Width
            height     = [int]$scr.Bounds.Height
            resolution = "$($scr.Bounds.Width)x$($scr.Bounds.Height)"
            hz         = [int]$shz
            primary    = [bool]$scr.Primary
        })
    }
}
if ($screenInfos.Count -gt 1) {
    $sortedScreens = @($screenInfos | Sort-Object { $_.hz } -Descending)
    $hzList = ($sortedScreens | ForEach-Object { "$($_.hz)Hz" }) -join ' + '
    $monDetails = ($sortedScreens | ForEach-Object {
        $tag = if ($_.primary) { 'Principal' } else { 'Secundário' }
        "$($_.name): $($_.width)x$($_.height) @ $($_.hz)Hz ($tag)"
    }) -join ' · '
    [void]$gpuChecks.Add((New-Check 'mon_mixed' 'Monitores Detectados' $hzList 'info' 'Baixo' $monDetails ''))
}

$dxGlobal = [string](Get-ItemProperty 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' -ErrorAction SilentlyContinue).DirectXUserGlobalSettings
if ($dxGlobal -match 'AutoHDREnable=0') {
    [void]$gpuChecks.Add((New-Check 'autohdr' 'Auto HDR Global' 'Desativado' 'ok' 'Baixo' 'Evita overhead extra de HDR automático em jogos SDR.' ''))
} elseif ($dxGlobal -match 'AutoHDREnable=1') {
    [void]$gpuChecks.Add((New-Check 'autohdr' 'Auto HDR Global' 'Ativado' 'warn' 'Baixo' 'Auto HDR global está ligado mesmo para jogos competitivos SDR.' 'Desative Auto HDR em Configurações -> Sistema -> Tela -> Gráficos.'))
} else {
    [void]$gpuChecks.Add((New-Check 'autohdr' 'Auto HDR Global' 'Padrão' 'ok' 'Baixo' 'Não forçado globalmente.' ''))
}

if ([int]$os.BuildNumber -ge 22000) {
    if ($dxGlobal -match 'SwapEffectUpgradeEnable=1') {
        [void]$gpuChecks.Add((New-Check 'windowed_opt' 'Otimização Jogos em Janela' 'Ativada' 'ok' 'Baixo' 'SwapEffectUpgrade ativo no Windows 11 para menor latência em modo janela/sem bordas.' ''))
    } else {
        [void]$gpuChecks.Add((New-Check 'windowed_opt' 'Otimização Jogos em Janela' 'Desativada' 'warn' 'Baixo' 'No Windows 11, essa opção reduz input lag em jogos em modo janela sem bordas.' 'Configurações -> Tela -> Gráficos -> Configurações padrão -> ligue Otimizações para jogos em janela.'))
    }
}

$gpuErrs = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='nvlddmkm','amdwddmg','amdkmdag'; Id=14,153,4101; StartTime=(Get-Date).AddDays(-7)} -ErrorAction SilentlyContinue).Count
if ($gpuErrs -eq 0) {
    [void]$gpuChecks.Add((New-Check 'gpu_errs' 'Estabilidade Driver Vídeo (7d)' '0 erros críticos' 'ok' 'Alto' 'Nenhum crash/reset do driver de vídeo nos últimos 7 dias.' ''))
} else {
    [void]$gpuChecks.Add((New-Check 'gpu_errs' 'Estabilidade Driver Vídeo (7d)' "$gpuErrs evento(s)" 'warn' 'Alto' 'Houve reset/erro do driver de vídeo recentemente.' 'Considere reinstalação limpa do driver usando DDU em modo de segurança.'))
}

[void]$categories.Add([ordered]@{ id='gpu_display'; title='GPU & Monitor'; icon='gpu'; checks=$gpuChecks })

# ==========================================================
# 3. WINDOWS & LATÊNCIA
# ==========================================================
$winChecks = New-Object System.Collections.Generic.List[object]

$uptimeH = [math]::Round(((Get-Date) - $bootTime).TotalHours, 1)
$osShort = "$($os.Caption -replace 'Microsoft ','') (Build $($os.BuildNumber))"
if ($uptimeH -le 72) {
    [void]$winChecks.Add((New-Check 'win_uptime' 'Sistema & Tempo Ligado' "Uptime ${uptimeH}h" 'ok' 'Baixo' "$osShort." ''))
} else {
    [void]$winChecks.Add((New-Check 'win_uptime' 'Sistema & Tempo Ligado' "Uptime ${uptimeH}h" 'warn' 'Baixo' "$osShort está há mais de 3 dias sem reiniciar." 'Reinicie o PC para limpar memória e drivers em kernel.'))
}

$sb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State').UEFISecureBootEnabled
if ($sb -eq 1) {
    [void]$winChecks.Add((New-Check 'sec_boot' 'Secure Boot' 'Ativo' 'ok' 'Alto' 'Compatível com Riot Vanguard e anti-cheats modernos.' ''))
} else {
    [void]$winChecks.Add((New-Check 'sec_boot' 'Secure Boot' 'Desativado' 'action' 'Alto' 'Anti-cheats no Windows 11 (ex.: VALORANT/Vanguard) exigem Secure Boot.' 'Ative Secure Boot na BIOS (em modo UEFI).'))
}

$dg = Get-CimInstance -ClassName Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard
$vbsStatus = [int]$dg.VirtualizationBasedSecurityStatus
$hvciRun = ($dg.SecurityServicesRunning -join ',')
if ($vbsStatus -eq 0) {
    [void]$winChecks.Add((New-Check 'vbs' 'VBS / Hypervisor (Isolamento)' 'OFF (Modo Jogo)' 'ok' 'Alto' 'Sem camada de virtualização penalizando latência de memória e FPS.' ''))
} else {
    [void]$winChecks.Add((New-Check 'vbs' 'VBS / Hypervisor (Isolamento)' "ATIVO (Status=$vbsStatus)" 'action' 'Alto' "Hypervisor/VBS está ligado (HVCI=$hvciRun). Costuma custar 15-60 FPS em jogos CPU-bound." 'Use o botão Hyper-V OFF (pede reinício). Se usar Docker depois, basta religar.' 'hyperv_off'))
}

$scheme = (powercfg /getactivescheme) -join ' '
if ($scheme -match '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c|e9a42b02-d5df-448d-aa00-03f14749eb61') {
    [void]$winChecks.Add((New-Check 'power' 'Plano de Energia' 'Alto / Máximo Desempenho' 'ok' 'Medio' 'PCIe ASPM e Suspensão Seletiva USB ficam desativados na tomada.' ''))
} elseif ($scheme -match 'a1841308-58a2-4616-8994-129004400668') {
    [void]$winChecks.Add((New-Check 'power' 'Plano de Energia' 'Economia de Energia' 'action' 'Alto' 'Plano Economia de Energia derruba clocks da CPU e causa stutters graves em jogos!' 'Ative Alto desempenho em Painel de Controle -> Opções de Energia (ou aba Apps & Limpeza).' 'goto_apps'))
} else {
    $schemeLabel = if ($scheme -match '\(([^)]+)\)') { $matches[1] } else { 'Outro' }
    [void]$winChecks.Add((New-Check 'power' 'Plano de Energia' $schemeLabel 'warn' 'Medio' 'Planos equilibrados podem ativar PCIe ASPM e Suspensão USB, causando engasgos.' 'Ative Alto desempenho na aba Apps & Limpeza.' 'goto_apps'))
}

$mmcss = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
$games = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games'
$netThr = [int64]$mmcss.NetworkThrottlingIndex
$netThrOk = ($netThr -eq 4294967295) -or ($netThr -eq -1)
$mmcssOk = $netThrOk -and ([int]$mmcss.SystemResponsiveness -le 10) -and ([int]$games.Priority -ge 6) -and ($games.'Scheduling Category' -eq 'High') -and ($games.'SFIO Priority' -eq 'High')
if ($mmcssOk) {
    [void]$winChecks.Add((New-Check 'mmcss' 'Prioridade Gaming (MMCSS)' 'Otimizado (High)' 'ok' 'Medio' "NetThrottle=OFF | SysResp=$($mmcss.SystemResponsiveness) | Prio=$($games.Priority) | Sched=High | SFIO=High." ''))
} else {
    [void]$winChecks.Add((New-Check 'mmcss' 'Prioridade Gaming (MMCSS)' 'Padrão do Windows' 'action' 'Medio' "SysResp=$($mmcss.SystemResponsiveness), Priority=$($games.Priority), Sched=$($games.'Scheduling Category')." 'Clique em Otimizar Windows 11 (Admin, sem reiniciar).' 'win11'))
}

$ptOff = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling').PowerThrottlingOff
if ($ptOff -eq 1) {
    [void]$winChecks.Add((New-Check 'pwr_throttle' 'Power Throttling' 'Desativado' 'ok' 'Medio' 'Windows não estrangula processos em busca de economia de energia.' ''))
} else {
    [void]$winChecks.Add((New-Check 'pwr_throttle' 'Power Throttling' 'Padrão (Ativo)' 'action' 'Medio' 'Pode reduzir clock de processos em background/jogos.' 'Clique em Otimizar Windows 11 (Admin, sem reiniciar).' 'win11'))
}

$gameDvr = (Get-ItemProperty 'HKCU:\System\GameConfigStore').GameDVR_Enabled
$gameMode = (Get-ItemProperty 'HKCU:\Software\Microsoft\GameBar').AutoGameModeEnabled
if ($gameDvr -eq 0) {
    [void]$winChecks.Add((New-Check 'gamedvr' 'GameDVR (Captura Windows)' 'Desativado' 'ok' 'Medio' 'Nenhuma captura nativa do Xbox Game Bar rodando em 2º plano.' ''))
} else {
    [void]$winChecks.Add((New-Check 'gamedvr' 'GameDVR (Captura Windows)' 'Ativado' 'warn' 'Medio' 'Captura em segundo plano do Windows pode causar quedas de FPS e input lag.' 'Desative em Configurações -> Jogos -> Capturas.'))
}
if ($gameMode -eq 1) {
    [void]$winChecks.Add((New-Check 'game_mode' 'Modo de Jogo (Windows)' 'Ativado' 'ok' 'Baixo' 'Windows prioriza o jogo aberto e reduz tarefas de atualização durante a partida.' ''))
} else {
    [void]$winChecks.Add((New-Check 'game_mode' 'Modo de Jogo (Windows)' 'Desativado' 'warn' 'Baixo' 'Ativar o Modo de Jogo ajuda a segurar processos de fundo durante partidas.' 'Configurações -> Jogos -> Modo de Jogo = Ligado.'))
}

# Fast Startup
$fastStart = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -ErrorAction SilentlyContinue).HiberbootEnabled
if ($fastStart -eq 1) {
    [void]$winChecks.Add((New-Check 'fast_startup' 'Inicialização Rápida' 'Ativa' 'warn' 'Baixo' 'Com ela ativa, "Desligar" hiberna o kernel em vez de reiniciar drivers de verdade.' 'Opcional: desative em Opções de Energia -> Escolher a função dos botões de energia.'))
} else {
    [void]$winChecks.Add((New-Check 'fast_startup' 'Inicialização Rápida' 'Desativada' 'ok' 'Baixo' 'Desligar faz ciclo limpo de kernel e drivers.' ''))
}

# Pending Windows Reboot
$rebootPending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
if ($rebootPending) {
    [void]$winChecks.Add((New-Check 'win_reboot_pending' 'Reinício Pendente (Update)' 'Pendente' 'warn' 'Medio' 'Windows Update aguardando reinício pode segurar CPU/serviços em 2º plano.' 'Reinicie o PC quando terminar de jogar para concluir as atualizações.'))
} else {
    [void]$winChecks.Add((New-Check 'win_reboot_pending' 'Reinício Pendente (Update)' 'Nenhum' 'ok' 'Baixo' 'Sem atualizações travadas aguardando reinício.' ''))
}

# Startup bloat count
$startupNames = New-Object System.Collections.Generic.List[string]
foreach ($rp in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run')) {
    if (Test-Path $rp) {
        $props = (Get-ItemProperty $rp -ErrorAction SilentlyContinue).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' }
        foreach ($pr in $props) { [void]$startupNames.Add([string]$pr.Name) }
    }
}
foreach ($sf in @("$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup","$env:PROGRAMDATA\Microsoft\Windows\Start Menu\Programs\Startup")) {
    if (Test-Path $sf) {
        foreach ($f in (Get-ChildItem $sf -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' })) {
            [void]$startupNames.Add($f.BaseName)
        }
    }
}
$startupUnique = @($startupNames | Select-Object -Unique)
$startupCount = $startupUnique.Count
$startupPreview = ($startupUnique | Select-Object -First 8) -join ', '
if ($startupCount -le 8) {
    [void]$winChecks.Add((New-Check 'startup_bloat' 'Programas na Inicialização' "$startupCount itens" 'ok' 'Medio' "Lista enxuta: $startupPreview." ''))
} elseif ($startupCount -le 14) {
    [void]$winChecks.Add((New-Check 'startup_bloat' 'Programas na Inicialização' "$startupCount itens" 'warn' 'Medio' "Principais: $startupPreview." 'Desative o que não usa no Gerenciador de Tarefas -> Aplicativos de inicialização.'))
} else {
    [void]$winChecks.Add((New-Check 'startup_bloat' 'Programas na Inicialização' "$startupCount itens" 'action' 'Medio' "Muitos apps iniciando com o Windows: $startupPreview." 'Revise e desative itens desnecessários no Gerenciador de Tarefas -> Inicialização.'))
}

# Third-party Antivirus check
$avList = @()
try {
    $avList = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue | Select-Object -ExpandProperty displayName | Select-Object -Unique)
} catch {}
$avDisplay = if ($avList.Count -gt 0) { $avList -join ', ' } else { 'Windows Defender' }
$heavyAv = @($avList | Where-Object { $_ -match 'McAfee|Avast|AVG|Norton|Kaspersky|Bitdefender|TotalAV|Avira' })
if ($heavyAv.Count -gt 0) {
    [void]$winChecks.Add((New-Check 'antivirus_3p' 'Antivírus Ativo' ($heavyAv -join ', ') 'warn' 'Medio' 'Antivírus pesados de terceiros costumam gerar micro-stutters e alto uso de CPU/disco em jogos.' 'Considere usar apenas o Windows Defender nativo ou adicionar a pasta dos jogos nas exclusões.'))
} else {
    [void]$winChecks.Add((New-Check 'antivirus_3p' 'Antivírus Ativo' $avDisplay 'ok' 'Medio' 'Proteção leve e integrada ao Windows.' ''))
}

$xboxSvc = Get-CimInstance Win32_Service -Filter "Name='XboxService'"
$giSvc = Get-CimInstance Win32_Service -Filter "Name='GameInputRedistService'"
if ($xboxSvc -and $giSvc -and ($xboxSvc.StartMode -eq 'Auto' -or $xboxSvc.State -eq 'Running')) {
    [void]$winChecks.Add((New-Check 'gameinput' 'Conflito GameInput Duplicado' 'XboxService + GameInput' 'action' 'Alto' 'Duas cópias do Microsoft GameInput ativas podem causar stutter ao mexer o mouse.' 'Clique em Otimizar Windows 11 para colocar XboxService em Manual.' 'win11'))
} else {
    [void]$winChecks.Add((New-Check 'gameinput' 'Microsoft GameInput' 'Sem conflito' 'ok' 'Alto' 'Nenhuma duplicidade ativa detectada.' ''))
}

$haxmDrv = Get-CimInstance Win32_SystemDriver -Filter "Name='IntelHaxm'"
if ($haxmDrv -and $haxmDrv.StartMode -ne 'Disabled') {
    [void]$winChecks.Add((New-Check 'haxm' 'Serviço IntelHaxm' "Ativo ($($haxmDrv.StartMode))" 'warn' 'Baixo' 'Driver legado de emulador Android que costuma gerar erros no boot.' 'Clique em Otimizar Windows 11 para desativar.' 'win11'))
} else {
    [void]$winChecks.Add((New-Check 'haxm' 'Serviço IntelHaxm' 'OK (Inativo)' 'ok' 'Baixo' 'Sem erro de driver legado no boot.' ''))
}

$mouseSpd = [string](Get-ItemProperty 'HKCU:\Control Panel\Mouse').MouseSpeed
if ($mouseSpd -eq '0') {
    [void]$winChecks.Add((New-Check 'mouse_acc' 'Aceleração do Mouse' 'Desativada (1:1)' 'ok' 'Medio' 'Precisão de mira consistente sem curva artificial do Windows.' ''))
} else {
    [void]$winChecks.Add((New-Check 'mouse_acc' 'Aceleração do Mouse' 'Ativada' 'warn' 'Medio' 'A opção "Aprimorar precisão do ponteiro" atrapalha memória muscular em FPS.' 'Desative em Opções Adicionais do Mouse -> Opções do Ponteiro.'))
}

[void]$categories.Add([ordered]@{ id='windows'; title='Windows & Latência'; icon='shield'; checks=$winChecks })

# ==========================================================
# 4. ARMAZENAMENTO & SSDs
# ==========================================================
$stoChecks = New-Object System.Collections.Generic.List[object]

$trimOut = (fsutil behavior query DisableDeleteNotify) -join ' '
if ($trimOut -match 'DisableDeleteNotify\s*=\s*0') {
    [void]$stoChecks.Add((New-Check 'ssd_trim' 'TRIM dos SSDs' 'Ativo' 'ok' 'Medio' 'Mantém velocidade de escrita e vida útil dos SSDs/NVMe.' ''))
} else {
    [void]$stoChecks.Add((New-Check 'ssd_trim' 'TRIM dos SSDs' 'Desativado' 'warn' 'Medio' 'SSDs sem TRIM podem perder performance com o tempo.' 'Ative como Admin: fsutil behavior set DisableDeleteNotify 0'))
}

$disks = @(Get-PhysicalDisk)
$badDisks = @($disks | Where-Object { $_.HealthStatus -ne 'Healthy' })
if ($badDisks.Count -eq 0 -and $disks.Count -gt 0) {
    $nvmeCount = @($disks | Where-Object { $_.BusType -eq 'NVMe' }).Count
    [void]$stoChecks.Add((New-Check 'disk_health' 'Saúde dos Discos' "$($disks.Count) disco(s) Healthy ($nvmeCount NVMe)" 'ok' 'Alto' (($disks | ForEach-Object { "$($_.FriendlyName) [$($_.BusType)]" }) -join ' · ') ''))
} elseif ($badDisks.Count -gt 0) {
    [void]$stoChecks.Add((New-Check 'disk_health' 'Saúde dos Discos' "$($badDisks.Count) alerta(s)" 'action' 'Alto' (($badDisks | ForEach-Object { "$($_.FriendlyName): $($_.HealthStatus)" }) -join ', ') 'Faça backup imediatamente e cheque S.M.A.R.T. do disco.'))
}

$fixedVols = @(Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size -gt 0 })
foreach ($v in $fixedVols) {
    $pct = [math]::Round(($v.SizeRemaining / $v.Size) * 100, 1)
    $freeGB = [math]::Round($v.SizeRemaining / 1GB, 1)
    $totGB = [math]::Round($v.Size / 1GB, 0)
    $st = if ($pct -ge 15) { 'ok' } elseif ($pct -ge 8) { 'warn' } else { 'action' }
    $fx = if ($st -ne 'ok') { "Libere espaço em $($v.DriveLetter): para manter pelo menos 15% livre (SSDs perdem velocidade cheios)." } else { '' }
    [void]$stoChecks.Add((New-Check "vol_$($v.DriveLetter)" "Volume $($v.DriveLetter):" "$freeGB GB livres ($pct%)" $st 'Medio' "Total: $totGB GB · $($v.FileSystemLabel)" $fx))
}

$pf = Get-CimInstance Win32_PageFileUsage | Select-Object -First 1
if ($pf) {
    [void]$stoChecks.Add((New-Check 'pagefile' 'Arquivo de Paginação' $pf.Name 'ok' 'Baixo' "Alocado: $($pf.AllocatedBaseSize) MB | Uso atual: $($pf.CurrentUsage) MB." ''))
}

# Temp folder size check
$tempBytes = 0L
try {
    $tempFiles = @(Get-ChildItem -LiteralPath $env:TEMP -File -ErrorAction SilentlyContinue)
    foreach ($tf in $tempFiles) { $tempBytes += $tf.Length }
    $tempDirs = @(Get-ChildItem -LiteralPath $env:TEMP -Directory -ErrorAction SilentlyContinue | Select-Object -First 60)
    foreach ($td in $tempDirs) {
        foreach ($tf in (Get-ChildItem -LiteralPath $td.FullName -File -ErrorAction SilentlyContinue)) {
            $tempBytes += $tf.Length
        }
    }
} catch {}
$tempMb = [int][math]::Round($tempBytes / 1MB, 0)
if ($tempMb -ge 2048) {
    [void]$stoChecks.Add((New-Check 'temp_size' 'Arquivos Temporários (%TEMP%)' "$tempMb MB" 'warn' 'Baixo' 'Pasta temporária acumulou bastante lixo (> 2 GB).' 'Clique em Limpar %TEMP% (sem Admin).' 'clean_temp'))
} else {
    [void]$stoChecks.Add((New-Check 'temp_size' 'Arquivos Temporários (%TEMP%)' "$tempMb MB" 'ok' 'Baixo' 'Tamanho saudável de arquivos temporários.' ''))
}

[void]$categories.Add([ordered]@{ id='storage'; title='Armazenamento & SSDs'; icon='disk'; checks=$stoChecks })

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

# ==========================================================
# GAMES MODULE (SEPARATED FROM GLOBAL PC SCORE)
# ==========================================================
$valGameChecks = New-Object System.Collections.Generic.List[object]
$cs2GameChecks = New-Object System.Collections.Generic.List[object]
$lolGameChecks = New-Object System.Collections.Generic.List[object]
$mcGameChecks  = New-Object System.Collections.Generic.List[object]

$invCulture = [System.Globalization.CultureInfo]::InvariantCulture

$valCfgDir = "$env:LOCALAPPDATA\VALORANT\Saved\Config"
$valInstalled = Test-Path $valCfgDir
$valConfig = $null
$valSessions = New-Object System.Collections.Generic.List[object]

if ($valInstalled) {
    $valIni = Get-ChildItem $valCfgDir -Recurse -Filter 'RiotUserSettings.ini' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($valIni) {
        $iniTxt = Get-Content -LiteralPath $valIni.FullName -Raw
        $fpsLimitStr = 'Ilimitado'
        $isCapped = $false
        if ($iniTxt -match 'LimitFramerateAlways=True') {
            $isCapped = $true
            $capVal = if ($iniTxt -match 'MaxFramerateAlways=([\d\.]+)') { $matches[1] } else { '?' }
            $fpsLimitStr = "Travado em $capVal"
            [void]$valGameChecks.Add((New-GameCheck 'val_cap' 'Limite de FPS' $fpsLimitStr 'warn' 'Alto' 'O jogo não passa do limite configurado, aumentando a latência.' 'VALORANT -> Vídeo -> Limitar FPS Sempre = Desligado.'))
        } else {
            [void]$valGameChecks.Add((New-GameCheck 'val_cap' 'Limite de FPS' 'Ilimitado' 'ok' 'Alto' 'FPS liberado para máxima fluidez e menor latência.' ''))
        }
        $rawInputOn = ($iniTxt -match 'RawInputBuffer=True')
        if ($rawInputOn) {
            [void]$valGameChecks.Add((New-GameCheck 'val_raw' 'Raw Input Buffer' 'Ligado' 'ok' 'Medio' 'Reduz uso de CPU ao mover mouses de alto polling rate (1000Hz+).' ''))
        } else {
            [void]$valGameChecks.Add((New-GameCheck 'val_raw' 'Raw Input Buffer' 'Desligado' 'warn' 'Medio' 'Pode gerar overhead de CPU em movimentos rápidos.' 'VALORANT -> Geral -> Mouse -> ligar Buffer de Entrada Bruta.'))
        }
        $reflexStr = 'Padrão'
        if ($iniTxt -match 'NvidiaReflex=(\w+)') { $reflexStr = $matches[1] }
        elseif ($iniTxt -match 'LatencyFlashIndicator=True') { $reflexStr = 'Reflex ativo' }
        if ($hasNvidia) {
            if ($reflexStr -match '^(On|OnPlusBoost|Reflex ativo)$') {
                [void]$valGameChecks.Add((New-GameCheck 'val_reflex' 'NVIDIA Reflex' $reflexStr 'ok' 'Medio' 'Fila de renderização reduzida para menor input lag.' ''))
            } elseif ($reflexStr -eq 'Off') {
                [void]$valGameChecks.Add((New-GameCheck 'val_reflex' 'NVIDIA Reflex' 'Desligado' 'warn' 'Medio' 'Reflex reduz latência entre clique e quadro exibido em GPUs NVIDIA.' 'VALORANT -> Vídeo -> Geral -> NVIDIA Reflex Baixa Latência = Ligado (ou + Boost).'))
            } else {
                [void]$valGameChecks.Add((New-GameCheck 'val_reflex' 'NVIDIA Reflex' $reflexStr 'info' 'Baixo' 'Valor não especificado explicitamente no arquivo INI.' 'Confira em VALORANT -> Vídeo -> Geral -> NVIDIA Reflex Baixa Latência.'))
            }
        }
        $valConfig = [ordered]@{
            fpsLimit       = $fpsLimitStr
            isCapped       = $isCapped
            rawInputBuffer = [bool]$rawInputOn
            reflex         = $reflexStr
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
            $fpsList = @()
            $gpuMsList = @()
            $sysCpuList = @()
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
                if ($sumF -gt 0) {
                    $fpsList += [math]::Round($sumF / $secs, 0)
                    $totalF += $sumF
                }
                foreach ($pline in $b.Context.PostContext) {
                    if ($pline -match 'GPU Time\(mean\):\s*([\d\.]+)') { $gpuMsList += [double]$matches[1] }
                    if ($pline -match 'System CPU Util\(mean\):\s*([\d\.]+)') { $sysCpuList += [double]$matches[1] }
                }
            }
            if ($fpsList.Count -gt 0) {
                $sAvg = [int][math]::Round(($fpsList | Measure-Object -Average).Average, 0)
                $sMin = [int](($fpsList | Measure-Object -Minimum).Minimum)
                $sMax = [int](($fpsList | Measure-Object -Maximum).Maximum)
                $sPct240 = if ($totalF -gt 0) { [math]::Round((($over240 + $over300 + $over360) / $totalF) * 100, 1) } else { 0 }
                $sPct300 = if ($totalF -gt 0) { [math]::Round((($over300 + $over360) / $totalF) * 100, 1) } else { 0 }
                $sPct360 = if ($totalF -gt 0) { [math]::Round(($over360 / $totalF) * 100, 1) } else { 0 }
                $sGpuMs = if ($gpuMsList.Count -gt 0) { [math]::Round(($gpuMsList | Measure-Object -Average).Average, 1) } else { 0 }
                $sSysCpu = if ($sysCpuList.Count -gt 0) { [int][math]::Round(($sysCpuList | Measure-Object -Average).Average, 0) } else { 0 }
                [void]$valSessions.Add([ordered]@{
                    date      = $lf.LastWriteTime.ToString('dd/MM/yyyy HH:mm')
                    shortDate = $lf.LastWriteTime.ToString('dd/MM HH:mm')
                    fileName  = $lf.Name
                    rounds    = $fpsList.Count
                    avgFps    = $sAvg
                    minFps    = $sMin
                    maxFps    = $sMax
                    pct240    = $sPct240
                    pct300    = $sPct300
                    pct360    = $sPct360
                    avgGpuMs  = $sGpuMs
                    avgSysCpu = $sSysCpu
                })
            }
        }
    }
}

# Detect installed games (Riot, Steam, Epic) — read-only & fast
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
if ($valInstalled) { Add-DetectedGame 'VALORANT' 'Riot Games' }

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
foreach ($sd in $steamDirs) {
    foreach ($acf in (Get-ChildItem $sd -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue)) {
        $acfTxt = Get-Content -LiteralPath $acf.FullName -Raw -ErrorAction SilentlyContinue
        if ($acfTxt -match '"name"\s+"([^"]+)"') {
            Add-DetectedGame $matches[1] 'Steam'
        }
    }
}

# ---- Counter-Strike 2 (CS2) ----
$cs2Installed = $false
$cs2GameDirs = New-Object System.Collections.Generic.List[string]
foreach ($sd in $steamDirs) {
    $cand = Join-Path $sd 'common\Counter-Strike Global Offensive'
    if (Test-Path $cand) {
        $cs2Installed = $true
        [void]$cs2GameDirs.Add($cand)
    }
}
$cs2CfgFiles = @()
if (Test-Path 'C:\Program Files (x86)\Steam\userdata') {
    $cs2CfgFiles = @(Get-ChildItem 'C:\Program Files (x86)\Steam\userdata' -Recurse -Filter 'cs2_video.txt' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    if ($cs2CfgFiles.Count -gt 0) { $cs2Installed = $true }
}
$cs2Issues = New-Object System.Collections.Generic.List[string]
$cs2Sessions = New-Object System.Collections.Generic.List[object]
$cs2Res = 'Padrão'
$cs2Mode = 'Desconhecido'
$cs2Vsync = $false
$cs2Msaa = 'Padrão'
$cs2Reflex = 'Padrão'
$cs2FpsMax = 'Padrão'
$cs2FpsMaxNum = 0
if ($cs2CfgFiles.Count -gt 0) {
    $cs2VidPath = $cs2CfgFiles[0].FullName
    $cs2VidTxt = Get-Content -LiteralPath $cs2VidPath -Raw -ErrorAction SilentlyContinue
    if ($cs2VidTxt -match '"setting\.defaultres"\s+"(\d+)"' -and $cs2VidTxt -match '"setting\.defaultresheight"\s+"(\d+)"') {
        $rw = ([regex]::Match($cs2VidTxt, '"setting\.defaultres"\s+"(\d+)"')).Groups[1].Value
        $rh = ([regex]::Match($cs2VidTxt, '"setting\.defaultresheight"\s+"(\d+)"')).Groups[1].Value
        $cs2Res = "${rw}x${rh}"
    }
    if ($cs2VidTxt -match '"setting\.mat_vsync"\s+"1"') {
        $cs2Vsync = $true
        [void]$cs2Issues.Add('VSync ligado — gera input lag alto no CS2. Desative em Vídeo -> Esperar Sincronização Vertical.')
        [void]$cs2GameChecks.Add((New-GameCheck 'cs2_vsync' 'VSync' 'Ligado' 'action' 'Alto' 'Sincronização vertical ativa adiciona atraso de resposta no CS2.' 'CS2 -> Configurações de Vídeo -> Esperar Sincronização Vertical = Desativado.'))
    } else {
        [void]$cs2GameChecks.Add((New-GameCheck 'cs2_vsync' 'VSync' 'Desligado' 'ok' 'Alto' 'Sem atraso de sincronização vertical.' ''))
    }
    if ($cs2VidTxt -match '"setting\.fullscreen"\s+"1"') {
        $cs2Mode = 'Tela Cheia Exclusiva'
        [void]$cs2GameChecks.Add((New-GameCheck 'cs2_mode' 'Modo de Tela' $cs2Mode 'ok' 'Medio' 'Menor latência e melhor entrega de frames.' ''))
    } elseif ($cs2VidTxt -match '"setting\.coop_fullscreen"\s+"1"') {
        $cs2Mode = 'Tela Cheia em Janela'
        [void]$cs2Issues.Add('Rodando em Tela Cheia em Janela — Tela Cheia Exclusiva costuma dar menor latência.')
        [void]$cs2GameChecks.Add((New-GameCheck 'cs2_mode' 'Modo de Tela' $cs2Mode 'warn' 'Medio' 'Tela Cheia Exclusiva costuma dar menor input lag no CS2.' 'CS2 -> Vídeo -> Modo de Exibição = Tela Cheia.'))
    } else {
        $cs2Mode = 'Janela'
        [void]$cs2Issues.Add('Rodando em modo Janela — prefira Tela Cheia Exclusiva para melhor performance.')
        [void]$cs2GameChecks.Add((New-GameCheck 'cs2_mode' 'Modo de Tela' $cs2Mode 'warn' 'Medio' 'Modo Janela adiciona overhead do compositor do Windows.' 'CS2 -> Vídeo -> Modo de Exibição = Tela Cheia.'))
    }
    if ($cs2VidTxt -match '"setting\.msaa_samples"\s+"(\d+)"') {
        $mv = [int]$matches[1]
        $cs2Msaa = if ($mv -eq 0) { 'Desativado' } else { "${mv}x" }
    }
    if ($cs2VidTxt -match '"setting\.r_low_latency"\s+"(\d+)"') {
        $lv = $matches[1]
        $cs2Reflex = switch ($lv) { '1' { 'Ligado' } '2' { 'Ligado + Boost' } '0' { 'Desligado' } default { 'Padrão' } }
        if ($hasNvidia) {
            if ($lv -eq '0') {
                [void]$cs2Issues.Add('NVIDIA Reflex desligado — ative em Vídeo Avançado para reduzir latência.')
                [void]$cs2GameChecks.Add((New-GameCheck 'cs2_reflex' 'NVIDIA Reflex' 'Desligado' 'warn' 'Medio' 'Reflex reduz a latência de sistema no CS2 em GPUs NVIDIA.' 'CS2 -> Vídeo Avançado -> NVIDIA Reflex Baixa Latência = Ligado (ou + Boost).'))
            } else {
                [void]$cs2GameChecks.Add((New-GameCheck 'cs2_reflex' 'NVIDIA Reflex' $cs2Reflex 'ok' 'Medio' 'Baixa latência ativa no CS2.' ''))
            }
        }
    }
    $cs2Dir = Split-Path -Parent $cs2VidPath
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
        [void]$cs2GameChecks.Add((New-GameCheck 'cs2_fpsmax' 'Limite fps_max' $cs2FpsMax 'ok' 'Medio' 'Sem limite baixo travando a fluidez no CS2.' ''))
    } elseif ($cs2FpsMaxNum -gt 0) {
        [void]$cs2GameChecks.Add((New-GameCheck 'cs2_fpsmax' 'Limite fps_max' $cs2FpsMax 'warn' 'Medio' 'fps_max abaixo de 300 pode limitar a resposta e estabilidade em monitores rápidos.' 'No console do CS2, use fps_max 0 (ilimitado) ou fps_max 400.'))
    }
}

# CS2 FPS telemetry parser (only exists if user enabled cl_showfps 4 in console)
try {
    $cs2CsvFiles = New-Object System.Collections.Generic.List[object]
    foreach ($gd in $cs2GameDirs) {
        $csgoDir = Join-Path $gd 'game\csgo'
        if (Test-Path $csgoDir) {
            foreach ($f in (Get-ChildItem -LiteralPath $csgoDir -Filter 'prof_*.csv' -File -ErrorAction SilentlyContinue)) {
                [void]$cs2CsvFiles.Add($f)
            }
        }
    }
    $cs2Recent = @($cs2CsvFiles | Sort-Object LastWriteTime -Descending | Select-Object -First 10)
    foreach ($cf in $cs2Recent) {
        try {
            $lines = Get-Content -LiteralPath $cf.FullName -TotalCount 5000 -ErrorAction SilentlyContinue
            if (-not $lines -or $lines.Count -lt 2) { continue }
            $header = [string]$lines[0]
            $delim = if ($header -match ';') { ';' } else { ',' }
            $cols = $header.Split($delim) | ForEach-Object { $_.Trim().Trim('"').ToLowerInvariant() }
            $fpsIdx = -1
            $msIdx = -1
            for ($ci = 0; $ci -lt $cols.Count; $ci++) {
                if ($fpsIdx -lt 0 -and $cols[$ci] -match 'fps|framerate') { $fpsIdx = $ci }
                if ($msIdx -lt 0 -and $cols[$ci] -match 'frametime|frame_time|frame_ms|\bms\b') { $msIdx = $ci }
            }
            if ($fpsIdx -lt 0 -and $msIdx -lt 0) { continue }
            $samples = New-Object System.Collections.Generic.List[double]
            for ($li = 1; $li -lt $lines.Count; $li++) {
                $row = ([string]$lines[$li]).Trim()
                if (-not $row) { continue }
                $parts = $row.Split($delim)
                $valNum = 0.0
                if ($fpsIdx -ge 0 -and $fpsIdx -lt $parts.Count) {
                    $rawS = $parts[$fpsIdx].Trim().Trim('"')
                    if ([double]::TryParse($rawS, [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$valNum) -and $valNum -gt 1 -and $valNum -lt 3000) {
                        [void]$samples.Add($valNum)
                    }
                } elseif ($msIdx -ge 0 -and $msIdx -lt $parts.Count) {
                    $rawS = $parts[$msIdx].Trim().Trim('"')
                    if ([double]::TryParse($rawS, [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$valNum) -and $valNum -gt 0.2 -and $valNum -lt 2000) {
                        [void]$samples.Add(1000.0 / $valNum)
                    }
                }
            }
            if ($samples.Count -ge 5) {
                $m = $samples | Measure-Object -Average -Minimum -Maximum
                $mapName = $cf.BaseName -replace '^prof_', ''
                [void]$cs2Sessions.Add([ordered]@{
                    date      = $cf.LastWriteTime.ToString('dd/MM/yyyy HH:mm')
                    shortDate = $cf.LastWriteTime.ToString('dd/MM HH:mm')
                    fileName  = $cf.Name
                    map       = $mapName
                    samples   = $samples.Count
                    avgFps    = [int][math]::Round($m.Average, 0)
                    minFps    = [int][math]::Round($m.Minimum, 0)
                    maxFps    = [int][math]::Round($m.Maximum, 0)
                })
            }
        } catch {}
    }
} catch {}

$cs2Info = [ordered]@{
    installed  = [bool]$cs2Installed
    res        = $cs2Res
    mode       = $cs2Mode
    vsync      = [bool]$cs2Vsync
    msaa       = $cs2Msaa
    reflex     = $cs2Reflex
    fpsMax     = $cs2FpsMax
    fpsSupport = 'manual_console'
    sessions   = $cs2Sessions.ToArray()
    issues     = $cs2Issues.ToArray()
}

# ---- League of Legends (LoL) ----
$lolDir = $null
foreach ($fv in $fixedVols) {
    $cand = "$($fv.DriveLetter):\Riot Games\League of Legends"
    if (Test-Path $cand) { $lolDir = $cand; break }
}
$lolInstalled = ($null -ne $lolDir)
$lolIssues = New-Object System.Collections.Generic.List[string]
$lolSessions = New-Object System.Collections.Generic.List[object]
$lolVsync = $false
$lolMode = 'Desconhecido'
$lolFrameCap = 'Padrão'
$lolDx9 = $false
$lolMatches = 0
if ($lolInstalled) {
    Add-DetectedGame 'League of Legends' 'Riot Games'
    $lolCfg = Join-Path $lolDir 'Config\game.cfg'
    if (Test-Path $lolCfg) {
        $lt = Get-Content -LiteralPath $lolCfg -Raw -ErrorAction SilentlyContinue
        if ($lt -match 'WaitForVerticalSync\s*=\s*1') {
            $lolVsync = $true
            [void]$lolIssues.Add('VSync ligado — pode gerar input lag no LoL. Desative em Vídeo -> Esperar Sincronização Vertical.')
            [void]$lolGameChecks.Add((New-GameCheck 'lol_vsync' 'VSync' 'Ligado' 'action' 'Alto' 'Sincronização vertical ativa adiciona latência no LoL.' 'LoL -> Vídeo -> desmarque Esperar Sincronização Vertical.'))
        } else {
            [void]$lolGameChecks.Add((New-GameCheck 'lol_vsync' 'VSync' 'Desligado' 'ok' 'Alto' 'Sem atraso de sincronização vertical.' ''))
        }
        if ($lt -match 'WindowMode\s*=\s*(\d+)') {
            $lolMode = switch ($matches[1]) { '0' { 'Tela Cheia' } '1' { 'Janela' } '2' { 'Sem Bordas' } default { 'Desconhecido' } }
            if ($matches[1] -eq '1') {
                [void]$lolGameChecks.Add((New-GameCheck 'lol_mode' 'Modo de Tela' $lolMode 'warn' 'Baixo' 'Modo Janela costuma ter pior frame pacing.' 'LoL -> Vídeo -> Modo de Janela = Tela Cheia ou Sem Bordas.'))
            } elseif ($matches[1] -eq '0' -or $matches[1] -eq '2') {
                [void]$lolGameChecks.Add((New-GameCheck 'lol_mode' 'Modo de Tela' $lolMode 'ok' 'Baixo' 'Modo adequado para boa resposta.' ''))
            }
        }
        if ($lt -match 'FrameCapType\s*=\s*(\d+)') {
            $fc = $matches[1]
            $lolFrameCap = switch ($fc) { '0' { 'Ilimitado' } '2' { 'Ilimitado' } '3' { '60 FPS' } '4' { '80 FPS' } '5' { '120 FPS' } '6' { '144 FPS' } '7' { '200 FPS' } '8' { '240 FPS' } default { "Tipo $fc" } }
            if ($fc -eq '0' -or $fc -eq '2' -or $fc -eq '6' -or $fc -eq '7' -or $fc -eq '8') {
                [void]$lolGameChecks.Add((New-GameCheck 'lol_cap' 'Limite de FPS' $lolFrameCap 'ok' 'Medio' 'Limite alto ou ilimitado para boa fluidez.' ''))
            } elseif ($fc -eq '3' -or $fc -eq '4') {
                [void]$lolGameChecks.Add((New-GameCheck 'lol_cap' 'Limite de FPS' $lolFrameCap 'warn' 'Medio' 'Limite de FPS baixo pode aumentar a latência visual em monitores rápidos.' 'LoL -> Vídeo -> Limite de FPS = Sem limite ou 144+.'))
            }
        }
        if ($lt -match 'PreferDX9LegacyMode\s*=\s*1') {
            $lolDx9 = $true
            [void]$lolIssues.Add('Modo DX9 Legado ativo — considere testar o modo DX11 padrão para melhor performance.')
            [void]$lolGameChecks.Add((New-GameCheck 'lol_dx9' 'Modo Gráfico' 'DX9 Legado' 'warn' 'Medio' 'DirectX 9 legado costuma ter menor desempenho em GPUs modernas.' 'LoL -> Cliente -> Jogo -> desative Modo DirectX 9 legado.'))
        } else {
            [void]$lolGameChecks.Add((New-GameCheck 'lol_dx9' 'Modo Gráfico' 'DX11 (Padrão)' 'ok' 'Medio' 'Usando renderizador moderno.' ''))
        }
    }

    # LoL FPS log parser (100% automatic from *_r3dlog.txt)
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

                $avgFrameMs = 0.0
                if ($tailTxt -match 'Average Frame Time:\s*([\d\.]+)') { [void][double]::TryParse($matches[1], [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$avgFrameMs) }
                $maxFrameMs = 0.0
                if ($tailTxt -match 'Max Frame Time:\s*([\d\.]+)') { [void][double]::TryParse($matches[1], [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$maxFrameMs) }
                $avgGpuMs = 0.0
                if ($tailTxt -match 'Ave GPU Frame Time:\s*([\d\.]+)') { [void][double]::TryParse($matches[1], [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$avgGpuMs) }

                $minFpsVal = 0
                $maxFpsVal = 0
                if ($tailTxt -match 'Histogram Buckets:\s*\[([^\]]+)\]' -and $tailTxt -match 'Frame Time Histogram:\s*\[([^\]]+)\]') {
                    $bMatch = [regex]::Match($tailTxt, 'Histogram Buckets:\s*\[([^\]]+)\]')
                    $hMatch = [regex]::Match($tailTxt, 'Frame Time Histogram:\s*\[([^\]]+)\]')
                    $bArr = $bMatch.Groups[1].Value.Split(',')
                    $hArr = $hMatch.Groups[1].Value.Split(',')
                    $nBins = [math]::Min($bArr.Count, $hArr.Count)
                    $buckets = @()
                    $counts = @()
                    $totalFrames = 0L
                    for ($bi = 0; $bi -lt $nBins; $bi++) {
                        $bv = 0.0; $cv = 0L
                        [void][double]::TryParse($bArr[$bi].Trim(), [System.Globalization.NumberStyles]::Float, $invCulture, [ref]$bv)
                        [void][int64]::TryParse($hArr[$bi].Trim(), [ref]$cv)
                        $buckets += $bv
                        $counts += $cv
                        $totalFrames += $cv
                    }
                    if ($totalFrames -gt 0) {
                        $cum = 0L
                        $p05Target = $totalFrames * 0.05
                        $p99Target = $totalFrames * 0.99
                        for ($bi = 0; $bi -lt $nBins; $bi++) {
                            $cum += $counts[$bi]
                            if ($maxFpsVal -eq 0 -and $cum -ge $p05Target -and $buckets[$bi] -gt 0.2 -and $buckets[$bi] -lt 1000) {
                                $maxFpsVal = [int][math]::Round(1000.0 / $buckets[$bi], 0)
                            }
                            if ($minFpsVal -eq 0 -and $cum -ge $p99Target -and $buckets[$bi] -gt 0.2 -and $buckets[$bi] -lt 5000) {
                                $minFpsVal = [math]::Max(1, [int][math]::Round(1000.0 / $buckets[$bi], 0))
                            }
                        }
                    }
                }
                if ($minFpsVal -eq 0) {
                    $denom = [math]::Max($maxFrameMs, $avgFrameMs)
                    if ($denom -gt 0) {
                        $minFpsVal = [math]::Max(1, [int][math]::Round(1000.0 / $denom, 0))
                    } else {
                        $minFpsVal = [int][math]::Round($avgFpsVal, 0)
                    }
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
    issues     = $lolIssues.ToArray()
}

# ---- Minecraft (Java & Bedrock) ----
$mcJavaDir = "$env:APPDATA\.minecraft"
$mcBedrockDir = "$env:LOCALAPPDATA\Packages\Microsoft.MinecraftUWP_8wekyb3d8bbwe"
$mcJava = Test-Path $mcJavaDir
$mcBedrock = Test-Path $mcBedrockDir
$mcInstalled = ($mcJava -or $mcBedrock)
$mcIssues = New-Object System.Collections.Generic.List[string]
$mcSessions = New-Object System.Collections.Generic.List[object]
$mcVsync = $false
$mcFullscreen = $false
$mcTelemetryOptIn = $false
$mcMaxFps = 'Padrão'
$mcMaxFpsNum = 0
$mcRenderDist = 0
$mcFullscreenRes = 'Padrão'
$mcMods = New-Object System.Collections.Generic.List[string]
$mcJvmRam = 'Padrão'
if ($mcJava) { Add-DetectedGame 'Minecraft (Java)' 'Minecraft Launcher' }
if ($mcBedrock) { Add-DetectedGame 'Minecraft (Bedrock)' 'Microsoft Store' }
if ($mcJava) {
    $mcOpt = Join-Path $mcJavaDir 'options.txt'
    if (Test-Path $mcOpt) {
        $mt = Get-Content -LiteralPath $mcOpt -Raw -ErrorAction SilentlyContinue
        if ($mt -match 'telemetryOptInExtra:true') { $mcTelemetryOptIn = $true }
        if ($mt -match 'enableVsync:true') {
            $mcVsync = $true
            [void]$mcIssues.Add('VSync ligado — pode travar o FPS e aumentar latência no Minecraft.')
            [void]$mcGameChecks.Add((New-GameCheck 'mc_vsync' 'VSync' 'Ligado' 'warn' 'Medio' 'Sincronização vertical pode limitar o FPS no Minecraft.' 'Minecraft -> Opções -> Gráficos -> Usar VSync = Não.'))
        } else {
            [void]$mcGameChecks.Add((New-GameCheck 'mc_vsync' 'VSync' 'Desligado' 'ok' 'Medio' 'FPS livre de travamento por VSync.' ''))
        }
        if ($mt -match 'fullscreen:true') { $mcFullscreen = $true }
        if ($mt -match 'maxFps:(\d+)') {
            $mcMaxFpsNum = [int]$matches[1]
            $mcMaxFps = if ($mcMaxFpsNum -ge 260) { 'Ilimitado' } else { "$mcMaxFpsNum FPS" }
            if ($mcMaxFpsNum -ge 144) {
                [void]$mcGameChecks.Add((New-GameCheck 'mc_maxfps' 'Max FPS' $mcMaxFps 'ok' 'Medio' 'Limite adequado para boa fluidez.' ''))
            } else {
                [void]$mcGameChecks.Add((New-GameCheck 'mc_maxfps' 'Max FPS' $mcMaxFps 'warn' 'Medio' 'Limite abaixo de 144 FPS reduz a fluidez em monitores rápidos.' 'Minecraft -> Opções -> Gráficos -> Taxa de quadros máx. = 144+ ou Ilimitado.'))
            }
        }
        if ($mt -match 'renderDistance:(\d+)') {
            $mcRenderDist = [int]$matches[1]
            if ($mcRenderDist -gt 16) {
                [void]$mcIssues.Add("Render Distance alto ($mcRenderDist chunks) — reduzir para 12-16 chunks melhora muito o FPS e 1% lows.")
                [void]$mcGameChecks.Add((New-GameCheck 'mc_render' 'Render Distance' "$mcRenderDist chunks" 'warn' 'Medio' 'Distância acima de 16 chunks pesa bastante na CPU e memória.' 'Reduza para 12-16 chunks em Opções -> Gráficos -> Alcance visual.'))
            } elseif ($mcRenderDist -gt 0) {
                [void]$mcGameChecks.Add((New-GameCheck 'mc_render' 'Render Distance' "$mcRenderDist chunks" 'ok' 'Medio' 'Distância equilibrada para FPS estável.' ''))
            }
        }
        if ($mt -match 'fullscreenResolution:([^\r\n]+)') {
            $mcFullscreenRes = $matches[1].Trim()
            if ($mcFullscreenRes -match '@(\d+)' -and [int]$matches[1] -le 75 -and $monSummary -match '@ (\d+)Hz' -and [int]$matches[1] -ge 120) {
                [void]$mcIssues.Add("Resolução de tela cheia configurada em $($mcFullscreenRes) (monitor principal suporta mais Hz).")
            }
        }
    }
    $modsDir = Join-Path $mcJavaDir 'mods'
    if (Test-Path $modsDir) {
        foreach ($jar in (Get-ChildItem $modsDir -Filter '*.jar' -ErrorAction SilentlyContinue)) {
            if ($jar.Name -match '(?i)(sodium|lithium|ferritecore|optifine|iris|immediatelyfast|entityculling)') {
                [void]$mcMods.Add($matches[1])
            }
        }
    }
    if ($mcMods.Count -eq 0) {
        [void]$mcIssues.Add('Nenhum mod de otimização detectado (ex.: Sodium + Lithium / OptiFine). Eles dobram o FPS no Minecraft Java.')
        [void]$mcGameChecks.Add((New-GameCheck 'mc_mods' 'Mods de Performance' 'Nenhum detectado' 'warn' 'Alto' 'Minecraft Java vanilla desperdiça muito desempenho de CPU/GPU.' 'Instale Sodium + Lithium (Fabric) ou OptiFine para ganhar bastante FPS.'))
    } else {
        $uMods = @($mcMods | Select-Object -Unique)
        [void]$mcGameChecks.Add((New-GameCheck 'mc_mods' 'Mods de Performance' ($uMods -join ', ') 'ok' 'Alto' 'Mods de otimização detectados na pasta mods.' ''))
    }
    $lp = Join-Path $mcJavaDir 'launcher_profiles.json'
    if (Test-Path $lp) {
        $lpt = Get-Content -LiteralPath $lp -Raw -ErrorAction SilentlyContinue
        if ($lpt -match '-Xmx(\d+[GM])') {
            $mcJvmRam = $matches[1]
        }
    }

    # Minecraft Java Telemetry FPS parser (requires Telemetry = All / telemetryOptInExtra:true)
    $mcTelDir = Join-Path $mcJavaDir 'logs\telemetry'
    if (Test-Path $mcTelDir) {
        $telFiles = @(Get-ChildItem -LiteralPath $mcTelDir -File -ErrorAction SilentlyContinue |
            Where-Object { ($_.Extension -eq '.json' -or $_.Name -like '*.json.gz') -and $_.Length -le 2097152 } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 15)
        foreach ($tf in $telFiles) {
            try {
                $content = ''
                if ($tf.Name -like '*.gz') {
                    $fs = [System.IO.File]::OpenRead($tf.FullName)
                    $gs = New-Object System.IO.Compression.GZipStream($fs, [System.IO.Compression.CompressionMode]::Decompress)
                    $sr = New-Object System.IO.StreamReader($gs, [System.Text.Encoding]::UTF8)
                    $content = $sr.ReadToEnd()
                    $sr.Close(); $gs.Close(); $fs.Close()
                } else {
                    $content = Get-Content -LiteralPath $tf.FullName -Raw -ErrorAction SilentlyContinue
                }
                if (-not $content) { continue }
                $sessSamples = New-Object System.Collections.Generic.List[double]
                $mcVer = ''
                $mcModded = $false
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
                    $m = $sessSamples | Measure-Object -Average -Minimum -Maximum
                    [void]$mcSessions.Add([ordered]@{
                        date      = $tf.LastWriteTime.ToString('dd/MM/yyyy HH:mm')
                        shortDate = $tf.LastWriteTime.ToString('dd/MM HH:mm')
                        samples   = $sessSamples.Count
                        avgFps    = [int][math]::Round($m.Average, 0)
                        minFps    = [int][math]::Round($m.Minimum, 0)
                        maxFps    = [int][math]::Round($m.Maximum, 0)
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
    fullscreen     = [bool]$mcFullscreen
    telemetryOptIn = [bool]$mcTelemetryOptIn
    fpsSupport     = 'opt_in'
    sessions       = $mcSessions.ToArray()
    maxFps         = $mcMaxFps
    renderDistance = [int]$mcRenderDist
    fullscreenRes  = $mcFullscreenRes
    perfMods       = @($mcMods | Select-Object -Unique)
    jvmRam         = $mcJvmRam
    issues         = $mcIssues.ToArray()
}
$epicDir = 'C:\ProgramData\Epic\EpicGamesLauncher\Data\Manifests'
if (Test-Path $epicDir) {
    foreach ($item in (Get-ChildItem $epicDir -Filter '*.item' -ErrorAction SilentlyContinue)) {
        try {
            $ej = Get-Content -LiteralPath $item.FullName -Raw | ConvertFrom-Json
            if ($ej.DisplayName) { Add-DetectedGame $ej.DisplayName 'Epic Games' }
        } catch {}
    }
}
$detectedGames = @($detectedMap.Values | Sort-Object { $_.name } | Select-Object -First 20)

[void]$categories.Add([ordered]@{ id='apps_bg'; title='Apps em 2º Plano'; icon='gamepad'; checks=$appChecks })

# ==========================================================
# SCORE CALCULATION (WEIGHTED, IGNORING 'info' HARDWARE ITEMS)
# ==========================================================
$okCount = 0; $warnCount = 0; $actCount = 0; $infoCount = 0
$maxPts = 0.0; $earnedPts = 0.0
$perCatList = New-Object System.Collections.Generic.List[object]
$deductionsList = New-Object System.Collections.Generic.List[object]
$winsList = New-Object System.Collections.Generic.List[object]

foreach ($cat in $categories) {
    $cMax = 0.0; $cEarn = 0.0
    $cOk = 0; $cWarn = 0; $cAct = 0; $cInfo = 0
    foreach ($c in $cat.checks) {
        if ($c.status -eq 'info') {
            $infoCount++
            $cInfo++
            continue
        }
        $w = switch ($c.impact) { 'Alto' { 5.0 } 'Medio' { 3.0 } default { 1.0 } }
        $maxPts += $w
        $cMax += $w
        switch ($c.status) {
            'ok' {
                $okCount++; $cOk++
                $earnedPts += $w; $cEarn += $w
                [void]$winsList.Add([ordered]@{
                    id        = $c.id
                    title     = $c.title
                    value     = $c.value
                    category  = $cat.title
                    impact    = $c.impact
                    gainedPts = [math]::Round($w, 1)
                })
            }
            'warn' {
                $warnCount++; $cWarn++
                $g = $w * 0.55
                $earnedPts += $g; $cEarn += $g
                [void]$deductionsList.Add([ordered]@{
                    id        = $c.id
                    title     = $c.title
                    value     = $c.value
                    category  = $cat.title
                    status    = 'warn'
                    impact    = $c.impact
                    lostPts   = [math]::Round($w - $g, 1)
                    maxPts    = [math]::Round($w, 1)
                    fix       = $c.fix
                    fixAction = $c.fixAction
                })
            }
            'action' {
                $actCount++; $cAct++
                [void]$deductionsList.Add([ordered]@{
                    id        = $c.id
                    title     = $c.title
                    value     = $c.value
                    category  = $cat.title
                    status    = 'action'
                    impact    = $c.impact
                    lostPts   = [math]::Round($w, 1)
                    maxPts    = [math]::Round($w, 1)
                    fix       = $c.fix
                    fixAction = $c.fixAction
                })
            }
        }
    }
    $cPct = if ($cMax -gt 0) { [int][math]::Round(($cEarn / $cMax) * 100, 0) } else { 100 }
    [void]$perCatList.Add([ordered]@{
        id     = $cat.id
        title  = $cat.title
        earned = [math]::Round($cEarn, 1)
        max    = [math]::Round($cMax, 1)
        pct    = $cPct
        ok     = $cOk
        warn   = $cWarn
        action = $cAct
        info   = $cInfo
    })
}

$score = if ($maxPts -gt 0) { [math]::Round(($earnedPts / $maxPts) * 100, 0) } else { 100 }
$grade = if ($score -ge 92) { 'S' } elseif ($score -ge 82) { 'A' } elseif ($score -ge 70) { 'B' } elseif ($score -ge 55) { 'C' } else { 'D' }

$deductionsSorted = @($deductionsList | Sort-Object { $_.lostPts } -Descending)
$winsSorted = @($winsList | Sort-Object { $_.gainedPts } -Descending)

# ==========================================================
# PERSONALIZED PER-GAME SCORES (ISOLATED FROM EACH OTHER)
# ==========================================================
$checkById = @{}
foreach ($chk in $allChecks) {
    $checkById[$chk.id] = $chk
}

function Build-GameScore {
    param(
        [string]$id,
        [string]$name,
        [bool]$installed,
        $gameChecksList,
        [string[]]$pcIds
    )
    $gEarned = 0.0; $gMax = 0.0
    $gOk = 0; $gWarn = 0; $gAct = 0
    $gChecksOut = New-Object System.Collections.Generic.List[object]
    $pChecksOut = New-Object System.Collections.Generic.List[object]
    $gDed = New-Object System.Collections.Generic.List[object]
    $gWin = New-Object System.Collections.Generic.List[object]

    $combined = New-Object System.Collections.Generic.List[object]
    if ($gameChecksList) {
        foreach ($gc in $gameChecksList) {
            if ($gc) { [void]$combined.Add(@{ Item = $gc; Scope = 'game' }) }
        }
    }
    foreach ($pidKey in $pcIds) {
        if ($checkById.ContainsKey($pidKey)) {
            [void]$combined.Add(@{ Item = $checkById[$pidKey]; Scope = 'pc' })
        }
    }

    foreach ($entry in $combined) {
        $item = $entry.Item
        $scopeTag = $entry.Scope
        $copy = [ordered]@{
            id        = $item.id
            title     = $item.title
            value     = $item.value
            status    = $item.status
            impact    = $item.impact
            detail    = $item.detail
            fix       = $item.fix
            fixAction = $item.fixAction
            scope     = $scopeTag
        }
        if ($scopeTag -eq 'game') { [void]$gChecksOut.Add($copy) } else { [void]$pChecksOut.Add($copy) }
        if ($item.status -eq 'info') { continue }
        $w = switch ($item.impact) { 'Alto' { 5.0 } 'Medio' { 3.0 } default { 1.0 } }
        $gMax += $w
        if ($item.status -eq 'ok') {
            $gOk++; $gEarned += $w
            [void]$gWin.Add([ordered]@{
                id        = $item.id
                title     = $item.title
                value     = $item.value
                impact    = $item.impact
                scope     = $scopeTag
                gainedPts = [math]::Round($w, 1)
            })
        } elseif ($item.status -eq 'warn') {
            $gWarn++; $g = $w * 0.55; $gEarned += $g
            [void]$gDed.Add([ordered]@{
                id        = $item.id
                title     = $item.title
                value     = $item.value
                status    = 'warn'
                impact    = $item.impact
                scope     = $scopeTag
                lostPts   = [math]::Round($w - $g, 1)
                maxPts    = [math]::Round($w, 1)
                fix       = $item.fix
                fixAction = $item.fixAction
            })
        } elseif ($item.status -eq 'action') {
            $gAct++
            [void]$gDed.Add([ordered]@{
                id        = $item.id
                title     = $item.title
                value     = $item.value
                status    = 'action'
                impact    = $item.impact
                scope     = $scopeTag
                lostPts   = [math]::Round($w, 1)
                maxPts    = [math]::Round($w, 1)
                fix       = $item.fix
                fixAction = $item.fixAction
            })
        }
    }

    $gScore = if ($gMax -gt 0) { [int][math]::Round(($gEarned / $gMax) * 100, 0) } else { 100 }
    $gGrade = if ($gScore -ge 92) { 'S' } elseif ($gScore -ge 82) { 'A' } elseif ($gScore -ge 70) { 'B' } elseif ($gScore -ge 55) { 'C' } else { 'D' }
    $gDedSorted = @($gDed | Sort-Object { $_.lostPts } -Descending)
    $gWinSorted = @($gWin | Sort-Object { $_.gainedPts } -Descending)

    return [ordered]@{
        id          = $id
        name        = $name
        installed   = [bool]$installed
        score       = $gScore
        grade       = $gGrade
        earnedPts   = [math]::Round($gEarned, 1)
        maxPts      = [math]::Round($gMax, 1)
        okCount     = $gOk
        warnCount   = $gWarn
        actionCount = $gAct
        gameChecks  = $gChecksOut.ToArray()
        pcChecks    = $pChecksOut.ToArray()
        deductions  = $gDedSorted
        wins        = $gWinSorted
    }
}

$gameScores = [ordered]@{
    valorant  = (Build-GameScore 'valorant'  'VALORANT'          $valInstalled $valGameChecks @('ram_xmp','vbs','sec_boot','power','mmcss','pwr_throttle','udp_ports','tcp_rsc','vpn_warp','mouse_acc','recorders','heavy_apps'))
    cs2       = (Build-GameScore 'cs2'       'CS2'               $cs2Installed $cs2GameChecks @('ram_xmp','vbs','gpu_driver_age','hags','power','mmcss','pwr_throttle','mouse_acc','recorders','vpn_warp','heavy_apps'))
    lol       = (Build-GameScore 'lol'       'League of Legends' $lolInstalled $lolGameChecks @('ram_xmp','vbs','power','mmcss','udp_ports','tcp_rsc','vpn_warp','recorders','heavy_apps'))
    minecraft = (Build-GameScore 'minecraft' 'Minecraft'         $mcInstalled  $mcGameChecks  @('ram_xmp','ram_usage','gpu_driver_age','power','ssd_trim','recorders','heavy_apps'))
}

# ==========================================================
# FULL PC INVENTORY (specsFull) FOR "MEU PC" TAB
# ==========================================================
$ramSticksDetail = New-Object System.Collections.Generic.List[object]
foreach ($st in $sticks) {
    $capGb = if ($st.Capacity) { [math]::Round([double]$st.Capacity / 1GB, 0) } else { 0 }
    [void]$ramSticksDetail.Add([ordered]@{
        slot         = ([string]$st.DeviceLocator).Trim()
        manufacturer = ([string]$st.Manufacturer).Trim()
        capacityGb   = [int]$capGb
        speedMhz     = [int]$st.ConfiguredClockSpeed
        voltageMv    = [int]$st.ConfiguredVoltage
        partNumber   = ([string]$st.PartNumber).Trim()
    })
}

$gpuFullList = New-Object System.Collections.Generic.List[object]
foreach ($gc in $gpus) {
    if ($gc.Name -match 'Microsoft Basic') { continue }
    $isPrimary = ($gc.Name -eq $gpuSpecName)
    $vram = if ($isPrimary -and $gpuVramGb -gt 0) { $gpuVramGb } elseif ($gc.AdapterRAM) { [math]::Round([double]$gc.AdapterRAM / 1GB, 1) } else { 0 }
    [void]$gpuFullList.Add([ordered]@{
        name          = [string]$gc.Name
        vramGb        = $vram
        driverVersion = if ($isPrimary) { $gpuSpecDriver } else { [string]$gc.DriverVersion }
        driverDate    = if ($gc.DriverDate) { $gc.DriverDate.ToString('dd/MM/yyyy') } else { '-' }
        tempC         = if ($isPrimary -and $null -ne $gpuTempNum) { $gpuTempNum } else { $null }
        clocks        = if ($isPrimary) { $gpuClocksStr } else { '-' }
        power         = if ($isPrimary) { $gpuPowerStr } else { '-' }
        rebarMb       = if ($isPrimary) { [int]$gpuRebarMb } else { 0 }
        hags          = [bool]$hagsOn
    })
}

$diskFullList = New-Object System.Collections.Generic.List[object]
foreach ($dk in $disks) {
    $dTemp = $null
    if ($isAdmin) {
        try {
            $rel = $dk | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
            if ($rel -and $rel.Temperature) { $dTemp = [int]$rel.Temperature }
        } catch {}
    }
    [void]$diskFullList.Add([ordered]@{
        model     = [string]$dk.FriendlyName
        bus       = [string]$dk.BusType
        mediaType = [string]$dk.MediaType
        sizeGb    = [int][math]::Round([double]$dk.Size / 1GB, 0)
        health    = [string]$dk.HealthStatus
        tempC     = $dTemp
    })
}

$volFullList = New-Object System.Collections.Generic.List[object]
foreach ($v in $fixedVols) {
    $tGb = [math]::Round($v.Size / 1GB, 0)
    $fGb = [math]::Round($v.SizeRemaining / 1GB, 1)
    $uPct = [math]::Round((($v.Size - $v.SizeRemaining) / $v.Size) * 100, 0)
    [void]$volFullList.Add([ordered]@{
        drive   = "$($v.DriveLetter):"
        label   = [string]$v.FileSystemLabel
        fs      = [string]$v.FileSystem
        freeGb  = $fGb
        totalGb = [int]$tGb
        usedPct = [int]$uPct
    })
}

$netIpv4 = ''
$netDns4 = @()
$netDns6 = @()
$netDrvVer = '-'
if ($activeNet) {
    try {
        $ipCfg = Get-NetIPAddress -InterfaceAlias $activeNet.Name -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notmatch '^169\.254\.' } | Select-Object -First 1
        if ($ipCfg) { $netIpv4 = [string]$ipCfg.IPAddress }
        $netDns4 = @((Get-DnsClientServerAddress -InterfaceAlias $activeNet.Name -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses)
        $netDns6 = @((Get-DnsClientServerAddress -InterfaceAlias $activeNet.Name -AddressFamily IPv6 -ErrorAction SilentlyContinue).ServerAddresses)
        if ($activeNet.DriverVersion) { $netDrvVer = [string]$activeNet.DriverVersion }
    } catch {}
}

$audioList = @()
try {
    $audioList = @(Get-CimInstance Win32_SoundDevice -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'OK' } | Select-Object -ExpandProperty Name -Unique | Select-Object -First 8)
} catch {}

$osDispVer = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).DisplayVersion
$tpmState = 'Indisponível'
if ($isAdmin) {
    try {
        $tpmObj = Get-CimInstance -Namespace root\CIMV2\Security\MicrosoftTpm -ClassName Win32_Tpm -ErrorAction SilentlyContinue
        if ($tpmObj) {
            $tpmState = if ($tpmObj.IsEnabled_InitialValue) { "Ativo (v$($tpmObj.SpecVersion.Split(',')[0]))" } else { 'Desativado' }
        }
    } catch {}
} else {
    $tpmState = 'Requer Admin'
}

$specsFull = [ordered]@{
    cpu = [ordered]@{
        name           = $cpuName
        cores          = $cores
        threads        = $threads
        socket         = ([string]$cpu.SocketDesignation).Trim()
        maxClockMhz    = [int]$cpu.MaxClockSpeed
        l2Kb           = [int]$cpu.L2CacheSize
        l3Kb           = [int]$cpu.L3CacheSize
        virtualization = [bool]$cpu.VirtualizationFirmwareEnabled
    }
    motherboard = [ordered]@{
        manufacturer = ([string]$board.Manufacturer).Trim()
        product      = ([string]$board.Product).Trim()
        biosVersion  = $biosVer
        biosDate     = $biosDateStr
        biosAgeDays  = [int]$biosAgeDays
        secureBoot   = ($sb -eq 1)
        tpm          = $tpmState
        vbsStatus    = $vbsStatus
    }
    ram = [ordered]@{
        totalGb   = $ramTotalGB
        freeGb    = $ramFreeGB
        usedPct   = [int]$ramUsedPct
        type      = if ($sticks.Count -gt 0) { $ramType } else { 'DDR' }
        speedMhz  = if ($sticks.Count -gt 0) { [int]$minClk } else { 0 }
        voltageMv = if ($sticks.Count -gt 0) { [int]$volt } else { 0 }
        slotCount = $sticks.Count
        sticks    = $ramSticksDetail.ToArray()
    }
    gpus     = $gpuFullList.ToArray()
    monitors = $screenInfos.ToArray()
    disks    = $diskFullList.ToArray()
    volumes  = $volFullList.ToArray()
    network  = [ordered]@{
        adapter       = if ($activeNet) { [string]$activeNet.Name } else { 'Offline' }
        description   = if ($activeNet) { [string]$activeNet.InterfaceDescription } else { '-' }
        linkSpeed     = if ($activeNet) { [string]$activeNet.LinkSpeed } else { '-' }
        driverVersion = $netDrvVer
        ipv4          = $netIpv4
        gateway       = [string]$gw
        dns4          = $netDns4
        dns6          = $netDns6
        warpStatus    = if ($warpInstalled) { if ($warpUp) { 'Conectado' } else { 'Desconectado' } } else { 'Não instalado' }
    }
    system = [ordered]@{
        os             = $osShort
        displayVersion = [string]$osDispVer
        build          = [string]$os.BuildNumber
        uptimeHours    = $uptimeH
        computerName   = $env:COMPUTERNAME
        antivirus      = $avDisplay
        startupCount   = [int]$startupCount
        tempMb         = [int]$tempMb
        audioDevices   = $audioList
    }
}

$scanSw.Stop()
$scannerWarnings = New-Object System.Collections.Generic.List[string]
foreach ($er in $Error) {
    $msg = [string]$er.Exception.Message
    if (-not $msg) { continue }
    if ($msg -match 'Não foi encontrado nenhum evento|No events were found|amdkmdag|amdwddmg|provedor de eventos|provider') { continue }
    $ln = if ($er.InvocationInfo) { $er.InvocationInfo.ScriptLineNumber } else { 0 }
    $entry = "L${ln}: $msg"
    if (-not $scannerWarnings.Contains($entry) -and $scannerWarnings.Count -lt 25) {
        [void]$scannerWarnings.Add($entry)
    }
}
$result = [ordered]@{
    version      = '2.5.1'
    timestamp    = (Get-Date -Format 'dd/MM/yyyy HH:mm:ss')
    computerName = $env:COMPUTERNAME
    meta         = [ordered]@{
        psVersion  = $PSVersionTable.PSVersion.ToString()
        durationMs = [int]$scanSw.ElapsedMilliseconds
        isAdmin    = [bool]$isAdmin
        warnings   = $scannerWarnings.ToArray()
    }
    score        = [int]$score
    grade        = $grade
    counts       = [ordered]@{
        ok     = $okCount
        warn   = $warnCount
        action = $actCount
        info   = $infoCount
        total  = $allChecks.Count
    }
    scoreBreakdown = [ordered]@{
        earnedPts   = [math]::Round($earnedPts, 1)
        maxPts      = [math]::Round($maxPts, 1)
        perCategory = $perCatList.ToArray()
        deductions  = $deductionsSorted
        wins        = $winsSorted
    }
    specs = [ordered]@{
        cpu         = $cpuName
        cpuCores    = "${cores}C/${threads}T"
        gpu         = $gpuSpecName
        gpuDriver   = $gpuSpecDriver
        gpuTemp     = $gpuSpecTemp
        ram         = $ramSummary
        motherboard = "$($board.Manufacturer) $($board.Product)".Trim()
        bios        = "$biosVer ($biosDateStr)"
        os          = $osShort
        monitor     = $monSummary
        network     = $netSummary
    }
    specsFull   = $specsFull
    valorantNet = $valorantNet.ToArray()
    gameScores  = $gameScores
    categories  = $categories
    runningApps = $runningApps
    games       = [ordered]@{
        valorantInstalled = [bool]$valInstalled
        valorantConfig    = $valConfig
        valorantSessions  = $valSessions.ToArray()
        cs2               = $cs2Info
        lol               = $lolInfo
        minecraft         = $mcInfo
        detectedGames     = $detectedGames
    }
}

$json = $result | ConvertTo-Json -Depth 7 -Compress
if ($OutFile -ne '') {
    [System.IO.File]::WriteAllText($OutFile, $json, [System.Text.UTF8Encoding]::new($false))
} else {
    Write-Output $json
}
