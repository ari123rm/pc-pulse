# ==========================================================
# SCORE CALCULATION (GLOBAL PC + 22 ISOLATED GAME SCORES)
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
        if ($c.status -eq 'info') { $infoCount++; $cInfo++; continue }
        $w = switch ($c.impact) { 'Alto' { 5.0 } 'Medio' { 3.0 } default { 1.0 } }
        $maxPts += $w; $cMax += $w
        switch ($c.status) {
            'ok' {
                $okCount++; $cOk++; $earnedPts += $w; $cEarn += $w
                [void]$winsList.Add([ordered]@{ id=$c.id; title=$c.title; value=$c.value; category=$cat.title; impact=$c.impact; gainedPts=[math]::Round($w, 1) })
            }
            'warn' {
                $warnCount++; $cWarn++; $g = $w * 0.55; $earnedPts += $g; $cEarn += $g
                [void]$deductionsList.Add([ordered]@{ id=$c.id; title=$c.title; value=$c.value; category=$cat.title; status='warn'; impact=$c.impact; lostPts=[math]::Round($w - $g, 1); maxPts=[math]::Round($w, 1); fix=$c.fix; fixAction=$c.fixAction })
            }
            'action' {
                $actCount++; $cAct++
                [void]$deductionsList.Add([ordered]@{ id=$c.id; title=$c.title; value=$c.value; category=$cat.title; status='action'; impact=$c.impact; lostPts=[math]::Round($w, 1); maxPts=[math]::Round($w, 1); fix=$c.fix; fixAction=$c.fixAction })
            }
        }
    }
    $cPct = if ($cMax -gt 0) { [int][math]::Round(($cEarn / $cMax) * 100, 0) } else { 100 }
    [void]$perCatList.Add([ordered]@{ id=$cat.id; title=$cat.title; earned=[math]::Round($cEarn, 1); max=[math]::Round($cMax, 1); pct=$cPct; ok=$cOk; warn=$cWarn; action=$cAct; info=$cInfo })
}

$score = if ($maxPts -gt 0) { [math]::Round(($earnedPts / $maxPts) * 100, 0) } else { 100 }
$grade = if ($score -ge 92) { 'S' } elseif ($score -ge 82) { 'A' } elseif ($score -ge 70) { 'B' } elseif ($score -ge 55) { 'C' } else { 'D' }
$deductionsSorted = @($deductionsList | Sort-Object { $_.lostPts } -Descending)
$winsSorted = @($winsList | Sort-Object { $_.gainedPts } -Descending)

$checkById = @{}
foreach ($chk in $allChecks) { $checkById[$chk.id] = $chk }

