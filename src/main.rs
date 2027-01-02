#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use serde::Deserialize;
use std::env;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::windows::process::CommandExt;
use std::path::PathBuf;
use std::process::Command;
use std::sync::{Mutex, OnceLock};
use std::thread;
use std::time::Instant;
use tao::{
    dpi::LogicalSize,
    event::{Event, WindowEvent},
    event_loop::{ControlFlow, EventLoopBuilder},
    window::WindowBuilder,
};
use wry::WebViewBuilder;

const CREATE_NO_WINDOW: u32 = 0x08000000;
const APP_VERSION: &str = "2.5.1";
const GITHUB_REPO: &str = "ari123rm/pc-pulse";
const SCANNER_PS1: &str = include_str!("scanner.ps1");
const UI_HTML: &str = include_str!("ui.html");
const MASCOT_NORMAL_WEBP: &[u8] = include_bytes!("assets/mascot_normal.webp");
const MASCOT_POUT_WEBP: &[u8] = include_bytes!("assets/mascot_pout.webp");
const MASCOT_POINT_WEBP: &[u8] = include_bytes!("assets/mascot_point.webp");
const ICON_RGBA: &[u8] = include_bytes!("assets/icon_64.rgba");

#[repr(C)]
struct WinSystemTime {
    w_year: u16,
    w_month: u16,
    w_day_of_week: u16,
    w_day: u16,
    w_hour: u16,
    w_minute: u16,
    w_second: u16,
    w_milliseconds: u16,
}

#[link(name = "kernel32")]
extern "system" {
    fn GetLocalTime(lp_system_time: *mut WinSystemTime);
}

fn local_time() -> WinSystemTime {
    let mut st = WinSystemTime {
        w_year: 0,
        w_month: 0,
        w_day_of_week: 0,
        w_day: 0,
        w_hour: 0,
        w_minute: 0,
        w_second: 0,
        w_milliseconds: 0,
    };
    unsafe { GetLocalTime(&mut st) };
    st
}

fn now_log_ts() -> String {
    let st = local_time();
    format!(
        "{:04}-{:02}-{:02} {:02}:{:02}:{:02}.{:03}",
        st.w_year, st.w_month, st.w_day, st.w_hour, st.w_minute, st.w_second, st.w_milliseconds
    )
}

fn now_file_ts() -> String {
    let st = local_time();
    format!(
        "{:04}{:02}{:02}_{:02}{:02}{:02}",
        st.w_year, st.w_month, st.w_day, st.w_hour, st.w_minute, st.w_second
    )
}

static LOG_LOCK: OnceLock<Mutex<()>> = OnceLock::new();

fn logs_dir() -> PathBuf {
    env::var("LOCALAPPDATA")
        .map(|base| PathBuf::from(base).join("PCPulse").join("logs"))
        .unwrap_or_else(|_| env::temp_dir().join("PCPulse_logs"))
}

fn log_file_path() -> PathBuf {
    logs_dir().join("pcpulse.log")
}

fn prefs_file_path() -> PathBuf {
    env::var("LOCALAPPDATA")
        .map(|base| PathBuf::from(base).join("PCPulse").join("prefs.json"))
        .unwrap_or_else(|_| env::temp_dir().join("pcpulse_prefs.json"))
}

fn load_prefs_json() -> String {
    let path = prefs_file_path();
    let Ok(raw) = fs::read_to_string(&path) else {
        return "{}".into();
    };
    let trimmed = raw.trim();
    if trimmed.len() > 16_384 {
        return "{}".into();
    }
    let Ok(val) = serde_json::from_str::<serde_json::Value>(trimmed) else {
        return "{}".into();
    };
    if !val.is_object() {
        return "{}".into();
    }
    serde_json::to_string(&val)
        .unwrap_or_else(|_| "{}".into())
        .replace("</", "<\\/")
}

fn save_prefs_json(raw: &str) {
    if raw.len() > 16_384 {
        return;
    }
    let Ok(val) = serde_json::from_str::<serde_json::Value>(raw) else {
        return;
    };
    if !val.is_object() {
        return;
    }
    let path = prefs_file_path();
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let clean = serde_json::to_string(&val).unwrap_or_else(|_| "{}".into());
    if let Err(e) = fs::write(&path, clean.as_bytes()) {
        log_line("WARN", "PREFS", &format!("Falha ao salvar prefs.json: {e}"));
    }
}

fn log_line(level: &str, source: &str, msg: &str) {
    let lock = LOG_LOCK.get_or_init(|| Mutex::new(()));
    let Ok(_guard) = lock.lock() else { return };
    let dir = logs_dir();
    let _ = fs::create_dir_all(&dir);
    let path = dir.join("pcpulse.log");
    let clean_msg = msg.replace('\r', "").replace('\n', " | ");
    let line = format!("[{}] [{level}] [{source}] {clean_msg}\n", now_log_ts());
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(path) {
        let _ = f.write_all(line.as_bytes());
    }
}

fn init_logger() {
    let dir = logs_dir();
    let _ = fs::create_dir_all(&dir);
    let path = dir.join("pcpulse.log");
    if let Ok(meta) = fs::metadata(&path) {
        if meta.len() > 512 * 1024 {
            let prev = dir.join("pcpulse.prev.log");
            let _ = fs::remove_file(&prev);
            let _ = fs::rename(&path, &prev);
        }
    }
    std::panic::set_hook(Box::new(|info| {
        let loc = info
            .location()
            .map(|l| format!("{}:{}:{}", l.file(), l.line(), l.column()))
            .unwrap_or_else(|| "desconhecido".into());
        let payload = if let Some(s) = info.payload().downcast_ref::<&str>() {
            s.to_string()
        } else if let Some(s) = info.payload().downcast_ref::<String>() {
            s.clone()
        } else {
            "panic sem mensagem".into()
        };
        log_line("FATAL", "PANIC", &format!("{payload} @ {loc}"));
    }));
    log_line(
        "INFO",
        "APP",
        &format!(
            "=== PC Pulse v{APP_VERSION} iniciado | pid={} | arch={} | os={} ===",
            std::process::id(),
            env::consts::ARCH,
            env::consts::OS
        ),
    );
}

fn mask_user_segments(text: &str, user: &str, sep: char) -> String {
    let parts: Vec<&str> = text.split(sep).collect();
    if parts.len() < 2 {
        return text.to_string();
    }
    let mut out: Vec<String> = Vec::with_capacity(parts.len());
    out.push(parts[0].to_string());
    for i in 1..parts.len() {
        let prev_is_users = parts[i - 1].eq_ignore_ascii_case("Users");
        if prev_is_users && parts[i].eq_ignore_ascii_case(user) {
            out.push("<USER>".to_string());
        } else {
            out.push(parts[i].to_string());
        }
    }
    out.join(&sep.to_string())
}

