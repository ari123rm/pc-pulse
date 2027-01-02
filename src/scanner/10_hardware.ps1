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

# Usable vs physically installed RAM
$physRamGb = 0.0
if ($sticks.Count -gt 0) {
    $physSumBytes = ($sticks | Measure-Object -Property Capacity -Sum).Sum
    if ($physSumBytes) { $physRamGb = [math]::Round([double]$physSumBytes / 1GB, 1) }
}
if ($physRamGb -ge 8) {
    $missingGb = [math]::Round($physRamGb - $ramTotalGB, 1)
    if ($missingGb -gt 2.0) {
        [void]$biosChecks.Add((New-Check 'ram_reserved' 'RAM Utilizável vs Instalada' "${ramTotalGB}/${physRamGb} GB (${missingGb} GB retidos)" 'action' 'Alto' "Há ${missingGb} GB de RAM reservados/indisponíveis para o Windows." 'Verifique o encaixe dos pentes na placa-mãe e desmarque Memória Máxima em Win+R -> msconfig -> Inicialização do Sistema -> Opções Avançadas.'))
    } else {
        [void]$biosChecks.Add((New-Check 'ram_reserved' 'RAM Utilizável vs Instalada' "${ramTotalGB} / ${physRamGb} GB utilizáveis" 'ok' 'Medio' 'Toda a memória física instalada está acessível ao Windows.' ''))
    }
}

