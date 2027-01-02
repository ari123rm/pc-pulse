use std::env;
use std::fs;
use std::os::windows::process::CommandExt;
use std::path::PathBuf;
use std::process::Command;
use std::time::Instant;

use crate::core::logger::log_line;
use crate::core::runner::{encode_utf16le_b64, run_clean_temp, CREATE_NO_WINDOW};

pub fn set_clipboard(text: &str) -> Result<(), String> {
    let tmp = env::temp_dir().join("pc_pulse_clip.txt");
    fs::write(&tmp, text.as_bytes()).map_err(|e| e.to_string())?;
    let script = format!(
        "[System.IO.File]::ReadAllText('{}', [System.Text.Encoding]::UTF8) | Set-Clipboard",
        tmp.to_string_lossy().replace('\'', "''")
    );
    let status = Command::new("powershell")
        .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", &script])
        .creation_flags(CREATE_NO_WINDOW)
        .status()
        .map_err(|e| e.to_string())?;
    let _ = fs::remove_file(&tmp);
    if status.success() {
        Ok(())
    } else {
        Err("Falha ao copiar para a área de transferência".into())
    }
}

pub fn export_report(text: &str) -> Result<PathBuf, String> {
    let desktop = env::var("USERPROFILE")
        .map(PathBuf::from)
        .unwrap_or_else(|_| env::temp_dir())
        .join("Desktop");
    let ts_out = Command::new("powershell")
        .args(["-NoProfile", "-Command", "Get-Date -Format 'yyyyMMdd_HHmm'"])
        .creation_flags(CREATE_NO_WINDOW)
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
        .unwrap_or_else(|_| "report".to_string());
    let path = desktop.join(format!("PC_Pulse_Relatorio_{ts_out}.txt"));
    fs::write(&path, text).map_err(|e| e.to_string())?;
    Ok(path)
}

pub fn is_safe_app_name(name: &str) -> bool {
    const BLOCKLIST: &[&str] = &[
        "system",
        "idle",
        "registry",
        "csrss",
        "lsass",
        "wininit",
        "winlogon",
        "services",
        "smss",
        "svchost",
        "dwm",
        "explorer",
        "vgc",
        "vgtray",
        "valorant",
        "valorant-win64-shipping",
        "pcpulse",
        "pcpulse_setup",
        "msmpeng",
        "nissrv",
        "audiodg",
    ];
    let trimmed = name.trim();
    if trimmed.is_empty() || trimmed.len() > 100 {
        return false;
    }
    let lower = trimmed.to_ascii_lowercase();
    if BLOCKLIST.contains(&lower.as_str()) {
        return false;
    }
    trimmed
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_' | ' '))
}

