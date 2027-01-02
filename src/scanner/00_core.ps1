param(
    [string]$OutFile = '',
    [string]$AppVersion = '3.0.0'
)
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'SilentlyContinue'
$Error.Clear()
$scanSw = [System.Diagnostics.Stopwatch]::StartNew()

$invCulture = [System.Globalization.CultureInfo]::InvariantCulture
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
        [string]$fixAction = '',
        [string]$group = 'config'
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
        group     = $group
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

$osBuild = [int]$os.BuildNumber
$isWin11 = ($osBuild -ge 22000)
$isWin11_24H2 = ($osBuild -ge 26100)
$winLabel = if ($isWin11_24H2) { 'Windows 11 (24H2+)' } elseif ($isWin11) { 'Windows 11' } else { 'Windows 10' }

$diagTrace = New-Object System.Collections.Generic.List[string]
$phaseSw = [System.Diagnostics.Stopwatch]::StartNew()

function Add-Trace {
    param([string]$tag, [string]$msg)
    if ($diagTrace.Count -lt 500) {
        $clean = ([string]$msg) -replace "`r|`n", ' '
        [void]$diagTrace.Add("[$tag] $clean")
    }
}

function Mark-Phase {
    param([string]$name)
    Add-Trace 'PHASE' "$name concluído em $($phaseSw.ElapsedMilliseconds) ms"
    $phaseSw.Restart()
}

Add-Trace 'SYS' "OS='$($os.Caption)' Build=$osBuild Label='$winLabel' Admin=$isAdmin PS=$($PSVersionTable.PSVersion) Boot=$bootTime"

function Get-RegVal {
    param([string]$path, [string]$name)
    try {
        if (-not (Test-Path -LiteralPath $path)) { return $null }
        $item = Get-ItemProperty -LiteralPath $path -ErrorAction SilentlyContinue
        if ($null -eq $item) { return $null }
        $prop = $item.PSObject.Properties[$name]
        if ($null -eq $prop) { return $null }
        return $prop.Value
    } catch {
        return $null
    }
}

function Get-PowerAcValue {
    param([string]$sub, [string]$setting)
    try {
        $out = (powercfg /query SCHEME_CURRENT $sub $setting 2>$null) -join "`n"
        if (-not $out) { return $null }
        $ms = [regex]::Matches($out, '0x([0-9a-fA-F]{8})')
        if ($ms.Count -ge 2) {
            return [Convert]::ToInt32($ms[$ms.Count - 2].Groups[1].Value, 16)
        }
    } catch {}
    return $null
}

function Get-WinTipPath {
    param([string]$topic)
    switch ($topic) {
        'hags' {
            if ($isWin11_24H2) { return 'Configurações -> Sistema -> Tela -> Elementos gráficos -> Configurações gráficas avançadas -> ative Agendamento de GPU acelerado por hardware.' }
            if ($isWin11) { return 'Configurações -> Sistema -> Tela -> Elementos gráficos -> Alterar configurações gráficas padrão -> ative Agendamento de GPU acelerado por hardware.' }
            return 'Configurações -> Sistema -> Vídeo -> Configurações de elementos gráficos -> ative Agendamento de GPU acelerado por hardware.'
        }
        'windowed_opt' {
            if ($isWin11_24H2) { return 'Configurações -> Sistema -> Tela -> Elementos gráficos -> ligue Otimizações para jogos em janela.' }
            return 'Configurações -> Sistema -> Tela -> Elementos gráficos -> Alterar configurações gráficas padrão -> ligue Otimizações para jogos em janela.'
        }
        'autohdr' {
            if ($isWin11) { return 'Configurações -> Sistema -> Tela -> Elementos gráficos -> desative HDR Automático.' }
            return 'Configurações -> Sistema -> Vídeo -> Configurações do Windows HD Color -> desative HDR.'
        }
        'fast_startup' {
            return 'Painel de Controle clássico (Win+R -> control powercfg.cpl) -> Escolher a função dos botões de energia -> Alterar configurações não disponíveis no momento -> desmarque Ligar inicialização rápida.'
        }
        'power_plan' {
            return 'Painel de Controle clássico (Win+R -> control powercfg.cpl) -> selecione Alto desempenho (ou use a aba Apps & Limpeza).'
        }
        'gamedvr' {
            if ($isWin11) { return 'Configurações -> Jogos -> Capturas -> desative Gravar o que aconteceu (ou clique em Otimizar Win11).' }
            return 'Configurações -> Jogos -> Capturas -> desative Gravação em segundo plano (ou clique em Otimizar Win11).'
        }
        'game_mode' {
            return 'Configurações -> Jogos -> Modo de Jogo -> Ativado.'
        }
        'mouse_acc' {
            if ($isWin11) { return 'Configurações -> Bluetooth e dispositivos -> Mouse -> Configurações adicionais do mouse -> Opções do Ponteiro -> desmarque Aprimorar precisão do ponteiro.' }
            return 'Configurações -> Dispositivos -> Mouse -> Opções adicionais de mouse -> Opções do Ponteiro -> desmarque Aprimorar precisão do ponteiro.'
        }
        'refresh_rate' {
            if ($isWin11) { return 'Configurações -> Sistema -> Tela -> Exibição avançada -> selecione a maior taxa de atualização disponível.' }
            return 'Configurações -> Sistema -> Vídeo -> Configurações avançadas de tela -> selecione a maior taxa de atualização.'
        }
        'delivery_opt' {
            if ($isWin11) { return 'Configurações -> Windows Update -> Opções avançadas -> Otimização de Entrega -> desative Permitir downloads de outros dispositivos (ou clique em Otimizar Win11).' }
            return 'Configurações -> Atualização e Segurança -> Otimização de Entrega -> desative Permitir downloads de outros computadores (ou clique em Otimizar Win11).'
        }
        'sticky_keys' {
            if ($isWin11) { return 'Configurações -> Acessibilidade -> Teclado -> Teclas de Aderência -> desative o atalho de teclado (Shift 5x).' }
            return 'Configurações -> Facilidade de Acesso -> Teclado -> desative Permitir que a tecla de atalho inicie as Teclas de Aderência.'
        }
        'startup' {
            if ($isWin11) { return 'Desative o que não usa no Gerenciador de Tarefas (Ctrl+Shift+Esc) -> Aplicativos de inicialização.' }
            return 'Desative o que não usa no Gerenciador de Tarefas (Ctrl+Shift+Esc) -> Inicializar.'
        }
        default { return '' }
    }
}