# CPU/RAM stability & unexpected shutdowns (last 7 days)
$wheaCpu = 0
$kp41 = 0
try {
    $ago7d = (Get-Date).AddDays(-7)
    $wheaCpu = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'; Id=18,19; StartTime=$ago7d} -ErrorAction SilentlyContinue).Count
    $kp41 = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=41; StartTime=$ago7d} -ErrorAction SilentlyContinue).Count
} catch {}
if ($wheaCpu -eq 0 -and $kp41 -eq 0) {
    [void]$biosChecks.Add((New-Check 'whea_kp' 'Estabilidade CPU/RAM & Quedas (7d)' '0 erros críticos' 'ok' 'Alto' 'Nenhum erro WHEA-18/19 nem Kernel-Power 41 nos últimos 7 dias.' ''))
} else {
    [void]$biosChecks.Add((New-Check 'whea_kp' 'Estabilidade CPU/RAM & Quedas (7d)' "$wheaCpu WHEA-18/19 · $kp41 Kernel-Power 41" 'warn' 'Alto' 'Eventos de hardware corrigidos (XMP/undervolt/OC instável) ou desligamentos inesperados nos últimos 7 dias.' 'Se houver travamentos, revise estabilidade de XMP/EXPO, undervolt/Curve Optimizer e fonte de alimentação.'))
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

    $pcieCsv = nvidia-smi --query-gpu=pcie.link.gen.current,pcie.link.gen.max,pcie.link.width.current,pcie.link.width.max --format=csv,noheader 2>$null
    if ($pcieCsv) {
        $pp = ($pcieCsv | Select-Object -First 1).Split(',') | ForEach-Object { $_.Trim() }
        if ($pp.Count -ge 4 -and $pp[0] -match '^\d+$' -and $pp[1] -match '^\d+$' -and $pp[2] -match '^\d+$' -and $pp[3] -match '^\d+$') {
            $gCur = [int]$pp[0]; $gMax = [int]$pp[1]; $wCur = [int]$pp[2]; $wMax = [int]$pp[3]
            if ($wCur -gt 0 -and $wMax -gt 0) {
                if ($wCur -lt $wMax) {
                    [void]$gpuChecks.Add((New-Check 'gpu_pcie_width' 'Barramento PCIe da GPU' "PCIe x$wCur (suporta x$wMax)" 'warn' 'Alto' "Largura de banda PCIe abaixo do máximo da GPU (Gen$gCur / Máx Gen$gMax)." 'Encaixe a GPU no slot PCIe x16 principal (mais próximo da CPU) e verifique divisão de pistas com NVMe na BIOS.'))
                } else {
                    [void]$gpuChecks.Add((New-Check 'gpu_pcie_width' 'Barramento PCIe da GPU' "PCIe x$wCur (Gen$gCur / Máx Gen$gMax)" 'ok' 'Medio' "Largura máxima x$wMax ativa. Nota: em idle a geração PCIe reduz automaticamente para economizar energia." ''))
                }
            }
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

# MSI Mode check for primary discrete GPU
if ($mainGpuCim -and $mainGpuCim.PNPDeviceID -like 'PCI\*') {
    $msiPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($mainGpuCim.PNPDeviceID)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
    $msiVal = Get-RegVal $msiPath 'MSISupported'
    if ($msiVal -eq 1) {
        [void]$gpuChecks.Add((New-Check 'gpu_msi' 'Modo MSI da GPU' 'Ativo (MSISupported=1)' 'ok' 'Medio' 'GPU usando Message Signaled Interrupts para menor latência DPC.' ''))
    } elseif ($null -ne $msiVal) {
        [void]$gpuChecks.Add((New-Check 'gpu_msi' 'Modo MSI da GPU' 'Desativado (IRQ legado)' 'warn' 'Medio' 'Interrupções legadas (Line-based IRQ) podem elevar a latência DPC.' 'Ative MSI Mode na GPU para reduzir latência DPC/interrupções.'))
    }
}

# Hardware-accelerated GPU scheduling (HAGS) — Win 11 enables it by default when HwSchMode is absent
$hagsVal = Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode'
$wddmMajor = 0
if ($mainGpuCim -and $mainGpuCim.DriverVersion -match '^(\d+)\.') { $wddmMajor = [int]$matches[1] }
if ($hagsVal -eq 2) {
    $hagsOn = $true
    $hagsTxt = 'Ativado'
} elseif ($hagsVal -eq 1) {
    $hagsOn = $false
    $hagsTxt = 'Desativado'
} elseif (($null -eq $hagsVal) -and $isWin11 -and ($wddmMajor -ge 27)) {
    $hagsOn = $true
    $hagsTxt = 'Ativado (Padrão Win 11)'
} else {
    $hagsOn = $false
    $hagsTxt = 'Desativado'
}
if ($hagsOn) {
    [void]$gpuChecks.Add((New-Check 'hags' 'Agendamento GPU (HAGS)' $hagsTxt 'ok' 'Medio' "Hardware-Accelerated GPU Scheduling ativo em $winLabel (reduz overhead de CPU em jogos modernos)." ''))
} else {
    [void]$gpuChecks.Add((New-Check 'hags' 'Agendamento GPU (HAGS)' $hagsTxt 'warn' 'Medio' "HAGS está desligado em $winLabel (recomendado com GPUs modernas)." (Get-WinTipPath 'hags')))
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
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Ansi)]
    public struct DISPLAY_DEVICE {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string DeviceKey;
    }
    [DllImport("user32.dll", CharSet=CharSet.Ansi)]
    public static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);
    [DllImport("user32.dll", CharSet=CharSet.Ansi)]
    public static extern bool EnumDisplayDevices(string lpDevice, uint iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, uint dwFlags);
    public static int GetHz(string dev) {
        DEVMODE dm = new DEVMODE();
        dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        if (EnumDisplaySettings(dev, -1, ref dm)) return dm.dmDisplayFrequency;
        return 0;
    }
    public static int GetMaxHz(string dev) {
        DEVMODE cur = new DEVMODE();
        cur.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        if (!EnumDisplaySettings(dev, -1, ref cur)) return 0;
        int maxHz = cur.dmDisplayFrequency;
        DEVMODE m = new DEVMODE();
        m.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        for (int i = 0; i < 500; i++) {
            if (!EnumDisplaySettings(dev, i, ref m)) break;
            if (m.dmPelsWidth == cur.dmPelsWidth && m.dmPelsHeight == cur.dmPelsHeight && m.dmBitsPerPel == cur.dmBitsPerPel) {
                if (m.dmDisplayFrequency > maxHz) maxHz = m.dmDisplayFrequency;
            }
        }
        return maxHz;
    }
    public static string GetPrimaryAdapter() {
        DISPLAY_DEVICE d = new DISPLAY_DEVICE();
        d.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
        for (uint i = 0; EnumDisplayDevices(null, i, ref d, 0); i++) {
            if ((d.StateFlags & 4) != 0) return d.DeviceString;
            d.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
        }
        return "";
    }
}
"@
$scrIdx = 0
foreach ($scr in [System.Windows.Forms.Screen]::AllScreens) {
    $shz = [PcPulseDisp]::GetHz($scr.DeviceName)
    $sMaxHz = [PcPulseDisp]::GetMaxHz($scr.DeviceName)
    $mName = if ($scrIdx -lt $wmiMonNames.Count -and $wmiMonNames[$scrIdx]) { $wmiMonNames[$scrIdx] } else { "Monitor $($scrIdx + 1)" }
    $scrIdx++
    if ($shz -gt 0) {
        [void]$screenInfos.Add([ordered]@{
            name       = $mName
            width      = [int]$scr.Bounds.Width
            height     = [int]$scr.Bounds.Height
            resolution = "$($scr.Bounds.Width)x$($scr.Bounds.Height)"
            hz         = [int]$shz
            maxHz      = [int]$sMaxHz
            primary    = [bool]$scr.Primary
        })
    }
}
# Check if primary monitor is running at its maximum supported refresh rate
$priScr = $screenInfos | Where-Object { $_.primary } | Select-Object -First 1
if (-not $priScr -and $screenInfos.Count -gt 0) { $priScr = $screenInfos[0] }
if ($priScr -and $priScr.hz -gt 0 -and $priScr.maxHz -gt 0) {
    if ($priScr.hz -lt $priScr.maxHz) {
        [void]$gpuChecks.Add((New-Check 'mon_max_hz' 'Monitor no Hz Máximo' "$($priScr.hz)Hz (suporta $($priScr.maxHz)Hz!)" 'action' 'Alto' "Seu monitor principal suporta $($priScr.maxHz)Hz na resolução atual ($($priScr.resolution)), mas o Windows está limitado a $($priScr.hz)Hz!" (Get-WinTipPath 'refresh_rate')))
    } else {
        [void]$gpuChecks.Add((New-Check 'mon_max_hz' 'Monitor no Hz Máximo' "$($priScr.hz)Hz (Máximo do monitor)" 'ok' 'Alto' "Monitor principal operando na taxa máxima suportada ($($priScr.resolution) @ $($priScr.hz)Hz)." ''))
    }
}