fn sanitize_for_share(text: &str) -> String {
    let user = env::var("USERNAME").unwrap_or_default();
    if user.trim().is_empty() || user.eq_ignore_ascii_case("USER") {
        return text.to_string();
    }
    let step1 = mask_user_segments(text, &user, '\\');
    mask_user_segments(&step1, &user, '/')
}

fn read_recent_logs(max_lines: usize) -> String {
    let path = log_file_path();
    let content = match fs::read_to_string(&path) {
        Ok(c) => c,
        Err(_) => return "Nenhum log registrado ainda.".into(),
    };
    let lines: Vec<&str> = content.lines().collect();
    let start = lines.len().saturating_sub(max_lines);
    sanitize_for_share(&lines[start..].join("\n"))
}

fn truncate_chars(s: &str, max_chars: usize) -> String {
    let mut iter = s.chars();
    let collected: String = iter.by_ref().take(max_chars).collect();
    if iter.next().is_some() {
        format!("{collected}... [truncado]")
    } else {
        collected
    }
}

fn export_bug_report(note_and_specs: &str) -> Result<PathBuf, String> {
    let desktop = env::var("USERPROFILE")
        .map(PathBuf::from)
        .unwrap_or_else(|_| env::temp_dir())
        .join("Desktop");
    let path = desktop.join(format!("PC_Pulse_BugReport_{}.txt", now_file_ts()));
    let logs = read_recent_logs(350);
    let body = format!(
        "PC Pulse v{APP_VERSION} — Relatório de Bug\n\
         Gerado em: {}\n\
         Arch: {} | OS: {}\n\
         Nota: caminhos com nome de usuário foram anonimizados (<USER>).\n\
         ----------------------------------------------------------------\n\
         {}\n\
         ----------------------------------------------------------------\n\
         LOGS RECENTES (últimas 350 linhas):\n\
         {}\n",
        now_log_ts(),
        env::consts::ARCH,
        env::consts::OS,
        sanitize_for_share(note_and_specs.trim()),
        logs
    );
    fs::write(&path, body.as_bytes()).map_err(|e| e.to_string())?;
    log_line("INFO", "BUGREPORT", &format!("Salvo em {}", path.to_string_lossy()));
    Ok(path)
}

fn open_logs_folder() -> Result<(), String> {
    let dir = logs_dir();
    let _ = fs::create_dir_all(&dir);
    Command::new("explorer.exe")
        .arg(&dir)
        .spawn()
        .map_err(|e| e.to_string())?;
    Ok(())
}

fn parse_semver(v: &str) -> Option<(u32, u32, u32)> {
    let clean = v.trim().trim_start_matches(['v', 'V']);
    let core = clean.split(['-', '+']).next().unwrap_or(clean);
    let mut parts = core.split('.');
    let major = parts.next()?.parse::<u32>().ok()?;
    let minor = parts.next().unwrap_or("0").parse::<u32>().ok()?;
    let patch = parts.next().unwrap_or("0").parse::<u32>().ok()?;
    Some((major, minor, patch))
}

fn is_newer_version(remote: &str, current: &str) -> bool {
    match (parse_semver(remote), parse_semver(current)) {
        (Some(r), Some(c)) => r > c,
        _ => false,
    }
}

fn allowed_release_url(url: &str) -> bool {
    let prefix = format!("https://github.com/{GITHUB_REPO}/releases/download/");
    url.starts_with(&prefix) && !url.contains('"') && !url.contains('\'') && !url.contains('\n') && !url.contains('\r')
}

fn sanitize_version_tag(v: &str) -> String {
    v.chars()
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_'))
        .take(32)
        .collect()
}

