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