function Build-GameScore {
    param($meta, $gameChecksList, [string[]]$pcIds)
    $gEarned = 0.0; $gMax = 0.0; $gOk = 0; $gWarn = 0; $gAct = 0
    $cfgOut = New-Object System.Collections.Generic.List[object]
    $gfxOut = New-Object System.Collections.Generic.List[object]
    $pcOut  = New-Object System.Collections.Generic.List[object]
    $gDed   = New-Object System.Collections.Generic.List[object]
    $gWin   = New-Object System.Collections.Generic.List[object]

    $combined = New-Object System.Collections.Generic.List[object]
    if ($gameChecksList) {
        foreach ($gc in $gameChecksList) {
            if ($gc) { [void]$combined.Add(@{ Item = $gc; Scope = 'game'; Group = $(if ($gc.group) { $gc.group } else { 'config' }) }) }
        }
    }
    foreach ($pidKey in $pcIds) {
        if ($checkById.ContainsKey($pidKey)) {
            [void]$combined.Add(@{ Item = $checkById[$pidKey]; Scope = 'pc'; Group = 'pc' })
        }
    }

    foreach ($entry in $combined) {
        $item = $entry.Item; $scopeTag = $entry.Scope; $grp = $entry.Group
        $copy = [ordered]@{
            id=$item.id; title=$item.title; value=$item.value; status=$item.status
            impact=$item.impact; detail=$item.detail; fix=$item.fix; fixAction=$item.fixAction
            scope=$scopeTag; group=$grp
        }
        if ($grp -eq 'graphics') { [void]$gfxOut.Add($copy) }
        elseif ($grp -eq 'config') { [void]$cfgOut.Add($copy) }
        else { [void]$pcOut.Add($copy) }

        if ($item.status -eq 'info') { continue }
        $w = switch ($item.impact) { 'Alto' { 5.0 } 'Medio' { 3.0 } default { 1.0 } }
        $gMax += $w
        if ($item.status -eq 'ok') {
            $gOk++; $gEarned += $w
            [void]$gWin.Add([ordered]@{ id=$item.id; title=$item.title; value=$item.value; impact=$item.impact; scope=$scopeTag; group=$grp; gainedPts=[math]::Round($w, 1) })
        } elseif ($item.status -eq 'warn') {
            $gWarn++; $g = $w * 0.55; $gEarned += $g
            [void]$gDed.Add([ordered]@{ id=$item.id; title=$item.title; value=$item.value; status='warn'; impact=$item.impact; scope=$scopeTag; group=$grp; lostPts=[math]::Round($w - $g, 1); maxPts=[math]::Round($w, 1); fix=$item.fix; fixAction=$item.fixAction })
        } elseif ($item.status -eq 'action') {
            $gAct++
            [void]$gDed.Add([ordered]@{ id=$item.id; title=$item.title; value=$item.value; status='action'; impact=$item.impact; scope=$scopeTag; group=$grp; lostPts=[math]::Round($w, 1); maxPts=[math]::Round($w, 1); fix=$item.fix; fixAction=$item.fixAction })
        }
    }

    $gScore = if ($gMax -gt 0) { [int][math]::Round(($gEarned / $gMax) * 100, 0) } else { 100 }
    $gGrade = if ($gScore -ge 92) { 'S' } elseif ($gScore -ge 82) { 'A' } elseif ($gScore -ge 70) { 'B' } elseif ($gScore -ge 55) { 'C' } else { 'D' }
    return [ordered]@{
        id             = $meta.id
        name           = $meta.name
        genre          = $meta.genre
        platform       = $meta.platform
        installed      = [bool]$meta.installed
        fpsSupport     = $meta.fpsSupport
        hasConfig      = [bool]$meta.hasConfig
        hasGraphics    = [bool]$meta.hasGraphics
        configSummary  = $meta.configSummary
        installNote    = $meta.installNote
        score          = $gScore
        grade          = $gGrade
        earnedPts      = [math]::Round($gEarned, 1)
        maxPts         = [math]::Round($gMax, 1)
        okCount        = $gOk
        warnCount      = $gWarn
        actionCount    = $gAct
        configChecks   = $cfgOut.ToArray()
        graphicsChecks = $gfxOut.ToArray()
        pcChecks       = $pcOut.ToArray()
        deductions     = @($gDed | Sort-Object { $_.lostPts } -Descending)
        wins           = @($gWin | Sort-Object { $_.gainedPts } -Descending)
    }
}

$gameScores = [ordered]@{}
foreach ($meta in $catalogEntries) {
    $prof = $gameProfiles[$meta.id]
    $gameScores[$meta.id] = Build-GameScore $meta $prof.checks $prof.pcIds
}

# ==========================================================
# FULL PC INVENTORY (specsFull) FOR "MEU PC" TAB
# ==========================================================
$ramSticksDetail = New-Object System.Collections.Generic.List[object]
foreach ($st in $sticks) {
    $capGb = if ($st.Capacity) { [math]::Round([double]$st.Capacity / 1GB, 0) } else { 0 }
    [void]$ramSticksDetail.Add([ordered]@{
        slot=([string]$st.DeviceLocator).Trim(); manufacturer=([string]$st.Manufacturer).Trim()
        capacityGb=[int]$capGb; speedMhz=[int]$st.ConfiguredClockSpeed
        voltageMv=[int]$st.ConfiguredVoltage; partNumber=([string]$st.PartNumber).Trim()
    })
}