fn check_for_update(manual: bool) -> serde_json::Value {
    log_line("INFO", "UPDATE", &format!("Verificando atualizações em {GITHUB_REPO} (manual={manual}, via=redirect)..."));
    let pid = std::process::id();
    let tmp_out = env::temp_dir().join(format!("pcpulse_upd_chk_{pid}.json"));
    let _ = fs::remove_file(&tmp_out);
    let out_esc = tmp_out.to_string_lossy().replace('\'', "''");
    let latest_url = format!("https://github.com/{GITHUB_REPO}/releases/latest");
    let ps = format!(
        r#"
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
try {{
    $req = [System.Net.HttpWebRequest]::Create('{latest_url}')
    $req.Method = 'HEAD'
    $req.AllowAutoRedirect = $false
    $req.Timeout = 8000
    $req.UserAgent = 'PCPulse/{APP_VERSION}'
    $resp = $req.GetResponse()
    $loc = [string]$resp.Headers['Location']
    $resp.Close()
    if ($loc -match '/releases/tag/([^/?#]+)') {{
        $tag = $matches[1]
        $obj = [ordered]@{{ __status = 'ok'; tag_name = $tag; html_url = "https://github.com/{GITHUB_REPO}/releases/tag/$tag"; body = '' }}
        [System.IO.File]::WriteAllText('{out_esc}', ($obj | ConvertTo-Json -Compress), [System.Text.UTF8Encoding]::new($false))
    }} else {{
        [System.IO.File]::WriteAllText('{out_esc}', '{{"__status":"no_release"}}', [System.Text.UTF8Encoding]::new($false))
    }}
}} catch [System.Net.WebException] {{
    $resp = $_.Exception.Response
    if ($resp -and [int]$resp.StatusCode -ge 300 -and [int]$resp.StatusCode -lt 400) {{
        $loc = [string]$resp.Headers['Location']
        $resp.Close()
        if ($loc -match '/releases/tag/([^/?#]+)') {{
            $tag = $matches[1]
            $obj = [ordered]@{{ __status = 'ok'; tag_name = $tag; html_url = "https://github.com/{GITHUB_REPO}/releases/tag/$tag"; body = '' }}
            [System.IO.File]::WriteAllText('{out_esc}', ($obj | ConvertTo-Json -Compress), [System.Text.UTF8Encoding]::new($false))
            exit 0
        }}
    }}
    if ($resp -and [int]$resp.StatusCode -eq 404) {{
        [System.IO.File]::WriteAllText('{out_esc}', '{{"__status":"no_release"}}', [System.Text.UTF8Encoding]::new($false))
    }} else {{
        $em = ($_.Exception.Message -replace '"', "'")
        $errObj = [ordered]@{{ __status = 'offline'; __error = $em }} | ConvertTo-Json -Compress
        [System.IO.File]::WriteAllText('{out_esc}', $errObj, [System.Text.UTF8Encoding]::new($false))
    }}
}} catch {{
    $em = ($_.Exception.Message -replace '"', "'")
    $errObj = [ordered]@{{ __status = 'offline'; __error = $em }} | ConvertTo-Json -Compress
    [System.IO.File]::WriteAllText('{out_esc}', $errObj, [System.Text.UTF8Encoding]::new($false))
}}
"#
    );
    let encoded = encode_utf16le_b64(&ps);
    let status = Command::new("powershell")
        .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", &encoded])
        .creation_flags(CREATE_NO_WINDOW)
        .status();

    let raw = fs::read_to_string(&tmp_out).unwrap_or_default();
    let _ = fs::remove_file(&tmp_out);

    if status.is_err() || raw.trim().is_empty() {
        log_line("WARN", "UPDATE", "Sem resposta ao consultar redirect de releases do GitHub.");
        return serde_json::json!({
            "current": APP_VERSION,
            "hasUpdate": false,
            "status": "offline",
            "manual": manual,
        });
    }

    let Ok(val) = serde_json::from_str::<serde_json::Value>(raw.trim().trim_start_matches('\u{FEFF}')) else {
        log_line("WARN", "UPDATE", "Resposta inválida ao verificar redirect do GitHub.");
        return serde_json::json!({
            "current": APP_VERSION,
            "hasUpdate": false,
            "status": "offline",
            "manual": manual,
        });
    };

    let st = val["__status"].as_str().unwrap_or("offline");
    if st != "ok" {
        if st == "no_release" {
            log_line("INFO", "UPDATE", "Nenhuma release publicada no GitHub ainda.");
        } else {
            log_line("WARN", "UPDATE", &format!("Offline ou erro HTTP: {}", val["__error"].as_str().unwrap_or("?")));
        }
        return serde_json::json!({
            "current": APP_VERSION,
            "hasUpdate": false,
            "status": st,
            "manual": manual,
        });
    }

    let tag = val["tag_name"].as_str().unwrap_or("").trim();
    let latest_clean = tag.trim_start_matches(['v', 'V']);
    let has_update = is_newer_version(tag, APP_VERSION);
    let release_url = format!("https://github.com/{GITHUB_REPO}/releases/tag/{tag}");
    let download_url = format!("https://github.com/{GITHUB_REPO}/releases/download/{tag}/PCPulse.exe");
    let sha_url = format!("https://github.com/{GITHUB_REPO}/releases/download/{tag}/SHA256SUMS.txt");

    // Best-effort fetch of release notes (never fails the update if api.github.com returns 403)
    let mut notes = String::new();
    if has_update {
        let tmp_notes = env::temp_dir().join(format!("pcpulse_upd_notes_{pid}.txt"));
        let _ = fs::remove_file(&tmp_notes);
        let n_esc = tmp_notes.to_string_lossy().replace('\'', "''");
        let notes_url = format!("https://api.github.com/repos/{GITHUB_REPO}/releases/tags/{tag}");
        let ps_notes = format!(
            "$ErrorActionPreference='SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; \
             $r=Invoke-RestMethod -Uri '{notes_url}' -Headers @{{'User-Agent'='PCPulse/{APP_VERSION}'}} -TimeoutSec 3; \
             if ($r -and $r.body) {{ [System.IO.File]::WriteAllText('{n_esc}', [string]$r.body, [System.Text.UTF8Encoding]::new($false)) }}"
        );
        let enc_n = encode_utf16le_b64(&ps_notes);
        let _ = Command::new("powershell")
            .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", &enc_n])
            .creation_flags(CREATE_NO_WINDOW)
            .status();
        if let Ok(nt) = fs::read_to_string(&tmp_notes) {
            notes = truncate_chars(nt.trim(), 320);
        }
        let _ = fs::remove_file(&tmp_notes);
    }

    let valid_update = has_update && allowed_release_url(&download_url);
    log_line(
        "INFO",
        "UPDATE",
        &format!("Checagem OK (via=redirect): current={APP_VERSION} latest={latest_clean} has_update={valid_update}"),
    );

    serde_json::json!({
        "current": APP_VERSION,
        "latest": latest_clean,
        "tag": tag,
        "hasUpdate": valid_update,
        "status": if valid_update { "update_available" } else { "up_to_date" },
        "downloadUrl": download_url,
        "shaUrl": sha_url,
        "releaseUrl": release_url,
        "notes": notes,
        "manual": manual,
    })
}

