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

# Preload core CIM objects once for speed
$os = Get-CimInstance Win32_OperatingSystem
$cs = Get-CimInstance Win32_ComputerSystem
$board = Get-CimInstance Win32_BaseBoard
$bios = Get-CimInstance Win32_BIOS
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$sticks = @(Get-CimInstance Win32_PhysicalMemory)
$gpus = @(Get-CimInstance Win32_VideoController)
$bootTime = $os.LastBootUpTime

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
    [void]$biosChecks.Add((New-Check 'cpu_cores' 'CPU & Topologia' "${cores}C / ${threads}T (Híbrida)" 'warn' 'Medio' "$cpuName está com E-cores ativos; em Intel 12ª-14ª gen isso pode reduzir o clock do Cache L3/Ring em jogos competitivos." 'Opcional: na BIOS, desativar E-cores pode render +20 a +60 FPS em jogos CPU-bound (como VALORANT/CS2).'))
} else {
    [void]$biosChecks.Add((New-Check 'cpu_cores' 'CPU & Topologia' "${cores}C / ${threads}T" 'ok' 'Alto' "$cpuName detectado." ''))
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
        [void]$biosChecks.Add((New-Check 'ram_channel' 'Canal de Memória (RAM)' '1 pente (Single Channel)' 'action' 'Alto' 'Rodar em Single Channel corta metade da banda de memória e derruba FPS e 1% lows.' 'Instale um 2º pente compatível em Dual Channel (slots A2+B2).'))
    } else {
        [void]$biosChecks.Add((New-Check 'ram_channel' 'Canal de Memória (RAM)' "$($sticks.Count) pentes (Dual Channel)" 'ok' 'Alto' "Capacidade total: $ramTotalGB GB $ramType." ''))
    }

    if ((-not $isDdr5 -and $minClk -ge 3000) -or ($isDdr5 -and $minClk -ge 5200)) {
        [void]$biosChecks.Add((New-Check 'ram_xmp' 'Velocidade / XMP / EXPO' "$minClk MHz (${volt}mV)" 'ok' 'Alto' "$ramType operando na faixa esperada de desempenho." ''))
    } elseif ($minClk -gt 0) {
        [void]$biosChecks.Add((New-Check 'ram_xmp' 'Velocidade / XMP / EXPO' "$minClk MHz (${volt}mV)" 'action' 'Alto' "Sua memória $ramType parece estar sem XMP/EXPO ativado (perda direta de 10-20% de FPS)." 'Ative XMP (Intel) ou EXPO/DOCP (AMD) na BIOS. Depois confira Gear 1 no CPU-Z.' 'open_cpuz'))
    }

    if ($makers.Count -gt 1) {
        [void]$biosChecks.Add((New-Check 'ram_kits' 'Compatibilidade dos Pentes' "$($makers.Count) marcas misturadas" 'warn' 'Baixo' "Fabricantes detectados: $($makers -join ', '). Kits misturados podem relaxar timings ou dificultar Gear 1." 'Se o XMP ficar estável em Gear 1 (confira Uncore Frequency no CPU-Z), pode manter.' 'open_cpuz'))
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

if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) {
    $hasNvidia = $true
    $gpuCsv = nvidia-smi --query-gpu=name,driver_version,temperature.gpu,utilization.gpu,memory.used,memory.total,power.draw,clocks.gr,clocks.mem,pstate --format=csv,noheader
    if ($gpuCsv) {
        $p = $gpuCsv.Split(',') | ForEach-Object { $_.Trim() }
        $gpuSpecName = $p[0]
        $gpuSpecDriver = $p[1]
        $gTemp = [double]$p[2]
        $gpuSpecTemp = "$([math]::Round($gTemp,0))°C"
        $gStatus = if ($gTemp -le 80) { 'ok' } else { 'warn' }
        $gFix = if ($gTemp -gt 80) { 'Melhore o fluxo de ar, limpe a poeira ou ajuste a curva de fan da GPU.' } else { '' }
        [void]$gpuChecks.Add((New-Check 'gpu_main' 'Placa de Vídeo (NVIDIA)' "$gpuSpecName · $gpuSpecTemp" $gStatus 'Alto' "Driver $($p[1]) | Uso $($p[3]) | VRAM $($p[4])/$($p[5]) | $($p[6]) | $($p[7]) / $($p[8]) ($($p[9]))." $gFix))
    }

    $barRaw = (nvidia-smi -q | Select-String -Pattern 'BAR1 Memory Usage' -Context 0,3 | Out-String)
    if ($barRaw -match 'Total\s*:\s*(\d+)\s*MiB') {
        $barMB = [int]$matches[1]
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
        [void]$gpuChecks.Add((New-Check 'gpu_main' 'Placa de Vídeo' $gpuSpecName 'ok' 'Alto' "Driver $gpuSpecDriver | Status: $($primaryG.Status)." ''))
    }
}