$gpuFullList = New-Object System.Collections.Generic.List[object]
foreach ($gc in $gpus) {
    if ($gc.Name -match 'Microsoft Basic') { continue }
    $isPrimary = ($gc.Name -eq $gpuSpecName)
    $vram = if ($isPrimary -and $gpuVramGb -gt 0) { $gpuVramGb } elseif ($gc.AdapterRAM) { [math]::Round([double]$gc.AdapterRAM / 1GB, 1) } else { 0 }
    [void]$gpuFullList.Add([ordered]@{
        name=[string]$gc.Name; vramGb=$vram
        driverVersion=$(if ($isPrimary) { $gpuSpecDriver } else { [string]$gc.DriverVersion })
        driverDate=$(if ($gc.DriverDate) { $gc.DriverDate.ToString('dd/MM/yyyy') } else { '-' })
        tempC=$(if ($isPrimary -and $null -ne $gpuTempNum) { $gpuTempNum } else { $null })
        clocks=$(if ($isPrimary) { $gpuClocksStr } else { '-' })
        power=$(if ($isPrimary) { $gpuPowerStr } else { '-' })
        rebarMb=$(if ($isPrimary) { [int]$gpuRebarMb } else { 0 })
        hags=[bool]$hagsOn
    })
}

$diskFullList = New-Object System.Collections.Generic.List[object]
foreach ($dk in $disks) {
    $dTemp = $null
    $dKey = [string]$dk.DeviceId
    if (-not $dKey) { $dKey = [string]$dk.FriendlyName }
    if ($diskTempMap -and $diskTempMap.ContainsKey($dKey)) {
        $dTemp = [int]$diskTempMap[$dKey]
    }
    [void]$diskFullList.Add([ordered]@{
        model=[string]$dk.FriendlyName; bus=[string]$dk.BusType; mediaType=[string]$dk.MediaType
        sizeGb=[int][math]::Round([double]$dk.Size / 1GB, 0); health=[string]$dk.HealthStatus; tempC=$dTemp
    })
}

$volFullList = New-Object System.Collections.Generic.List[object]
foreach ($v in $fixedVols) {
    $tGb = [math]::Round($v.Size / 1GB, 0)
    $fGb = [math]::Round($v.SizeRemaining / 1GB, 1)
    $uPct = [math]::Round((($v.Size - $v.SizeRemaining) / $v.Size) * 100, 0)
    [void]$volFullList.Add([ordered]@{
        drive="$($v.DriveLetter):"; label=[string]$v.FileSystemLabel; fs=[string]$v.FileSystem
        freeGb=$fGb; totalGb=[int]$tGb; usedPct=[int]$uPct
    })
}

$netIpv4 = ''; $netDns4 = @(); $netDns6 = @(); $netDrvVer = '-'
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
try { $audioList = @(Get-CimInstance Win32_SoundDevice -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'OK' } | Select-Object -ExpandProperty Name -Unique | Select-Object -First 8) } catch {}
$osDispVer = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).DisplayVersion
$tpmState = 'Requer Admin'
if ($isAdmin) {
    $tpmState = 'Indisponível'
    try {
        $tpmObj = if ($tpmObjCached) { $tpmObjCached } else { Get-CimInstance -Namespace root\CIMV2\Security\MicrosoftTpm -ClassName Win32_Tpm -ErrorAction SilentlyContinue }
        if ($tpmObj) { $tpmState = if ($tpmObj.IsEnabled_InitialValue) { "Ativo (v$($tpmObj.SpecVersion.Split(',')[0]))" } else { 'Desativado' } }
    } catch {}
}