fn apply_update(url: &str, sha_url: Option<&str>, version: &str) -> Result<(), String> {
    if !allowed_release_url(url) {
        return Err("URL de atualização não autorizada.".into());
    }
    let ver_clean = sanitize_version_tag(version);
    let ver_display = if ver_clean.is_empty() { "nova".to_string() } else { ver_clean.clone() };
    let tmp_exe = env::temp_dir().join(format!("PCPulse_update_{ver_display}.exe"));
    let _ = fs::remove_file(&tmp_exe);

    log_line("INFO", "UPDATE", &format!("Baixando atualização v{ver_display} de {url}"));
    let exe_esc = tmp_exe.to_string_lossy().replace('\'', "''");
    let url_esc = url.replace('\'', "''");
    let ps_dl = format!(
        "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; \
         Invoke-WebRequest -Uri '{url_esc}' -OutFile '{exe_esc}' -UseBasicParsing -TimeoutSec 60"
    );
    let dl_status = Command::new("powershell")
        .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", &ps_dl])
        .creation_flags(CREATE_NO_WINDOW)
        .status()
        .map_err(|e| format!("Falha ao baixar atualização: {e}"))?;
    if !dl_status.success() {
        let _ = fs::remove_file(&tmp_exe);
        return Err("Download da atualização falhou.".into());
    }

    // Validate PE magic header and minimum size
    let data = fs::read(&tmp_exe).map_err(|e| format!("Falha ao validar arquivo baixado: {e}"))?;
    if data.len() < 200 * 1024 || &data[0..2] != b"MZ" {
        let _ = fs::remove_file(&tmp_exe);
        return Err("Arquivo baixado inválido (falha na verificação PE/tamanho).".into());
    }
    drop(data);

    // Optional SHA256 verification when SHA256SUMS.txt asset is provided
    if let Some(su) = sha_url {
        let su = su.trim();
        if !su.is_empty() {
            if !allowed_release_url(su) {
                let _ = fs::remove_file(&tmp_exe);
                return Err("URL de checksum não autorizada.".into());
            }
            let tmp_sha = env::temp_dir().join(format!("pcpulse_sha_{ver_display}.txt"));
            let sha_esc = tmp_sha.to_string_lossy().replace('\'', "''");
            let su_esc = su.replace('\'', "''");
            let ps_sha = format!(
                "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; \
                 Invoke-WebRequest -Uri '{su_esc}' -OutFile '{sha_esc}' -UseBasicParsing -TimeoutSec 15; \
                 $h = (Get-FileHash -LiteralPath '{exe_esc}' -Algorithm SHA256).Hash.ToLowerInvariant(); \
                 Write-Output $h"
            );
            let out = Command::new("powershell")
                .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", &ps_sha])
                .creation_flags(CREATE_NO_WINDOW)
                .output()
                .map_err(|e| {
                    let _ = fs::remove_file(&tmp_exe);
                    let _ = fs::remove_file(&tmp_sha);
                    format!("Falha ao verificar SHA256: {e}")
                })?;
            let actual_hash = String::from_utf8_lossy(&out.stdout).trim().to_lowercase();
            let sums_txt = fs::read_to_string(&tmp_sha).unwrap_or_default();
            let _ = fs::remove_file(&tmp_sha);
            let expected = sums_txt
                .lines()
                .find(|l| l.to_ascii_lowercase().contains("pcpulse.exe") && !l.to_ascii_lowercase().contains("setup"))
                .and_then(|l| l.split_whitespace().next())
                .map(|s| s.to_lowercase());
            if let Some(exp) = expected {
                if actual_hash != exp {
                    let _ = fs::remove_file(&tmp_exe);
                    log_line("ERROR", "UPDATE", &format!("SHA256 inválido! esperado={exp} obtido={actual_hash}"));
                    return Err("Verificação de integridade SHA256 falhou.".into());
                }
                log_line("INFO", "UPDATE", "SHA256 verificado com sucesso.");
            }
        }
    }

    let current_exe = env::current_exe().map_err(|e| format!("Falha ao localizar executável atual: {e}"))?;
    let installed_exe = env::var("LOCALAPPDATA")
        .map(|b| PathBuf::from(b).join("PCPulse").join("PCPulse.exe"))
        .unwrap_or_default();
    let pid = std::process::id();
    let bat_path = env::temp_dir().join("pcpulse_self_update.bat");

    let extra_copy = if !installed_exe.as_os_str().is_empty() && installed_exe != current_exe {
        format!(
            "if exist \"{inst}\" (\r\n  copy /y \"{src}\" \"{inst}\" >nul\r\n  reg add \"HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\PCPulse\" /v DisplayVersion /t REG_SZ /d \"{ver_display}\" /f >nul 2>&1\r\n)\r\n",
            inst = installed_exe.to_string_lossy(),
            src = tmp_exe.to_string_lossy(),
        )
    } else {
        format!(
            "reg add \"HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\PCPulse\" /v DisplayVersion /t REG_SZ /d \"{ver_display}\" /f >nul 2>&1\r\n"
        )
    };

    let bat_content = format!(
        "@echo off\r\n\
setlocal\r\n\
set \"PID={pid}\"\r\n\
set \"SRC={src}\"\r\n\
set \"DST={dst}\"\r\n\
for /L %%I in (1,1,20) do (\r\n\
  tasklist /FI \"PID eq %PID%\" 2>nul | find \"%PID%\" >nul\r\n\
  if errorlevel 1 goto DO_COPY\r\n\
  ping 127.0.0.1 -n 2 >nul\r\n\
)\r\n\
:DO_COPY\r\n\
for /L %%R in (1,1,6) do (\r\n\
  copy /y \"%SRC%\" \"%DST%\" >nul 2>&1\r\n\
  if not errorlevel 1 goto COPIED\r\n\
  ping 127.0.0.1 -n 2 >nul\r\n\
)\r\n\
:COPIED\r\n\
{extra_copy}\
start \"\" \"%DST%\"\r\n\
del /f /q \"%SRC%\" >nul 2>&1\r\n\
del /f /q \"%~f0\" >nul 2>&1\r\n",
        src = tmp_exe.to_string_lossy(),
        dst = current_exe.to_string_lossy(),
    );

    fs::write(&bat_path, bat_content.as_bytes())
        .map_err(|e| format!("Falha ao preparar script de atualização: {e}"))?;
    log_line("INFO", "UPDATE", &format!("Reiniciando para aplicar PC Pulse v{ver_display}..."));

    Command::new("cmd")
        .args(["/C", &bat_path.to_string_lossy()])
        .creation_flags(CREATE_NO_WINDOW)
        .spawn()
        .map_err(|e| format!("Falha ao iniciar atualizador: {e}"))?;

    Ok(())
}