$activeDisplays = @($gpus | Where-Object { $_.CurrentRefreshRate -gt 0 })
$monSummary = 'Não detectado'
if ($activeDisplays.Count -gt 0) {
    $d = $activeDisplays | Sort-Object CurrentRefreshRate -Descending | Select-Object -First 1
    $hz = [int]$d.CurrentRefreshRate
    $monSummary = "$($d.CurrentHorizontalResolution)x$($d.CurrentVerticalResolution) @ ${hz}Hz"
    [void]$gpuChecks.Add((New-Check 'mon_hz' 'Taxa de Atualização Principal' $monSummary 'ok' 'Alto' "Taxa de atualização atual do monitor principal." ''))
}

# List all connected monitors neutrally (no warning for lower or mixed refresh rates)
Add-Type -AssemblyName System.Windows.Forms
$screenInfos = New-Object System.Collections.Generic.List[object]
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
foreach ($scr in [System.Windows.Forms.Screen]::AllScreens) {
    $shz = [PcPulseDisp]::GetHz($scr.DeviceName)
    if ($shz -gt 0) {
        [void]$screenInfos.Add([PSCustomObject]@{
            Width   = $scr.Bounds.Width
            Height  = $scr.Bounds.Height
            Hz      = $shz
            Primary = $scr.Primary
        })
    }
}
if ($screenInfos.Count -gt 1) {
    $sortedScreens = @($screenInfos | Sort-Object Hz -Descending)
    $hzList = ($sortedScreens | ForEach-Object { "$($_.Hz)Hz" }) -join ' + '
    $monDetails = ($sortedScreens | ForEach-Object {
        $tag = if ($_.Primary) { 'Principal' } else { 'Secundário' }
        "$($_.Width)x$($_.Height) @ $($_.Hz)Hz ($tag)"
    }) -join ' · '
    [void]$gpuChecks.Add((New-Check 'mon_mixed' 'Monitores Detectados' $hzList 'ok' 'Baixo' $monDetails ''))
}