$specsFull = [ordered]@{
    cpu = [ordered]@{ name=$cpuName; cores=$cores; threads=$threads; socket=([string]$cpu.SocketDesignation).Trim(); maxClockMhz=[int]$cpu.MaxClockSpeed; l2Kb=[int]$cpu.L2CacheSize; l3Kb=[int]$cpu.L3CacheSize; virtualization=[bool]$cpu.VirtualizationFirmwareEnabled }
    motherboard = [ordered]@{ manufacturer=([string]$board.Manufacturer).Trim(); product=([string]$board.Product).Trim(); biosVersion=$biosVer; biosDate=$biosDateStr; biosAgeDays=[int]$biosAgeDays; secureBoot=($sb -eq 1); tpm=$tpmState; vbsStatus=$vbsStatus }
    ram = [ordered]@{ totalGb=$ramTotalGB; freeGb=$ramFreeGB; usedPct=[int]$ramUsedPct; type=$(if ($sticks.Count -gt 0) { $ramType } else { 'DDR' }); speedMhz=$(if ($sticks.Count -gt 0) { [int]$minClk } else { 0 }); voltageMv=$(if ($sticks.Count -gt 0) { [int]$volt } else { 0 }); slotCount=$sticks.Count; sticks=$ramSticksDetail.ToArray() }
    gpus=$gpuFullList.ToArray(); monitors=$screenInfos.ToArray(); disks=$diskFullList.ToArray(); volumes=$volFullList.ToArray()
    network = [ordered]@{ adapter=$(if ($activeNet) { [string]$activeNet.Name } else { 'Offline' }); description=$(if ($activeNet) { [string]$activeNet.InterfaceDescription } else { '-' }); linkSpeed=$(if ($activeNet) { [string]$activeNet.LinkSpeed } else { '-' }); driverVersion=$netDrvVer; ipv4=$netIpv4; gateway=[string]$gw; dns4=$netDns4; dns6=$netDns6; warpStatus=$(if ($warpInstalled) { if ($warpUp) { 'Conectado' } else { 'Desconectado' } } else { 'Não instalado' }) }
    system = [ordered]@{ os=$osShort; winLabel=$winLabel; displayVersion=[string]$osDispVer; build=[string]$os.BuildNumber; uptimeHours=$uptimeH; computerName=$env:COMPUTERNAME; antivirus=$avDisplay; startupCount=[int]$startupCount; tempMb=[int]$tempMb; audioDevices=$audioList }
}

$scanSw.Stop()
$scannerWarnings = New-Object System.Collections.Generic.List[string]
foreach ($er in $Error) {
    $msg = [string]$er.Exception.Message
    if (-not $msg) { continue }
    if ($msg -match 'Não foi encontrado nenhum evento|No events were found|amdkmdag|amdwddmg|provedor de eventos|provider') { continue }
    $ln = if ($er.InvocationInfo) { $er.InvocationInfo.ScriptLineNumber } else { 0 }
    $entry = "L${ln}: $msg"
    if (-not $scannerWarnings.Contains($entry) -and $scannerWarnings.Count -lt 25) { [void]$scannerWarnings.Add($entry) }
}

$result = [ordered]@{
    version        = $AppVersion
    timestamp      = (Get-Date -Format 'dd/MM/yyyy HH:mm:ss')
    computerName   = $env:COMPUTERNAME
    meta           = [ordered]@{ psVersion=$PSVersionTable.PSVersion.ToString(); durationMs=[int]$scanSw.ElapsedMilliseconds; isAdmin=[bool]$isAdmin; warnings=$scannerWarnings.ToArray(); debugTrace=$diagTrace.ToArray() }
    score          = [int]$score
    grade          = $grade
    counts         = [ordered]@{ ok=$okCount; warn=$warnCount; action=$actCount; info=$infoCount; total=$allChecks.Count }
    scoreBreakdown = [ordered]@{ earnedPts=[math]::Round($earnedPts, 1); maxPts=[math]::Round($maxPts, 1); perCategory=$perCatList.ToArray(); deductions=$deductionsSorted; wins=$winsSorted }
    specs          = [ordered]@{ cpu=$cpuName; cpuCores="${cores}C/${threads}T"; gpu=$gpuSpecName; gpuDriver=$gpuSpecDriver; gpuTemp=$gpuSpecTemp; ram=$ramSummary; motherboard="$($board.Manufacturer) $($board.Product)".Trim(); bios="$biosVer ($biosDateStr)"; os=$osShort; monitor=$monSummary; network=$netSummary }
    specsFull      = $specsFull
    valorantNet    = $valorantNet.ToArray()
    supportedGames = $catalogEntries.ToArray()
    gameScores     = $gameScores
    categories     = $categories
    runningApps    = $runningApps
    games          = [ordered]@{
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