fn run_valorant_net_test() -> Result<String, String> {
    let started = Instant::now();
    log_line("INFO", "VALNET", "Iniciando teste completo de rede VALORANT (10 pacotes)...");
    let pid = std::process::id();
    let tmp_out = env::temp_dir().join(format!("pcpulse_valnet_{pid}.json"));
    let _ = fs::remove_file(&tmp_out);
    let out_esc = tmp_out.to_string_lossy().replace('\'', "''");
    let ps = format!(
        r#"
$ErrorActionPreference = 'SilentlyContinue'
function Measure-ValHost([string]$targetHost, [string]$label, [string]$region, [int]$count) {{
    $times = New-Object System.Collections.Generic.List[double]
    $lost = 0
    $method = 'ICMP'
    $pingObj = New-Object System.Net.NetworkInformation.Ping
    for ($i = 0; $i -lt $count; $i++) {{
        try {{
            $reply = $pingObj.Send($targetHost, 1200)
            if ($reply -and $reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {{
                [void]$times.Add([double]$reply.RoundtripTime)
            }} else {{ $lost++ }}
        }} catch {{ $lost++ }}
    }}
    $pingObj.Dispose()
    if ($times.Count -eq 0 -and $targetHost -match '[a-zA-Z]') {{
        $method = 'TCP'
        $lost = 0
        for ($i = 0; $i -lt $count; $i++) {{
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            try {{
                $tc = New-Object System.Net.Sockets.TcpClient
                $ar = $tc.BeginConnect($targetHost, 443, $null, $null)
                if ($ar.AsyncWaitHandle.WaitOne(1200, $false) -and $tc.Connected) {{
                    $sw.Stop()
                    [void]$times.Add([double]$sw.ElapsedMilliseconds)
                }} else {{ $lost++ }}
                $tc.Close()
            }} catch {{ $lost++ }}
        }}
    }}
    if ($times.Count -gt 0) {{
        $avg = [math]::Round(($times | Measure-Object -Average).Average, 1)
        $min = [math]::Round(($times | Measure-Object -Minimum).Minimum, 1)
        $max = [math]::Round(($times | Measure-Object -Maximum).Maximum, 1)
        $jit = [math]::Round($max - $min, 1)
        $lossPct = [int][math]::Round(($lost / $count) * 100, 0)
        $q = if ($lossPct -eq 0 -and $avg -le 35 -and $jit -le 10) {{ 'excelente' }} elseif ($lossPct -le 10 -and $avg -le 75 -and $jit -le 20) {{ 'bom' }} else {{ 'instavel' }}
        return [ordered]@{{ name=$label; host=$targetHost; region=$region; avgMs=$avg; minMs=$min; maxMs=$max; jitterMs=$jit; lossPct=$lossPct; sent=$count; quality=$q; method=$method }}
    }}
    return [ordered]@{{ name=$label; host=$targetHost; region=$region; avgMs=-1; minMs=-1; maxMs=-1; jitterMs=-1; lossPct=100; sent=$count; quality='offline'; method=$method }}
}}
$gw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Where-Object {{ $_.NextHop -ne '0.0.0.0' }} | Select-Object -First 1).NextHop
$list = New-Object System.Collections.Generic.List[object]
$targets = @()
if ($gw) {{ $targets += @{{ Label="Roteador ($gw)"; Host=$gw; Region='Rede Local' }} }}
$targets += @{{ Label='Cloudflare (1.1.1.1)'; Host='1.1.1.1'; Region='DNS' }}
$targets += @{{ Label='VALORANT BR — Riot Edge'; Host='glz-br-1.na.a.pvp.net'; Region='Brasil (Riot)' }}
$targets += @{{ Label='VALORANT BR — AWS São Paulo'; Host='dynamodb.sa-east-1.amazonaws.com'; Region='São Paulo' }}
$targets += @{{ Label='Riot Direct BR'; Host='br.api.riotgames.com'; Region='Brasil (API)' }}
$targets += @{{ Label='VALORANT NA East'; Host='dynamodb.us-east-1.amazonaws.com'; Region='Virginia' }}
$targets += @{{ Label='VALORANT EU Central'; Host='dynamodb.eu-central-1.amazonaws.com'; Region='Frankfurt' }}
foreach ($t in $targets) {{
    [void]$list.Add((Measure-ValHost $t.Host $t.Label $t.Region 10))
}}
$json = $list.ToArray() | ConvertTo-Json -Depth 4 -Compress
[System.IO.File]::WriteAllText('{out_esc}', $json, [System.Text.UTF8Encoding]::new($false))
"#
    );
    let encoded = encode_utf16le_b64(&ps);
    let status = Command::new("powershell")
        .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", &encoded])
        .creation_flags(CREATE_NO_WINDOW)
        .status()
        .map_err(|e| format!("Falha ao executar teste de rede: {e}"))?;
    if !status.success() {
        let _ = fs::remove_file(&tmp_out);
        return Err("Teste de rede VALORANT falhou.".into());
    }
    let raw = fs::read_to_string(&tmp_out).map_err(|e| format!("Falha ao ler resultado de rede: {e}"))?;
    let _ = fs::remove_file(&tmp_out);
    log_line("INFO", "VALNET", &format!("Teste completo OK em {} ms", started.elapsed().as_millis()));
    Ok(raw.trim().trim_start_matches('\u{FEFF}').to_string())
}

fn run_clean_temp() -> String {
    log_line("INFO", "TEMP", "Limpando arquivos temporários (%TEMP%)...");
    let temp = env::temp_dir();
    let mut removed_files = 0u64;
    let mut freed_bytes = 0u64;
    if let Ok(entries) = fs::read_dir(&temp) {
        for entry in entries.flatten() {
            let path = entry.path();
            let name = path.file_name().unwrap_or_default().to_string_lossy().to_lowercase();
            if name.starts_with("pcpulse") || name.starts_with("pc_pulse") {
                continue;
            }
            if path.is_file() {
                if let Ok(meta) = fs::metadata(&path) {
                    let sz = meta.len();
                    if fs::remove_file(&path).is_ok() {
                        removed_files += 1;
                        freed_bytes += sz;
                    }
                }
            }
        }
    }
    let freed_mb = freed_bytes as f64 / (1024.0 * 1024.0);
    let msg = format!("Limpeza concluída: {removed_files} arquivo(s) removido(s) ({freed_mb:.1} MB liberados).");
    log_line("INFO", "TEMP", &msg);
    msg
}

#[derive(Debug)]
enum UserEvent {
    ScanDone(Result<String, String>),
    Toast(String),
    AppsApplied(String),
    FixDone(String),
    LogsLoaded(String),
    ValNetResult(String),
    UpdateResult(String),
    UpdateError(String),
    UpdateReadyToRestart,
}

#[derive(Deserialize)]
struct IpcMsg {
    cmd: String,
    text: Option<String>,
    level: Option<String>,
    action: Option<String>,
    url: Option<String>,
    sha_url: Option<String>,
    version: Option<String>,
    manual: Option<bool>,
    close: Option<Vec<String>>,
    lower: Option<Vec<String>>,
    high_power: Option<bool>,
}

fn encode_utf16le_b64(script: &str) -> String {
    let bytes: Vec<u8> = script.encode_utf16().flat_map(|u| u.to_le_bytes()).collect();
    B64.encode(bytes)
}

fn run_scanner() -> Result<String, String> {
    let started = Instant::now();
    log_line("INFO", "SCANNER", "Iniciando análise do sistema...");
    let pid = std::process::id();
    let tmp_ps1 = env::temp_dir().join(format!("pcpulse_scan_{pid}.ps1"));
    let tmp_out = env::temp_dir().join(format!("pcpulse_out_{pid}.json"));
    let ps1_text = SCANNER_PS1.trim_start_matches('\u{FEFF}');
    let mut bytes = Vec::with_capacity(3 + ps1_text.len());
    bytes.extend_from_slice(&[0xEF, 0xBB, 0xBF]); // single UTF-8 BOM for PowerShell 5.1
    bytes.extend_from_slice(ps1_text.as_bytes());
    if let Err(e) = fs::write(&tmp_ps1, bytes) {
        let msg = format!("Falha ao gravar scanner temporário: {e}");
        log_line("ERROR", "SCANNER", &msg);
        return Err(msg);
    }
    let _ = fs::remove_file(&tmp_out);

    let output = Command::new("powershell")
        .args([
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            &tmp_ps1.to_string_lossy(),
            "-OutFile",
            &tmp_out.to_string_lossy(),
        ])
        .creation_flags(CREATE_NO_WINDOW)
        .output();
    let _ = fs::remove_file(&tmp_ps1);

    let output = output.map_err(|e| {
        let _ = fs::remove_file(&tmp_out);
        let msg = format!("Falha ao iniciar PowerShell: {e}");
        log_line("ERROR", "SCANNER", &msg);
        msg
    })?;

    let stderr_str = String::from_utf8_lossy(&output.stderr).trim().to_string();
    if !stderr_str.is_empty() {
        log_line("WARN", "SCANNER_STDERR", &truncate_chars(&stderr_str, 1500));
    }

    if !output.status.success() {
        let _ = fs::remove_file(&tmp_out);
        let msg = format!("PowerShell retornou erro (code={:?}): {}", output.status.code(), truncate_chars(&stderr_str, 800));
        log_line("ERROR", "SCANNER", &msg);
        return Err(msg);
    }

    let raw = fs::read_to_string(&tmp_out).map_err(|e| {
        let msg = format!("Falha ao ler saída UTF-8 do scanner: {e}");
        log_line("ERROR", "SCANNER", &msg);
        msg
    })?;
    let _ = fs::remove_file(&tmp_out);

    let trimmed = raw.trim().trim_start_matches('\u{FEFF}');
    let json_start = trimmed.find('{').ok_or_else(|| {
        let msg = "Saída inválida do scanner (JSON não encontrado)".to_string();
        log_line("ERROR", "SCANNER", &msg);
        msg
    })?;
    let json_str = trimmed[json_start..].trim().to_string();
    let parsed: serde_json::Value = serde_json::from_str(&json_str).map_err(|e| {
        let msg = format!("JSON inválido: {e}");
        log_line("ERROR", "SCANNER", &msg);
        msg
    })?;

    let elapsed = started.elapsed().as_millis();
    let ps_warns = parsed["meta"]["warnings"].as_array().cloned().unwrap_or_default();
    log_line(
        "INFO",
        "SCANNER",
        &format!(
            "Análise OK em {elapsed} ms (ps_ms={}, bytes={}, ps_ver={}, score={}, grade={}, ps_warnings={})",
            parsed["meta"]["durationMs"],
            json_str.len(),
            parsed["meta"]["psVersion"],
            parsed["score"],
            parsed["grade"],
            ps_warns.len()
        ),
    );
    for w in ps_warns {
        if let Some(ws) = w.as_str() {
            log_line("WARN", "PS1", ws);
        }
    }
    Ok(json_str)
}