$dxGlobal = [string](Get-ItemProperty 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences').DirectXUserGlobalSettings
if ($dxGlobal -match 'AutoHDREnable=0') {
    [void]$gpuChecks.Add((New-Check 'autohdr' 'Auto HDR Global' 'Desativado' 'ok' 'Baixo' 'Evita overhead extra de HDR automático em jogos SDR.' ''))
} elseif ($dxGlobal -match 'AutoHDREnable=1') {
    [void]$gpuChecks.Add((New-Check 'autohdr' 'Auto HDR Global' 'Ativado' 'warn' 'Baixo' 'Auto HDR global está ligado mesmo para jogos competitivos SDR.' 'Desative Auto HDR em Configurações -> Sistema -> Tela -> Gráficos.'))
} else {
    [void]$gpuChecks.Add((New-Check 'autohdr' 'Auto HDR Global' 'Padrão' 'ok' 'Baixo' 'Não forçado globalmente.' ''))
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
} else {
    $schemeLabel = if ($scheme -match '\(([^)]+)\)') { $matches[1] } else { 'Outro' }
    [void]$winChecks.Add((New-Check 'power' 'Plano de Energia' $schemeLabel 'warn' 'Medio' 'Planos econômicos/equilibrados podem ativar PCIe ASPM e Suspensão USB, causando engasgos.' 'Ative Alto desempenho (ou use o botão Modo Competitivo).' 'competitive'))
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
    [void]$winChecks.Add((New-Check 'gamedvr' 'GameDVR (Captura Windows)' 'Desativado' 'ok' 'Medio' "Modo de Jogo=$($gameMode). Nenhuma captura nativa do Xbox Game Bar rodando." ''))
} else {
    [void]$winChecks.Add((New-Check 'gamedvr' 'GameDVR (Captura Windows)' 'Ativado' 'warn' 'Medio' 'Captura em segundo plano do Windows pode causar quedas de FPS e input lag.' 'Desative em Configurações -> Jogos -> Capturas.'))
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
        [void]$netChecks.Add((New-Check 'net_type' 'Tipo de Conexão' $netSummary 'warn' 'Alto' "$($activeNet.InterfaceDescription) - Wi-Fi sofre mais jitter em jogos competitivos." 'Se possível, conecte via cabo Ethernet Cat5e/Cat6 direto no roteador.'))
    } elseif ($activeNet.LinkSpeed -match '^100 ') {
        [void]$netChecks.Add((New-Check 'net_type' 'Tipo de Conexão' $netSummary 'warn' 'Medio' "$($activeNet.InterfaceDescription) limitado em 100 Mbps." 'Teste outro cabo Cat5e/Cat6 ou porta Gigabit no roteador.'))
    } else {
        [void]$netChecks.Add((New-Check 'net_type' 'Tipo de Conexão' $netSummary 'ok' 'Alto' "$($activeNet.InterfaceDescription)." ''))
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

$since48 = (Get-Date).AddHours(-48)
$tcpErrs = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Tcpip'; Id=4227,4266; StartTime=$since48} -ErrorAction SilentlyContinue).Count
$whea17 = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'; Id=17; StartTime=$since48} -ErrorAction SilentlyContinue).Count
if ($tcpErrs -eq 0) {
    [void]$netChecks.Add((New-Check 'tcp_errs' 'Erros Tcpip 4266/4227 (48h)' '0 eventos' 'ok' 'Medio' 'Nenhum esgotamento de porta registrado nas últimas 48h.' ''))
} else {
    [void]$netChecks.Add((New-Check 'tcp_errs' 'Erros Tcpip 4266/4227 (48h)' "$tcpErrs evento(s)" 'warn' 'Medio' 'Eventos recentes antes ou após expandir as portas UDP. Monitore se zeram.' 'Se continuar ocorrendo, clique em Otimizar Rede e feche apps P2P/WARP.' 'network'))
}
if ($whea17 -eq 0) {
    [void]$netChecks.Add((New-Check 'whea17' 'Erros PCIe WHEA-17 (48h)' '0 eventos' 'ok' 'Medio' 'Sem erros corrigidos de barramento PCIe.' ''))
} else {
    [void]$netChecks.Add((New-Check 'whea17' 'Erros PCIe WHEA-17 (48h)' "$whea17 evento(s)" 'warn' 'Medio' 'Erro de hardware PCIe corrigido (comum com driver Realtek antigo).' 'Atualize driver da placa de rede/chipset e BIOS.'))
}

$gw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Where-Object { $_.NextHop -ne '0.0.0.0' } | Select-Object -First 1).NextHop
$pingTargets = @()
if ($gw) { $pingTargets += [PSCustomObject]@{ Id='ping_gw'; Label="Ping Roteador ($gw)"; Host=$gw } }
$pingTargets += [PSCustomObject]@{ Id='ping_cf'; Label='Ping Cloudflare (1.1.1.1)'; Host='1.1.1.1' }
$pingTargets += [PSCustomObject]@{ Id='ping_gg'; Label='Ping Google (8.8.8.8)'; Host='8.8.8.8' }
foreach ($t in $pingTargets) {
    $times = @()
    $lost = 0
    1..3 | ForEach-Object {
        $r = Test-Connection -ComputerName $t.Host -Count 1 -ErrorAction SilentlyContinue
        if ($r) { $times += [double]$r.ResponseTime } else { $lost++ }
    }
    if ($times.Count -gt 0) {
        $avg = [math]::Round(($times | Measure-Object -Average).Average, 1)
        $min = ($times | Measure-Object -Minimum).Minimum
        $max = ($times | Measure-Object -Maximum).Maximum
        $jit = [math]::Round($max - $min, 1)
        $st = if ($lost -eq 0 -and $jit -le 12 -and $avg -le 60) { 'ok' } else { 'warn' }
        $fx = if ($st -ne 'ok') { 'Verifique uploads em paralelo, faça o teste de Bufferbloat ou contate o provedor.' } else { '' }
        $fa = if ($st -ne 'ok') { 'open_bufferbloat' } else { '' }
        [void]$netChecks.Add((New-Check $t.Id $t.Label "${avg} ms · jitter ${jit} ms" $st 'Alto' "Perda: $lost/3 pacotes (Min ${min}ms / Max ${max}ms)." $fx $fa))
    } else {
        [void]$netChecks.Add((New-Check $t.Id $t.Label '100% perda' 'action' 'Alto' 'Nenhuma resposta de ping.' 'Verifique cabo, roteador ou firewall.'))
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
# GAMES MODULE (VALORANT SESSIONS + DETECTED GAMES)
# ==========================================================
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
            [void]$appChecks.Add((New-Check 'val_cap' 'VALORANT Limite de FPS' $fpsLimitStr 'warn' 'Alto' 'O jogo não passa do limite configurado.' 'VALORANT -> Vídeo -> Limitar FPS Sempre = Desligado.'))
        } else {
            [void]$appChecks.Add((New-Check 'val_cap' 'VALORANT Limite de FPS' 'Ilimitado' 'ok' 'Alto' 'FPS liberado para máxima fluidez e menor latência.' ''))
        }
        $rawInputOn = ($iniTxt -match 'RawInputBuffer=True')
        if ($rawInputOn) {
            [void]$appChecks.Add((New-Check 'val_raw' 'VALORANT Raw Input Buffer' 'Ligado' 'ok' 'Medio' 'Reduz uso de CPU ao mover mouses de alto polling rate (1000Hz+).' ''))
        } else {
            [void]$appChecks.Add((New-Check 'val_raw' 'VALORANT Raw Input Buffer' 'Desligado' 'warn' 'Medio' 'Pode gerar overhead de CPU em movimentos rápidos.' 'VALORANT -> Geral -> Mouse -> ligar Buffer de Entrada Bruta.'))
        }
        $reflexStr = 'Padrão'
        if ($iniTxt -match 'NvidiaReflex=(\w+)') { $reflexStr = $matches[1] }
        elseif ($iniTxt -match 'LatencyFlashIndicator=True') { $reflexStr = 'Reflex ativo' }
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
        if ($valSessions.Count -gt 0) {
            $latest = $valSessions[0]
            $fst = if ($latest.avgFps -ge 300) { 'ok' } elseif ($latest.avgFps -ge 200) { 'warn' } else { 'action' }
            [void]$appChecks.Add((New-Check 'val_fps' "VALORANT Última Sessão ($($latest.shortDate))" "$($latest.avgFps) FPS médio" $fst 'Alto' "$($latest.rounds) rounds · Min $($latest.minFps) / Max $($latest.maxFps) FPS · $($latest.pct300)% dos frames >= 300 FPS." ''))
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
foreach ($sd in $steamDirs) {
    if (Test-Path (Join-Path $sd 'common\Counter-Strike Global Offensive')) {
        $cs2Installed = $true
        break
    }
}
$cs2CfgFiles = @()
if (Test-Path 'C:\Program Files (x86)\Steam\userdata') {
    $cs2CfgFiles = @(Get-ChildItem 'C:\Program Files (x86)\Steam\userdata' -Recurse -Filter 'cs2_video.txt' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    if ($cs2CfgFiles.Count -gt 0) { $cs2Installed = $true }
}
$cs2Issues = New-Object System.Collections.Generic.List[string]
$cs2Res = 'Padrão'
$cs2Mode = 'Desconhecido'
$cs2Vsync = $false
$cs2Msaa = 'Padrão'
$cs2Reflex = 'Padrão'
$cs2FpsMax = 'Padrão'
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
        [void]$appChecks.Add((New-Check 'cs2_vsync' 'CS2 VSync' 'Ligado' 'warn' 'Medio' 'Sincronização vertical ativa adiciona atraso de resposta no CS2.' 'CS2 -> Configurações de Vídeo -> Esperar Sincronização Vertical = Desativado.'))
    }
    if ($cs2VidTxt -match '"setting\.fullscreen"\s+"1"') {
        $cs2Mode = 'Tela Cheia Exclusiva'
    } elseif ($cs2VidTxt -match '"setting\.coop_fullscreen"\s+"1"') {
        $cs2Mode = 'Tela Cheia em Janela'
        [void]$cs2Issues.Add('Rodando em Tela Cheia em Janela — Tela Cheia Exclusiva costuma dar menor latência.')
    } else {
        $cs2Mode = 'Janela'
        [void]$cs2Issues.Add('Rodando em modo Janela — prefira Tela Cheia Exclusiva para melhor performance.')
    }
    if ($cs2VidTxt -match '"setting\.msaa_samples"\s+"(\d+)"') {
        $mv = [int]$matches[1]
        $cs2Msaa = if ($mv -eq 0) { 'Desativado' } else { "${mv}x" }
    }
    if ($cs2VidTxt -match '"setting\.r_low_latency"\s+"(\d+)"') {
        $lv = $matches[1]
        $cs2Reflex = switch ($lv) { '1' { 'Ligado' } '2' { 'Ligado + Boost' } '0' { 'Desligado' } default { 'Padrão' } }
        if ($lv -eq '0' -and $hasNvidia) {
            [void]$cs2Issues.Add('NVIDIA Reflex desligado — ative em Vídeo Avançado para reduzir latência.')
        }
    }
    $cs2Dir = Split-Path -Parent $cs2VidPath
    $convarFiles = @(Get-ChildItem $cs2Dir -Filter 'cs2_*convars*.vcfg' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    foreach ($cf in $convarFiles) {
        $ct = Get-Content -LiteralPath $cf.FullName -Raw -ErrorAction SilentlyContinue
        if ($ct -match '"fps_max"\s+"([\d\.]+)"') {
            $fm = $matches[1]
            $cs2FpsMax = if ($fm -eq '0' -or [double]$fm -ge 999) { 'Ilimitado' } else { "$fm FPS" }
            break
        }
    }
}
$cs2Info = [ordered]@{
    installed = [bool]$cs2Installed
    res       = $cs2Res
    mode      = $cs2Mode
    vsync     = [bool]$cs2Vsync
    msaa      = $cs2Msaa
    reflex    = $cs2Reflex
    fpsMax    = $cs2FpsMax
    issues    = $cs2Issues.ToArray()
}

# ---- League of Legends (LoL) ----
$lolDir = $null
foreach ($fv in $fixedVols) {
    $cand = "$($fv.DriveLetter):\Riot Games\League of Legends"
    if (Test-Path $cand) { $lolDir = $cand; break }
}
$lolInstalled = ($null -ne $lolDir)
$lolIssues = New-Object System.Collections.Generic.List[string]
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
            [void]$appChecks.Add((New-Check 'lol_vsync' 'League of Legends VSync' 'Ligado' 'warn' 'Baixo' 'Sincronização vertical ativa adiciona latência no LoL.' 'LoL -> Vídeo -> desmarque Esperar Sincronização Vertical.'))
        }
        if ($lt -match 'WindowMode\s*=\s*(\d+)') {
            $lolMode = switch ($matches[1]) { '0' { 'Tela Cheia' } '1' { 'Janela' } '2' { 'Sem Bordas' } default { 'Desconhecido' } }
        }
        if ($lt -match 'FrameCapType\s*=\s*(\d+)') {
            $fc = $matches[1]
            $lolFrameCap = switch ($fc) { '0' { 'Ilimitado' } '2' { 'Ilimitado' } '3' { '60 FPS' } '4' { '80 FPS' } '5' { '120 FPS' } '6' { '144 FPS' } '7' { '200 FPS' } '8' { '240 FPS' } default { "Tipo $fc" } }
        }
        if ($lt -match 'PreferDX9LegacyMode\s*=\s*1') {
            $lolDx9 = $true
            [void]$lolIssues.Add('Modo DX9 Legado ativo — considere testar o modo DX11 padrão para melhor performance.')
        }
    }
    $lolLogsDir = Join-Path $lolDir 'Logs\GameLogs'
    if (Test-Path $lolLogsDir) {
        $lolMatches = @(Get-ChildItem $lolLogsDir -Recurse -Filter '*r3dlog.txt' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 10).Count
    }
}
$lolInfo = [ordered]@{
    installed = [bool]$lolInstalled
    mode      = $lolMode
    vsync     = [bool]$lolVsync
    frameCap  = $lolFrameCap
    dx9Legacy = [bool]$lolDx9
    matches   = [int]$lolMatches
    issues    = $lolIssues.ToArray()
}