pub fn run_manage_apps(close: Vec<String>, lower: Vec<String>, high_power: bool) -> String {
    log_line(
        "INFO",
        "APPS",
        &format!(
            "Aplicando limpeza: close={} lower={} high_power={}",
            close.len(),
            lower.len(),
            high_power
        ),
    );
    let close_clean: Vec<String> = close.into_iter().filter(|n| is_safe_app_name(n)).collect();
    let lower_clean: Vec<String> = lower.into_iter().filter(|n| is_safe_app_name(n)).collect();

    if close_clean.is_empty() && lower_clean.is_empty() && !high_power {
        return "Nenhum app selecionado para ajustar.".into();
    }

    let pid = std::process::id();
    let tmp_in = env::temp_dir().join(format!("pcpulse_apps_in_{pid}.json"));
    let tmp_out = env::temp_dir().join(format!("pcpulse_apps_out_{pid}.txt"));
    let payload = serde_json::json!({
        "close": close_clean,
        "lower": lower_clean,
        "highPower": high_power,
    });
    if let Err(e) = fs::write(&tmp_in, payload.to_string().as_bytes()) {
        return format!("Falha ao preparar lista de apps: {e}");
    }
    let _ = fs::remove_file(&tmp_out);

    let in_esc = tmp_in.to_string_lossy().replace('\'', "''");
    let out_esc = tmp_out.to_string_lossy().replace('\'', "''");
    let ps = format!(
        r#"
$ErrorActionPreference = 'SilentlyContinue'
$cfg = [System.IO.File]::ReadAllText('{in_esc}', [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$closedGroups = 0
$closedProcs = 0
$freedMb = 0
$loweredProcs = 0
if ($cfg.highPower) {{
    powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c | Out-Null
}}
$allProcs = @(Get-Process)
foreach ($name in @($cfg.close)) {{
    $targets = @($allProcs | Where-Object {{ $_.Name -ieq $name }})
    if ($targets.Count -gt 0) {{
        $closedGroups++
        foreach ($p in $targets) {{
            try {{
                $freedMb += [math]::Round($p.WorkingSet64 / 1MB, 0)
                Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
                $closedProcs++
            }} catch {{}}
        }}
    }}
}}
foreach ($name in @($cfg.lower)) {{
    $targets = @($allProcs | Where-Object {{ $_.Name -ieq $name }})
    foreach ($p in $targets) {{
        try {{
            $p.PriorityClass = 'BelowNormal'
            $loweredProcs++
        }} catch {{}}
    }}
}}
$parts = New-Object System.Collections.Generic.List[string]
if ($closedGroups -gt 0) {{ [void]$parts.Add("$closedGroups app(s) fechado(s) (~$freedMb MB)") }}
if ($loweredProcs -gt 0) {{ [void]$parts.Add("$loweredProcs processo(s) rebaixado(s)") }}
if ($cfg.highPower) {{ [void]$parts.Add("Alto Desempenho ativado") }}
$msg = if ($parts.Count -gt 0) {{ "Concluído: " + ($parts -join " · ") + "." }} else {{ "Nenhuma alteração necessária." }}
[System.IO.File]::WriteAllText('{out_esc}', $msg, [System.Text.UTF8Encoding]::new($false))
"#
    );
    let encoded = encode_utf16le_b64(&ps);
    let res = Command::new("powershell")
        .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", &encoded])
        .creation_flags(CREATE_NO_WINDOW)
        .status();
    let _ = fs::remove_file(&tmp_in);

    match res {
        Ok(s) if s.success() => {
            let msg = fs::read_to_string(&tmp_out)
                .unwrap_or_else(|_| "Apps ajustados com sucesso.".into())
                .trim()
                .to_string();
            let _ = fs::remove_file(&tmp_out);
            log_line("INFO", "APPS", &msg);
            msg
        }
        Ok(s) => {
            let _ = fs::remove_file(&tmp_out);
            let msg = "Não foi possível aplicar algumas alterações (verifique permissões).".to_string();
            log_line("WARN", "APPS", &format!("{msg} (code={:?})", s.code()));
            msg
        }
        Err(e) => {
            let _ = fs::remove_file(&tmp_out);
            let msg = format!("Erro ao ajustar apps: {e}");
            log_line("ERROR", "APPS", &msg);
            msg
        }
    }
}

pub fn run_competitive_mode() -> String {
    let close = vec![
        "steam",
        "steamwebhelper",
        "jetbrains-toolbox",
        "Microsoft.CmdPal.UI",
        "TranslucentTB",
        "WidgetBoard",
        "PhoneExperienceHost",
        "CrossDeviceResume",
        "IGCC",
        "Taskmgr",
    ]
    .into_iter()
    .map(String::from)
    .collect();
    let lower = vec![
        "Discord",
        "Overwolf",
        "OverwolfBrowser",
        "OverwolfHelper",
        "OverwolfHelper64",
        "TRIGGERcmdAgent",
        "Riot Client",
        "EpicWebHelper",
        "opera",
    ]
    .into_iter()
    .map(String::from)
    .collect();
    run_manage_apps(close, lower, true)
}

fn launch_elevated_bat(name: &str, content: &str) -> Result<String, String> {
    let started = Instant::now();
    log_line("INFO", "FIX", &format!("Solicitando execução elevada: {name}"));
    let path = env::temp_dir().join(format!("pcpulse_{name}.bat"));
    if let Err(e) = fs::write(&path, content) {
        let msg = format!("Falha ao criar script {name}: {e}");
        log_line("ERROR", "FIX", &msg);
        return Err(msg);
    }
    let ps = format!(
        "Start-Process -FilePath '{}' -Verb RunAs -Wait",
        path.to_string_lossy().replace('\'', "''")
    );
    let status = Command::new("powershell")
        .args(["-NoProfile", "-Command", &ps])
        .creation_flags(CREATE_NO_WINDOW)
        .status()
        .map_err(|e| {
            let msg = format!("Falha ao invocar PowerShell RunAs ({name}): {e}");
            log_line("ERROR", "FIX", &msg);
            msg
        })?;
    let elapsed = started.elapsed().as_millis();
    if status.success() {
        log_line("INFO", "FIX", &format!("Fix '{name}' concluído em {elapsed} ms"));
        Ok("Otimização aplicada! Reanalisando o PC automaticamente...".into())
    } else {
        let msg = "Operação cancelada no UAC ou falhou ao executar como Administrador.".to_string();
        log_line("WARN", "FIX", &format!("Fix '{name}' cancelado/falhou em {elapsed} ms (code={:?})", status.code()));
        Err(msg)
    }
}

pub fn handle_fix(action: &str) -> Result<String, String> {
    match action {
        "competitive" => Ok(run_competitive_mode()),
        "clean_temp" => Ok(run_clean_temp()),
        "win11" => launch_elevated_bat(
            "win11",
            "@echo off\r\n\
title PC Pulse - Otimizar Windows 11\r\n\
echo Aplicando MMCSS Gaming, PowerThrottlingOff, GameDVR OFF, DeliveryOptimization P2P OFF, IntelHaxm OFF e XboxService Manual...\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\" /v NetworkThrottlingIndex /t REG_DWORD /d 4294967295 /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\" /v SystemResponsiveness /t REG_DWORD /d 10 /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\\Tasks\\Games\" /v \"GPU Priority\" /t REG_DWORD /d 8 /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\\Tasks\\Games\" /v Priority /t REG_DWORD /d 6 /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\\Tasks\\Games\" /v \"Scheduling Category\" /t REG_SZ /d \"High\" /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\\Tasks\\Games\" /v \"SFIO Priority\" /t REG_SZ /d \"High\" /f >nul\r\n\
reg add \"HKLM\\SYSTEM\\CurrentControlSet\\Control\\Power\\PowerThrottling\" /v PowerThrottlingOff /t REG_DWORD /d 1 /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Policies\\Microsoft\\Windows\\GameDVR\" /v AllowGameDVR /t REG_DWORD /d 0 /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Policies\\Microsoft\\Windows\\DeliveryOptimization\" /v DODownloadMode /t REG_DWORD /d 0 /f >nul\r\n\
sc config IntelHaxm start= disabled >nul 2>&1\r\n\
sc config XboxService start= demand >nul 2>&1\r\n\
echo.\r\n\
echo Concluido! Reanalisando o PC automaticamente...\r\n\
timeout /t 2 /nobreak >nul\r\n",
        ),
        "network" => launch_elevated_bat(
            "network",
            "@echo off\r\n\
title PC Pulse - Otimizar Rede\r\n\
echo Expandindo portas UDP (16k -^> 55k)...\r\n\
netsh int ipv4 set dynamicport udp start=10000 num=55000\r\n\
netsh int ipv6 set dynamicport udp start=10000 num=55000\r\n\
echo Configurando DNS Cloudflare (1.1.1.1 / 1.0.0.1 + IPv6) na interface Ethernet...\r\n\
netsh interface ipv4 set dnsservers name=\"Ethernet\" static 1.1.1.1 primary validate=no\r\n\
netsh interface ipv4 add dnsservers name=\"Ethernet\" 1.0.0.1 index=2 validate=no\r\n\
netsh interface ipv6 set dnsservers name=\"Ethernet\" static 2606:4700:4700::1111 primary validate=no\r\n\
netsh interface ipv6 add dnsservers name=\"Ethernet\" 2606:4700:4700::1001 index=2 validate=no\r\n\
echo Desativando TCP RSC...\r\n\
netsh int tcp set global rsc=disabled\r\n\
echo Limpando cache DNS...\r\n\
ipconfig /flushdns\r\n\
echo.\r\n\
echo Concluido! Reanalisando o PC automaticamente...\r\n\
timeout /t 2 /nobreak >nul\r\n",
        ),
        "hyperv_off" => launch_elevated_bat(
            "hyperv_off",
            "@echo off\r\n\
title PC Pulse - Hyper-V/VBS OFF (Modo Jogo)\r\n\
bcdedit /set hypervisorlaunchtype off\r\n\
reg add \"HKLM\\SYSTEM\\CurrentControlSet\\Control\\DeviceGuard\" /v EnableVirtualizationBasedSecurity /t REG_DWORD /d 0 /f >nul\r\n\
reg add \"HKLM\\SYSTEM\\CurrentControlSet\\Control\\DeviceGuard\\Scenarios\\HypervisorEnforcedCodeIntegrity\" /v Enabled /t REG_DWORD /d 0 /f >nul\r\n\
echo.\r\n\
echo [AVISO] Docker/WSL nao abrem enquanto estiver OFF.\r\n\
choice /c SN /m \"Reiniciar o PC agora para aplicar\"\r\n\
if errorlevel 2 (echo Aplicara no proximo boot. & timeout /t 2 /nobreak >nul & exit /b 0)\r\n\
shutdown /r /t 3\r\n",
        ),
        "hyperv_on" => launch_elevated_bat(
            "hyperv_on",
            "@echo off\r\n\
title PC Pulse - Hyper-V/VBS ON (Modo Docker)\r\n\
bcdedit /set hypervisorlaunchtype auto\r\n\
reg add \"HKLM\\SYSTEM\\CurrentControlSet\\Control\\DeviceGuard\" /v EnableVirtualizationBasedSecurity /t REG_DWORD /d 1 /f >nul\r\n\
echo.\r\n\
choice /c SN /m \"Reiniciar o PC agora para aplicar\"\r\n\
if errorlevel 2 (echo Aplicara no proximo boot. & timeout /t 2 /nobreak >nul & exit /b 0)\r\n\
shutdown /r /t 3\r\n",
        ),
        _ => Err("Ação desconhecida".into()),
    }
}

pub fn open_https_url(url: &str) {
    if url.starts_with("https://") {
        let _ = Command::new("cmd")
            .args(["/C", "start", "", url])
            .creation_flags(CREATE_NO_WINDOW)
            .spawn();
    }
}