fn set_clipboard(text: &str) -> Result<(), String> {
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

fn export_report(text: &str) -> Result<PathBuf, String> {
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

fn is_safe_app_name(name: &str) -> bool {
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

fn run_manage_apps(close: Vec<String>, lower: Vec<String>, high_power: bool) -> String {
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
    let close_clean: Vec<String> = close
        .into_iter()
        .filter(|n| is_safe_app_name(n))
        .collect();
    let lower_clean: Vec<String> = lower
        .into_iter()
        .filter(|n| is_safe_app_name(n))
        .collect();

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

fn run_competitive_mode() -> String {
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

fn handle_fix(action: &str) -> Result<String, String> {
    match action {
        "competitive" => Ok(run_competitive_mode()),
        "clean_temp" => Ok(run_clean_temp()),
        "win11" => launch_elevated_bat(
            "win11",
            "@echo off\r\n\
title PC Pulse - Otimizar Windows 11\r\n\
echo Aplicando MMCSS Gaming, PowerThrottlingOff, GameDVR OFF, IntelHaxm OFF e XboxService Manual...\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\" /v NetworkThrottlingIndex /t REG_DWORD /d 4294967295 /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\" /v SystemResponsiveness /t REG_DWORD /d 10 /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\\Tasks\\Games\" /v \"GPU Priority\" /t REG_DWORD /d 8 /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\\Tasks\\Games\" /v Priority /t REG_DWORD /d 6 /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\\Tasks\\Games\" /v \"Scheduling Category\" /t REG_SZ /d \"High\" /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Multimedia\\SystemProfile\\Tasks\\Games\" /v \"SFIO Priority\" /t REG_SZ /d \"High\" /f >nul\r\n\
reg add \"HKLM\\SYSTEM\\CurrentControlSet\\Control\\Power\\PowerThrottling\" /v PowerThrottlingOff /t REG_DWORD /d 1 /f >nul\r\n\
reg add \"HKLM\\SOFTWARE\\Policies\\Microsoft\\Windows\\GameDVR\" /v AllowGameDVR /t REG_DWORD /d 0 /f >nul\r\n\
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

fn open_https_url(url: &str) {
    if url.starts_with("https://") {
        let _ = Command::new("cmd")
            .args(["/C", "start", "", url])
            .creation_flags(CREATE_NO_WINDOW)
            .spawn();
    }
}

fn js_call(fn_name: &str, arg: &str) -> String {
    let quoted = serde_json::to_string(arg).unwrap_or_else(|_| "\"\"".into());
    format!("window.{fn_name}({quoted});")
}

fn main() {
    init_logger();
    let args: Vec<String> = env::args().collect();
    if args.iter().any(|a| a == "--self-test") {
        let semver_ok = is_newer_version("v2.6.0", APP_VERSION)
            && !is_newer_version(APP_VERSION, APP_VERSION)
            && !is_newer_version("2.5.0", APP_VERSION)
            && is_newer_version("v3.0.0", APP_VERSION)
            && allowed_release_url(&format!("https://github.com/{GITHUB_REPO}/releases/download/v2.6.0/PCPulse.exe"))
            && !allowed_release_url("https://evil.example/PCPulse.exe");
        if !semver_ok {
            eprintln!("SELF_TEST_FAIL: OTA semver/url validation failed");
            std::process::exit(1);
        }
        match run_scanner() {
            Ok(json) => {
                if json.contains('\u{FFFD}') {
                    eprintln!("SELF_TEST_FAIL: replacement character U+FFFD found in JSON output");
                    std::process::exit(1);
                }
                let v: serde_json::Value = serde_json::from_str(&json).unwrap();
                let mut udp_val = String::from("missing");
                let mut mon_hz_status = String::from("missing");
                let mut mon_mixed_status = String::from("none");
                let mut dns_val = String::from("missing");
                let mut dns_status = String::from("missing");
                let mut tcp_errs_status = String::from("missing");
                let mut tcp_errs_val = String::from("missing");
                if let Some(cats) = v["categories"].as_array() {
                    for cat in cats {
                        if let Some(checks) = cat["checks"].as_array() {
                            for c in checks {
                                match c["id"].as_str().unwrap_or("") {
                                    "udp_ports" => udp_val = c["value"].as_str().unwrap_or("").to_string(),
                                    "mon_hz" => mon_hz_status = c["status"].as_str().unwrap_or("").to_string(),
                                    "mon_mixed" => mon_mixed_status = c["status"].as_str().unwrap_or("").to_string(),
                                    "dns" => {
                                        dns_val = c["value"].as_str().unwrap_or("").to_string();
                                        dns_status = c["status"].as_str().unwrap_or("").to_string();
                                    }
                                    "tcp_errs" => {
                                        tcp_errs_status = c["status"].as_str().unwrap_or("").to_string();
                                        tcp_errs_val = c["value"].as_str().unwrap_or("").to_string();
                                    }
                                    _ => {}
                                }
                            }
                        }
                    }
                }
                let val_sessions = v["games"]["valorantSessions"].as_array().map(|a| a.len()).unwrap_or(0);
                let detected_games = v["games"]["detectedGames"].as_array().map(|a| a.len()).unwrap_or(0);
                let running_apps = v["runningApps"].as_array().map(|a| a.len()).unwrap_or(0);
                let ps_warnings = v["meta"]["warnings"].as_array().map(|a| a.len()).unwrap_or(0);
                let log_ok = fs::metadata(log_file_path()).map(|m| m.len() > 0).unwrap_or(false);
                println!(
                    "SELF_TEST_OK version={} score={} grade={} ok={} warn={} action={} total={} utf8_clean=true log_file_ok={log_ok} ps_warnings={ps_warnings}",
                    v["version"],
                    v["score"],
                    v["grade"],
                    v["counts"]["ok"],
                    v["counts"]["warn"],
                    v["counts"]["action"],
                    v["counts"]["total"]
                );
                println!("udp_ports={udp_val}");
                println!("mon_hz_status={mon_hz_status} mon_mixed_status={mon_mixed_status}");
                println!("dns_status={dns_status} dns_value={dns_val}");
                println!("tcp_errs_status={tcp_errs_status} tcp_errs_value={tcp_errs_val}");
                let cs2_installed = v["games"]["cs2"]["installed"].as_bool().unwrap_or(false);
                let lol_installed = v["games"]["lol"]["installed"].as_bool().unwrap_or(false);
                let mc_installed = v["games"]["minecraft"]["installed"].as_bool().unwrap_or(false);
                let cs2_sessions = v["games"]["cs2"]["sessions"].as_array().map(|a| a.len()).unwrap_or(0);
                let lol_sessions = v["games"]["lol"]["sessions"].as_array().map(|a| a.len()).unwrap_or(0);
                let mc_sessions = v["games"]["minecraft"]["sessions"].as_array().map(|a| a.len()).unwrap_or(0);
                let game_scores_ok = v["gameScores"]["valorant"]["score"].is_i64()
                    && v["gameScores"]["cs2"]["score"].is_i64()
                    && v["gameScores"]["lol"]["score"].is_i64()
                    && v["gameScores"]["minecraft"]["score"].is_i64();
                let score_breakdown_ok = v["scoreBreakdown"]["perCategory"].as_array().map(|a| !a.is_empty()).unwrap_or(false)
                    && v["scoreBreakdown"]["deductions"].is_array();
                let specs_full_ok = v["specsFull"]["ram"]["sticks"].as_array().map(|a| !a.is_empty()).unwrap_or(false)
                    && v["specsFull"]["gpus"].as_array().map(|a| !a.is_empty()).unwrap_or(false);
                let val_net_count = v["valorantNet"].as_array().map(|a| a.len()).unwrap_or(0);
                let mut physical_info_ok = true;
                if let Some(cats) = v["categories"].as_array() {
                    for cat in cats {
                        if let Some(checks) = cat["checks"].as_array() {
                            for c in checks {
                                let id = c["id"].as_str().unwrap_or("");
                                let st = c["status"].as_str().unwrap_or("");
                                if matches!(id, "ram_channel" | "ram_kits" | "mon_hz" | "mon_mixed" | "net_type") && (st == "warn" || st == "action") {
                                    physical_info_ok = false;
                                }
                            }
                        }
                    }
                }
                println!("info_count={}", v["counts"]["info"]);
                println!("score_breakdown_ok={score_breakdown_ok} specs_full_ok={specs_full_ok} val_net_count={val_net_count} physical_info_ok={physical_info_ok} game_scores_ok={game_scores_ok}");
                println!("val_sessions={val_sessions} lol_sessions={lol_sessions} mc_sessions={mc_sessions} cs2_sessions={cs2_sessions} detected_games={detected_games} running_apps={running_apps}");
                println!("val_score={} cs2_score={} lol_score={} mc_score={}", v["gameScores"]["valorant"]["score"], v["gameScores"]["cs2"]["score"], v["gameScores"]["lol"]["score"], v["gameScores"]["minecraft"]["score"]);
                println!("cs2_installed={cs2_installed} lol_installed={lol_installed} mc_installed={mc_installed}");
                let ota_check = check_for_update(false);
                println!(
                    "semver_ok={semver_ok} github_repo={GITHUB_REPO} live_ota_status={} live_ota_latest={}",
                    ota_check["status"],
                    ota_check["latest"]
                );
                println!("log_path={}", log_file_path().to_string_lossy());
                println!("CPU: {}", v["specs"]["cpu"]);
                println!("GPU: {}", v["specs"]["gpu"]);
                println!("RAM: {}", v["specs"]["ram"]);
                println!("BIOS: {}", v["specs"]["bios"]);
                std::process::exit(0);
            }
            Err(e) => {
                eprintln!("SELF_TEST_FAIL: {e}");
                std::process::exit(1);
            }
        }
    }

    let event_loop = EventLoopBuilder::<UserEvent>::with_user_event().build();
    let proxy = event_loop.create_proxy();

    let win_icon = tao::window::Icon::from_rgba(ICON_RGBA.to_vec(), 64, 64).ok();
    let window = WindowBuilder::new()
        .with_title("PC Pulse v2.5.1 — Analisador Gaming")
        .with_window_icon(win_icon)
        .with_inner_size(LogicalSize::new(1220.0, 800.0))
        .with_min_inner_size(LogicalSize::new(900.0, 620.0))
        .build(&event_loop)
        .expect("Falha ao criar janela");

    let mascot_normal_uri = format!("data:image/webp;base64,{}", B64.encode(MASCOT_NORMAL_WEBP));
    let mascot_pout_uri = format!("data:image/webp;base64,{}", B64.encode(MASCOT_POUT_WEBP));
    let mascot_point_uri = format!("data:image/webp;base64,{}", B64.encode(MASCOT_POINT_WEBP));
    let html_final = UI_HTML
        .replace("__INITIAL_PREFS_JSON__", &load_prefs_json())
        .replace("__MASCOT_NORMAL_URI__", &mascot_normal_uri)
        .replace("__MASCOT_POUT_URI__", &mascot_pout_uri)
        .replace("__MASCOT_POINT_URI__", &mascot_point_uri);

    let webview = WebViewBuilder::new()
        .with_html(&html_final)
        .with_ipc_handler(move |req| {
            let Ok(msg) = serde_json::from_str::<IpcMsg>(req.body()) else {
                return;
            };
            let proxy = proxy.clone();
            match msg.cmd.as_str() {
                "scan" => {
                    thread::spawn(move || {
                        let _ = proxy.send_event(UserEvent::ScanDone(run_scanner()));
                    });
                }
                "copy" => {
                    let text = msg.text.unwrap_or_default();
                    thread::spawn(move || {
                        let res = match set_clipboard(&text) {
                            Ok(()) => "Relatório copiado! Cole no Discord.".into(),
                            Err(e) => format!("Erro ao copiar: {e}"),
                        };
                        let _ = proxy.send_event(UserEvent::Toast(res));
                    });
                }
                "export" => {
                    let text = msg.text.unwrap_or_default();
                    thread::spawn(move || {
                        let res = match export_report(&text) {
                            Ok(p) => format!("Salvo em {}", p.file_name().unwrap_or_default().to_string_lossy()),
                            Err(e) => format!("Erro ao salvar: {e}"),
                        };
                        let _ = proxy.send_event(UserEvent::Toast(res));
                    });
                }
                "fix" => {
                    let action = msg.action.unwrap_or_default();
                    thread::spawn(move || {
                        match handle_fix(&action) {
                            Ok(m) => {
                                let _ = proxy.send_event(UserEvent::FixDone(m));
                                thread::sleep(std::time::Duration::from_millis(350));
                                let _ = proxy.send_event(UserEvent::ScanDone(run_scanner()));
                            }
                            Err(e) => {
                                let _ = proxy.send_event(UserEvent::Toast(e));
                            }
                        }
                    });
                }
                "manage_apps" => {
                    let close = msg.close.unwrap_or_default();
                    let lower = msg.lower.unwrap_or_default();
                    let high_power = msg.high_power.unwrap_or(false);
                    thread::spawn(move || {
                        let summary = run_manage_apps(close, lower, high_power);
                        let _ = proxy.send_event(UserEvent::AppsApplied(summary));
                        thread::sleep(std::time::Duration::from_millis(300));
                        let _ = proxy.send_event(UserEvent::ScanDone(run_scanner()));
                    });
                }
                "js_log" => {
                    let lvl = msg.level.unwrap_or_else(|| "ERROR".into());
                    let text = msg.text.unwrap_or_default();
                    if !text.trim().is_empty() {
                        log_line(&lvl, "JS", &truncate_chars(&text, 1200));
                    }
                }
                "get_logs" => {
                    thread::spawn(move || {
                        let payload = serde_json::json!({
                            "path": sanitize_for_share(&log_file_path().to_string_lossy()),
                            "content": read_recent_logs(160),
                        });
                        let _ = proxy.send_event(UserEvent::LogsLoaded(payload.to_string()));
                    });
                }
                "export_bug_report" => {
                    let text = msg.text.unwrap_or_default();
                    thread::spawn(move || {
                        let res = match export_bug_report(&text) {
                            Ok(p) => format!(
                                "Pacote de bug salvo na Área de Trabalho: {}",
                                p.file_name().unwrap_or_default().to_string_lossy()
                            ),
                            Err(e) => {
                                log_line("ERROR", "BUGREPORT", &format!("Falha ao salvar: {e}"));
                                format!("Erro ao salvar relatório de bug: {e}")
                            }
                        };
                        let _ = proxy.send_event(UserEvent::Toast(res));
                    });
                }
                "open_logs_dir" => {
                    if let Err(e) = open_logs_folder() {
                        log_line("ERROR", "LOGS", &format!("Falha ao abrir pasta: {e}"));
                        let _ = proxy.send_event(UserEvent::Toast(format!("Erro ao abrir pasta de logs: {e}")));
                    }
                }
                "test_valorant_net" => {
                    thread::spawn(move || {
                        match run_valorant_net_test() {
                            Ok(json) => {
                                let _ = proxy.send_event(UserEvent::ValNetResult(json));
                            }
                            Err(e) => {
                                log_line("ERROR", "VALNET", &e);
                                let _ = proxy.send_event(UserEvent::Toast(e));
                            }
                        }
                    });
                }
                "check_update" => {
                    let manual = msg.manual.unwrap_or(false);
                    thread::spawn(move || {
                        let res = check_for_update(manual);
                        let _ = proxy.send_event(UserEvent::UpdateResult(res.to_string()));
                    });
                }
                "apply_update" => {
                    let url = msg.url.unwrap_or_default();
                    let sha_url = msg.sha_url;
                    let version = msg.version.unwrap_or_default();
                    thread::spawn(move || {
                        match apply_update(&url, sha_url.as_deref(), &version) {
                            Ok(()) => {
                                let _ = proxy.send_event(UserEvent::UpdateReadyToRestart);
                            }
                            Err(e) => {
                                log_line("ERROR", "UPDATE", &e);
                                let _ = proxy.send_event(UserEvent::UpdateError(e));
                            }
                        }
                    });
                }
                "open_url" => {
                    if let Some(u) = msg.url {
                        open_https_url(&u);
                    }
                }
                "save_prefs" => {
                    let text = msg.text.unwrap_or_default();
                    thread::spawn(move || {
                        save_prefs_json(&text);
                    });
                }
                _ => {}
            }
        })
        .build(&window)
        .expect("Falha ao iniciar WebView2");

    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::Wait;
        match event {
            Event::WindowEvent {
                event: WindowEvent::CloseRequested,
                ..
            } => *control_flow = ControlFlow::Exit,
            Event::UserEvent(UserEvent::ScanDone(Ok(json))) => {
                let _ = webview.evaluate_script(&js_call("__onScanResult", &json));
            }
            Event::UserEvent(UserEvent::ScanDone(Err(err))) => {
                let _ = webview.evaluate_script(&js_call("__onScanError", &err));
            }
            Event::UserEvent(UserEvent::Toast(msg)) => {
                let _ = webview.evaluate_script(&js_call("__onToast", &msg));
            }
            Event::UserEvent(UserEvent::AppsApplied(msg)) => {
                let _ = webview.evaluate_script(&js_call("__onAppsApplied", &msg));
            }
            Event::UserEvent(UserEvent::FixDone(msg)) => {
                let _ = webview.evaluate_script(&js_call("__onFixDone", &msg));
            }
            Event::UserEvent(UserEvent::LogsLoaded(json)) => {
                let _ = webview.evaluate_script(&js_call("__onLogsLoaded", &json));
            }
            Event::UserEvent(UserEvent::ValNetResult(json)) => {
                let _ = webview.evaluate_script(&js_call("__onValNetResult", &json));
            }
            Event::UserEvent(UserEvent::UpdateResult(json)) => {
                let _ = webview.evaluate_script(&js_call("__onUpdateResult", &json));
            }
            Event::UserEvent(UserEvent::UpdateError(msg)) => {
                let _ = webview.evaluate_script(&js_call("__onUpdateError", &msg));
            }
            Event::UserEvent(UserEvent::UpdateReadyToRestart) => {
                std::process::exit(0);
            }
            _ => {}
        }
    });
}
