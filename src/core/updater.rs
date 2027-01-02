use std::env;
use std::fs;
use std::os::windows::process::CommandExt;
use std::path::PathBuf;
use std::process::Command;

use crate::core::logger::{log_line, truncate_chars};
use crate::core::runner::{encode_utf16le_b64, CREATE_NO_WINDOW};
use crate::APP_VERSION;

pub const GITHUB_REPO: &str = "ari123rm/pc-pulse";

pub fn parse_semver(v: &str) -> Option<(u32, u32, u32)> {
    let clean = v.trim().trim_start_matches(['v', 'V']);
    let core = clean.split(['-', '+']).next().unwrap_or(clean);
    let mut parts = core.split('.');
    let major = parts.next()?.parse::<u32>().ok()?;
    let minor = parts.next().unwrap_or("0").parse::<u32>().ok()?;
    let patch = parts.next().unwrap_or("0").parse::<u32>().ok()?;
    Some((major, minor, patch))
}

pub fn is_newer_version(remote: &str, current: &str) -> bool {
    match (parse_semver(remote), parse_semver(current)) {
        (Some(r), Some(c)) => r > c,
        _ => false,
    }
}

pub fn allowed_release_url(url: &str) -> bool {
    let prefix = format!("https://github.com/{GITHUB_REPO}/releases/download/");
    url.starts_with(&prefix)
        && !url.contains('"')
        && !url.contains('\'')
        && !url.contains('\n')
        && !url.contains('\r')
}

pub fn sanitize_version_tag(v: &str) -> String {
    v.chars()
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_'))
        .take(32)
        .collect()
}

pub fn check_for_update(manual: bool) -> serde_json::Value {
    log_line(
        "INFO",
        "UPDATE",
        &format!("Verificando atualizações em {GITHUB_REPO} (manual={manual}, via=redirect)..."),
    );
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

pub fn apply_update(url: &str, sha_url: Option<&str>, version: &str) -> Result<(), String> {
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

    let data = fs::read(&tmp_exe).map_err(|e| format!("Falha ao validar arquivo baixado: {e}"))?;
    if data.len() < 200 * 1024 || &data[0..2] != b"MZ" {
        let _ = fs::remove_file(&tmp_exe);
        return Err("Arquivo baixado inválido (falha na verificação PE/tamanho).".into());
    }
    drop(data);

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