# ---- Minecraft (Java & Bedrock) ----
$mcJavaDir = "$env:APPDATA\.minecraft"
$mcBedrockDir = "$env:LOCALAPPDATA\Packages\Microsoft.MinecraftUWP_8wekyb3d8bbwe"
$mcJava = Test-Path $mcJavaDir
$mcBedrock = Test-Path $mcBedrockDir
$mcInstalled = ($mcJava -or $mcBedrock)
$mcIssues = New-Object System.Collections.Generic.List[string]
$mcVsync = $false
$mcFullscreen = $false
$mcMaxFps = 'Padrão'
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
        if ($mt -match 'enableVsync:true') {
            $mcVsync = $true
            [void]$mcIssues.Add('VSync ligado — pode travar o FPS e aumentar latência no Minecraft.')
        }
        if ($mt -match 'fullscreen:true') { $mcFullscreen = $true }
        if ($mt -match 'maxFps:(\d+)') {
            $mf = [int]$matches[1]
            $mcMaxFps = if ($mf -ge 260) { 'Ilimitado' } else { "$mf FPS" }
        }
        if ($mt -match 'renderDistance:(\d+)') {
            $mcRenderDist = [int]$matches[1]
            if ($mcRenderDist -gt 16) {
                [void]$mcIssues.Add("Render Distance alto ($mcRenderDist chunks) — reduzir para 12-16 chunks melhora muito o FPS e 1% lows.")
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
    }
    $lp = Join-Path $mcJavaDir 'launcher_profiles.json'
    if (Test-Path $lp) {
        $lpt = Get-Content -LiteralPath $lp -Raw -ErrorAction SilentlyContinue
        if ($lpt -match '-Xmx(\d+[GM])') {
            $mcJvmRam = $matches[1]
        }
    }
}
$mcInfo = [ordered]@{
    installed      = [bool]$mcInstalled
    java           = [bool]$mcJava
    bedrock        = [bool]$mcBedrock
    vsync          = [bool]$mcVsync
    fullscreen     = [bool]$mcFullscreen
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

[void]$categories.Add([ordered]@{ id='apps_games'; title='Apps em 2º Plano & Jogos'; icon='gamepad'; checks=$appChecks })

# ==========================================================
# SCORE CALCULATION (WEIGHTED)
# ==========================================================
$okCount = 0; $warnCount = 0; $actCount = 0
$maxPts = 0; $earnedPts = 0
foreach ($c in $allChecks) {
    $w = switch ($c.impact) { 'Alto' { 5 } 'Medio' { 3 } default { 1 } }
    $maxPts += $w
    switch ($c.status) {
        'ok'     { $okCount++;   $earnedPts += $w }
        'warn'   { $warnCount++; $earnedPts += ($w * 0.55) }
        'action' { $actCount++ }
    }
}
$score = if ($maxPts -gt 0) { [math]::Round(($earnedPts / $maxPts) * 100, 0) } else { 100 }
$grade = if ($score -ge 92) { 'S' } elseif ($score -ge 82) { 'A' } elseif ($score -ge 70) { 'B' } elseif ($score -ge 55) { 'C' } else { 'D' }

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
$isAdmin = $false
try {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch {}

$result = [ordered]@{
    version      = '2.3.0'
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
        total  = $allChecks.Count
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