# Primary display adapter & DirectX GPU preference check (iGPU vs discrete GPU)
$isLaptop = $false
try {
    $enc = Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($enc -and $enc.ChassisTypes) {
        foreach ($ct in $enc.ChassisTypes) {
            if (@(8,9,10,11,14,30,31,32) -contains [int]$ct) { $isLaptop = $true }
        }
    }
} catch {}
$hasDiscreteGpu = (@($gpus | Where-Object { $_.Name -match 'NVIDIA|Radeon RX|GeForce|RTX|GTX|Arc A|Arc B' }).Count -gt 0)
$priAdapter = [PcPulseDisp]::GetPrimaryAdapter()
$lowPrefGames = New-Object System.Collections.Generic.List[string]
$gpuPrefKey = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
if (Test-Path -LiteralPath $gpuPrefKey) {
    $gpObj = Get-ItemProperty -LiteralPath $gpuPrefKey -ErrorAction SilentlyContinue
    if ($gpObj) {
        foreach ($pr in $gpObj.PSObject.Properties) {
            if ($pr.Name -match '^PS' -or $pr.Name -eq 'DirectXUserGlobalSettings') { continue }
            if ([string]$pr.Value -match 'GpuPreference=1;') {
                $exeName = [System.IO.Path]::GetFileName($pr.Name)
                if ($exeName) { [void]$lowPrefGames.Add($exeName) }
            }
        }
    }
}
if ((-not $isLaptop) -and $hasDiscreteGpu -and ($priAdapter -match 'Intel.*(UHD|Iris|HD Graphics)|AMD Radeon\(TM\) Graphics')) {
    [void]$gpuChecks.Add((New-Check 'gpu_primary_adapter' 'Saída de Vídeo & Preferência GPU' "Cabo na placa-mãe ($priAdapter)" 'action' 'Alto' 'Seu monitor principal está ligado na placa integrada (iGPU) em vez da GPU dedicada!' 'Conecte o cabo HDMI/DisplayPort do monitor principal direto na placa de vídeo dedicada (não na placa-mãe)!'))
} elseif ($hasDiscreteGpu -and $lowPrefGames.Count -gt 0) {
    $lpPreview = ($lowPrefGames | Select-Object -First 4) -join ', '
    [void]$gpuChecks.Add((New-Check 'gpu_primary_adapter' 'Saída de Vídeo & Preferência GPU' "$($lowPrefGames.Count) app(s) em Economia" 'warn' 'Medio' "Forçados na iGPU: $lpPreview." 'Configurações -> Sistema -> Tela -> Elementos gráficos -> selecione cada jogo e defina Alto Desempenho.'))
} elseif ($priAdapter) {
    [void]$gpuChecks.Add((New-Check 'gpu_primary_adapter' 'Saída de Vídeo & Preferência GPU' $priAdapter 'ok' 'Medio' 'Monitor principal usando a placa de vídeo correta e nenhum jogo preso em economia de energia.' ''))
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

$dxGlobal = [string](Get-RegVal 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' 'DirectXUserGlobalSettings')
if ($dxGlobal -match 'AutoHDREnable=0') {
    [void]$gpuChecks.Add((New-Check 'autohdr' 'Auto HDR Global' 'Desativado' 'ok' 'Baixo' 'Evita overhead extra de HDR automático em jogos SDR.' ''))
} elseif ($dxGlobal -match 'AutoHDREnable=1') {
    [void]$gpuChecks.Add((New-Check 'autohdr' 'Auto HDR Global' 'Ativado' 'warn' 'Baixo' 'Auto HDR global está ligado mesmo para jogos competitivos SDR.' (Get-WinTipPath 'autohdr')))
} else {
    [void]$gpuChecks.Add((New-Check 'autohdr' 'Auto HDR Global' 'Padrão' 'ok' 'Baixo' 'Não forçado globalmente.' ''))
}

if ($isWin11) {
    if ($dxGlobal -match 'SwapEffectUpgradeEnable=1') {
        [void]$gpuChecks.Add((New-Check 'windowed_opt' 'Otimização Jogos em Janela' 'Ativada' 'ok' 'Baixo' "SwapEffectUpgrade ativo no $winLabel para menor latência em modo janela/sem bordas." ''))
    } else {
        [void]$gpuChecks.Add((New-Check 'windowed_opt' 'Otimização Jogos em Janela' 'Desativada' 'warn' 'Baixo' "No $winLabel, essa opção reduz input lag em jogos em modo janela sem bordas." (Get-WinTipPath 'windowed_opt')))
    }
}

# VRR & DWM MPO (informational — zero penalty)
$vrrOn = ($dxGlobal -match 'VRROptimizeEnable=1')
$mpoVal = Get-RegVal 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' 'OverlayTestMode'
$vrrTxt = if ($vrrOn) { 'ON' } else { 'Padrão' }
$mpoTxt = if ($mpoVal -eq 5) { 'OFF' } else { 'Ativo' }
[void]$gpuChecks.Add((New-Check 'vrr_mpo' 'VRR & DWM MPO' "VRR $vrrTxt · MPO $mpoTxt" 'info' 'Baixo' 'Informação de sincronização/composição do DWM — não reduz sua nota.' ''))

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

$sb = Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' 'UEFISecureBootEnabled'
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
    [void]$winChecks.Add((New-Check 'power' 'Plano de Energia' 'Economia de Energia' 'action' 'Alto' 'Plano Economia de Energia derruba clocks da CPU e causa stutters graves em jogos!' (Get-WinTipPath 'power_plan') 'goto_apps'))
} else {
    $schemeLabel = if ($scheme -match '\(([^)]+)\)') { $matches[1] } else { 'Outro' }
    [void]$winChecks.Add((New-Check 'power' 'Plano de Energia' $schemeLabel 'warn' 'Medio' 'Planos equilibrados podem ativar PCIe ASPM e Suspensão USB, causando engasgos.' (Get-WinTipPath 'power_plan') 'goto_apps'))
}

# Power sub-settings (AC): PCIe ASPM, USB Selective Suspend & Min CPU state
$aspmVal = Get-PowerAcValue 'SUB_PCIEXPRESS' 'ASPM'
$usbSuspVal = Get-PowerAcValue '2a737441-1930-4402-8d77-b2bebba308a3' '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
$minCpuVal = Get-PowerAcValue 'SUB_PROCESSOR' 'PROCTHROTTLEMIN'
$pwrSubIssues = New-Object System.Collections.Generic.List[string]
if ($null -ne $aspmVal -and $aspmVal -gt 0) { [void]$pwrSubIssues.Add('PCIe ASPM') }
if ($null -ne $usbSuspVal -and $usbSuspVal -eq 1) { [void]$pwrSubIssues.Add('Suspensão USB') }
if ($pwrSubIssues.Count -eq 0) {
    $cpuMinTxt = if ($null -ne $minCpuVal) { " · CPU mín ${minCpuVal}%" } else { '' }
    [void]$winChecks.Add((New-Check 'pwr_sub' 'PCIe ASPM & Suspensão USB' "ASPM OFF · USB OFF$cpuMinTxt" 'ok' 'Medio' 'Sem economia de energia derrubando barramento PCIe ou polling de mouse/teclado na tomada.' ''))
} else {
    [void]$winChecks.Add((New-Check 'pwr_sub' 'PCIe ASPM & Suspensão USB' "$($pwrSubIssues -join ' + ') ativo(s)" 'warn' 'Medio' 'Economia em PCIe ASPM ou Suspensão Seletiva USB pode causar micro-stutters e falhas de polling.' 'Painel de Controle (Win+R -> control powercfg.cpl) -> Alterar configurações do plano -> Alterar configurações de energia avançadas -> desative PCIe ASPM e Suspensão Seletiva USB.' 'goto_apps'))
}

$mmcss = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -ErrorAction SilentlyContinue
$games = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games' -ErrorAction SilentlyContinue
$netThr = [int64]$mmcss.NetworkThrottlingIndex
$netThrOk = ($netThr -eq 4294967295) -or ($netThr -eq -1)
$mmcssOk = $netThrOk -and ([int]$mmcss.SystemResponsiveness -le 10) -and ([int]$games.Priority -ge 6) -and ($games.'Scheduling Category' -eq 'High') -and ($games.'SFIO Priority' -eq 'High')
if ($mmcssOk) {
    [void]$winChecks.Add((New-Check 'mmcss' 'Prioridade Gaming (MMCSS)' 'Otimizado (High)' 'ok' 'Medio' "NetThrottle=OFF | SysResp=$($mmcss.SystemResponsiveness) | Prio=$($games.Priority) | Sched=High | SFIO=High." ''))
} else {
    [void]$winChecks.Add((New-Check 'mmcss' 'Prioridade Gaming (MMCSS)' 'Padrão do Windows' 'action' 'Medio' "SysResp=$($mmcss.SystemResponsiveness), Priority=$($games.Priority), Sched=$($games.'Scheduling Category')." 'Clique em Otimizar Windows 11 (Admin, sem reiniciar).' 'win11'))
}

# Scheduler Win32PrioritySeparation
$w32p = Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' 'Win32PrioritySeparation'
if ($null -ne $w32p) {
    if (@(2, 24, 26, 36, 38, 40) -contains [int]$w32p) {
        [void]$winChecks.Add((New-Check 'win32_prio' 'Scheduler Win32Priority' "$w32p (Ideal p/ Jogos)" 'ok' 'Baixo' 'Prioridade de threads em primeiro plano dentro do padrão recomendado para jogos.' ''))
    } else {
        [void]$winChecks.Add((New-Check 'win32_prio' 'Scheduler Win32Priority' "$w32p (Valor atípico)" 'warn' 'Baixo' 'Valor fora do padrão de baixa latência (pode ter sido alterado por script/otimizador).' 'Valor fora do padrão de baixa latência (recomendado: 2 ou 38/0x26 no PriorityControl).'))
    }
}

# Forced HPET check (Admin only)
if ($isAdmin) {
    $bcd = (bcdedit /enum '{current}' 2>$null) -join "`n"
    if ($bcd -match 'useplatformclock\s+Yes') {
        [void]$winChecks.Add((New-Check 'hpet_bcd' 'Timer HPET (bcdedit)' 'HPET Forçado (useplatformclock=Yes)' 'action' 'Alto' 'Forçar HPET degrada drasticamente o FPS e aumenta latência em CPUs modernas!' 'Abra Prompt como Admin e rode: bcdedit /deletevalue useplatformclock (depois reinicie).'))
    } else {
        [void]$winChecks.Add((New-Check 'hpet_bcd' 'Timer HPET (bcdedit)' 'Padrão moderno (HPET não forçado)' 'ok' 'Medio' 'Windows usando o timer TSC/invariante nativo de baixa latência.' ''))
    }
}

$ptOff = Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' 'PowerThrottlingOff'
if ($ptOff -eq 1) {
    [void]$winChecks.Add((New-Check 'pwr_throttle' 'Power Throttling' 'Desativado' 'ok' 'Medio' 'Windows não estrangula processos em busca de economia de energia.' ''))
} else {
    [void]$winChecks.Add((New-Check 'pwr_throttle' 'Power Throttling' 'Padrão (Ativo)' 'action' 'Medio' 'Pode reduzir clock de processos em background/jogos.' 'Clique em Otimizar Windows 11 (Admin, sem reiniciar).' 'win11'))
}

$gameDvr = Get-RegVal 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled'
$gameDvrPol = Get-RegVal 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR'
$gameMode = Get-RegVal 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled'
if (($gameDvr -eq 0) -or ($gameDvrPol -eq 0)) {
    [void]$winChecks.Add((New-Check 'gamedvr' 'GameDVR (Captura Windows)' 'Desativado' 'ok' 'Medio' 'Nenhuma captura nativa do Xbox Game Bar rodando em 2º plano.' ''))
} else {
    [void]$winChecks.Add((New-Check 'gamedvr' 'GameDVR (Captura Windows)' 'Ativado' 'warn' 'Medio' 'Captura em segundo plano do Windows pode causar quedas de FPS e input lag.' (Get-WinTipPath 'gamedvr') 'win11'))
}
if ($gameMode -eq 1) {
    [void]$winChecks.Add((New-Check 'game_mode' 'Modo de Jogo (Windows)' 'Ativado' 'ok' 'Baixo' 'Windows prioriza o jogo aberto e reduz tarefas de atualização durante a partida.' ''))
} else {
    [void]$winChecks.Add((New-Check 'game_mode' 'Modo de Jogo (Windows)' 'Desativado' 'warn' 'Baixo' 'Ativar o Modo de Jogo ajuda a segurar processos de fundo durante partidas.' (Get-WinTipPath 'game_mode')))
}

# Fast Startup (respect HibernateEnabled — without hibernation, Fast Startup cannot run)
$fastStart = Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
$hiberEnabled = Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'
if ($hiberEnabled -eq 0) {
    [void]$winChecks.Add((New-Check 'fast_startup' 'Inicialização Rápida' 'Desativada (Hibernação OFF)' 'ok' 'Baixo' 'A hibernação do Windows está desligada, então a Inicialização Rápida não está ativa e o PC faz ciclo limpo de kernel/drivers.' ''))
} elseif ($fastStart -eq 1) {
    [void]$winChecks.Add((New-Check 'fast_startup' 'Inicialização Rápida' 'Ativa' 'warn' 'Baixo' 'Com ela ativa, "Desligar" hiberna o kernel em vez de reiniciar drivers de verdade.' (Get-WinTipPath 'fast_startup')))
} else {
    [void]$winChecks.Add((New-Check 'fast_startup' 'Inicialização Rápida' 'Desativada' 'ok' 'Baixo' 'Desligar faz ciclo limpo de kernel e drivers.' ''))
}

# Delivery Optimization (Windows Update P2P)
$doMode = Get-RegVal 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode'
if ($null -eq $doMode) { $doMode = Get-RegVal 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DeliveryOptimization\Config' 'DODownloadMode' }
if ($null -eq $doMode -and $isAdmin) {
    $doMode = Get-RegVal 'Registry::HKEY_USERS\S-1-5-20\Software\Microsoft\Windows\CurrentVersion\DeliveryOptimization\Settings' 'DownloadMode'
}
$doSvcStart = Get-RegVal 'HKLM:\SYSTEM\CurrentControlSet\Services\DoSvc' 'Start'
if ((@(@(0, 99, 100)) -contains [int]$doMode -and $null -ne $doMode) -or ($doSvcStart -eq 4)) {
    [void]$winChecks.Add((New-Check 'win_delivery_opt' 'Windows Update P2P' 'P2P Desativado (Só HTTP)' 'ok' 'Baixo' 'Otimização de Entrega não usa sua internet/disco enviando updates para outros PCs.' ''))
} else {
    [void]$winChecks.Add((New-Check 'win_delivery_opt' 'Windows Update P2P' 'P2P Ativo (Padrão)' 'warn' 'Baixo' 'A Otimização de Entrega pode usar sua banda e disco enviando updates do Windows para outros PCs.' (Get-WinTipPath 'delivery_opt') 'win11'))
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
    [void]$winChecks.Add((New-Check 'startup_bloat' 'Programas na Inicialização' "$startupCount itens" 'warn' 'Medio' "Principais: $startupPreview." (Get-WinTipPath 'startup')))
} else {
    [void]$winChecks.Add((New-Check 'startup_bloat' 'Programas na Inicialização' "$startupCount itens" 'action' 'Medio' "Muitos apps iniciando com o Windows: $startupPreview." (Get-WinTipPath 'startup')))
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

$mouseSpd = [string](Get-RegVal 'HKCU:\Control Panel\Mouse' 'MouseSpeed')
if ($mouseSpd -eq '0') {
    [void]$winChecks.Add((New-Check 'mouse_acc' 'Aceleração do Mouse' 'Desativada (1:1)' 'ok' 'Medio' 'Precisão de mira consistente sem curva artificial do Windows.' ''))
} else {
    [void]$winChecks.Add((New-Check 'mouse_acc' 'Aceleração do Mouse' 'Ativada' 'warn' 'Medio' 'A opção "Aprimorar precisão do ponteiro" atrapalha memória muscular em FPS.' (Get-WinTipPath 'mouse_acc')))
}

# Mouse pointer sensitivity (6/11 = 10)
$mSens = [string](Get-RegVal 'HKCU:\Control Panel\Mouse' 'MouseSensitivity')
if ($mSens -eq '10') {
    [void]$winChecks.Add((New-Check 'mouse_sens' 'Velocidade do Ponteiro Windows' '6/11 (1:1 exato)' 'ok' 'Baixo' 'Sem interpolação ou pulo de pixels no cursor.' ''))
} elseif ($mSens -ne '') {
    [void]$winChecks.Add((New-Check 'mouse_sens' 'Velocidade do Ponteiro Windows' "Nível $mSens/20 (Padrão 1:1 = 10)" 'info' 'Baixo' 'Jogos com Raw Input ignoram essa escala, mas jogos sem Raw Input interpolam pixels fora de 6/11 (10). Não reduz sua nota.' ''))
}

# Sticky Keys (Shift 5x popup)
$skFlags = Get-RegVal 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags'
if ($null -ne $skFlags -and (([int]$skFlags -band 4) -ne 0)) {
    [void]$winChecks.Add((New-Check 'sticky_keys' 'Teclas de Aderência (Shift 5x)' 'Atalho Shift 5x ativo' 'warn' 'Baixo' 'Apertar Shift 5 vezes durante um jogo pode disparar popup e minimizar a tela.' (Get-WinTipPath 'sticky_keys')))
} else {
    [void]$winChecks.Add((New-Check 'sticky_keys' 'Teclas de Aderência (Shift 5x)' 'Atalho desativado' 'ok' 'Baixo' 'Sem risco de popup acidental ao segurar/apertar Shift.' ''))
}

# Visual effects / DWM transparency & Widgets (informational)
$transp = Get-RegVal 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency'
$widgets = Get-RegVal 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarDa'
if (($transp -eq 0) -and ($widgets -eq 0 -or $null -eq $widgets)) {
    [void]$winChecks.Add((New-Check 'visual_dwm' 'Efeitos Visuais & Widgets' 'Limpo (Transparência & Widgets OFF)' 'ok' 'Baixo' 'Interface leve com menos carga no DWM.' ''))
} else {
    $vParts = New-Object System.Collections.Generic.List[string]
    if ($transp -ne 0) { [void]$vParts.Add('Transparência') }
    if ($widgets -eq 1) { [void]$vParts.Add('Widgets') }
    $vTxt = if ($vParts.Count -gt 0) { ($vParts.ToArray() -join ' + ') + ' ativo(s)' } else { 'Padrão' }
    [void]$winChecks.Add((New-Check 'visual_dwm' 'Efeitos Visuais & Widgets' $vTxt 'info' 'Baixo' 'Opcional (não reduz sua nota): desativar transparência e Widgets economiza RAM/GPU do DWM em PCs mais apertados.' ''))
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

# SSD/NVMe temperature cache & check (Admin only)
$diskTempMap = @{}
if ($isAdmin -and $disks.Count -gt 0) {
    $maxDTemp = -1
    $hottestName = ''
    foreach ($dk in $disks) {
        try {
            $rel = $dk | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
            if ($rel -and $rel.Temperature -gt 0) {
                $dt = [int]$rel.Temperature
                $dKey = [string]$dk.DeviceId
                if (-not $dKey) { $dKey = [string]$dk.FriendlyName }
                $diskTempMap[$dKey] = $dt
                if ($dt -gt $maxDTemp) {
                    $maxDTemp = $dt
                    $hottestName = [string]$dk.FriendlyName
                }
            }
        } catch {}
    }
    if ($maxDTemp -gt 0) {
        if ($maxDTemp -le 65) {
            [void]$stoChecks.Add((New-Check 'nvme_temp' 'Temperatura dos SSDs/NVMe' "${maxDTemp}°C ($hottestName)" 'ok' 'Medio' 'Todos os SSDs operando em faixa térmica segura.' ''))
        } elseif ($maxDTemp -le 74) {
            [void]$stoChecks.Add((New-Check 'nvme_temp' 'Temperatura dos SSDs/NVMe' "${maxDTemp}°C ($hottestName)" 'warn' 'Medio' 'SSD aquecendo durante uso intenso.' 'SSD aquecendo — verifique fluxo de ar do gabinete ou dissipador M.2.'))
        } else {
            [void]$stoChecks.Add((New-Check 'nvme_temp' 'Temperatura dos SSDs/NVMe' "${maxDTemp}°C — Throttling! ($hottestName)" 'action' 'Alto' 'SSD muito quente pode sofrer thermal throttling e gerar travadas ao carregar mapas.' 'SSD acima de 75°C sofre thermal throttling e gera stutters ao carregar mapas! Instale dissipador M.2.'))
        }
    }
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

