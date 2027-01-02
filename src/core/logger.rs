use std::env;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::PathBuf;
use std::process::Command;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, SystemTime};

use crate::APP_VERSION;

pub const LOG_RETENTION_DAYS: u64 = 3;
const MAX_DAILY_LOG_BYTES: u64 = 4 * 1024 * 1024;

#[repr(C)]
pub struct WinSystemTime {
    pub w_year: u16,
    pub w_month: u16,
    pub w_day_of_week: u16,
    pub w_day: u16,
    pub w_hour: u16,
    pub w_minute: u16,
    pub w_second: u16,
    pub w_milliseconds: u16,
}

#[link(name = "kernel32")]
extern "system" {
    fn GetLocalTime(lp_system_time: *mut WinSystemTime);
}

pub fn local_time() -> WinSystemTime {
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

pub fn today_date_str() -> String {
    let st = local_time();
    format!("{:04}-{:02}-{:02}", st.w_year, st.w_month, st.w_day)
}

pub fn now_log_ts() -> String {
    let st = local_time();
    format!(
        "{:04}-{:02}-{:02} {:02}:{:02}:{:02}.{:03}",
        st.w_year, st.w_month, st.w_day, st.w_hour, st.w_minute, st.w_second, st.w_milliseconds
    )
}

pub fn now_file_ts() -> String {
    let st = local_time();
    format!(
        "{:04}{:02}{:02}_{:02}{:02}{:02}",
        st.w_year, st.w_month, st.w_day, st.w_hour, st.w_minute, st.w_second
    )
}

static LOG_LOCK: OnceLock<Mutex<()>> = OnceLock::new();

pub fn logs_dir() -> PathBuf {
    env::var("LOCALAPPDATA")
        .map(|base| PathBuf::from(base).join("PCPulse").join("logs"))
        .unwrap_or_else(|_| env::temp_dir().join("PCPulse_logs"))
}

pub fn log_file_path() -> PathBuf {
    logs_dir().join(format!("pcpulse-{}.log", today_date_str()))
}

pub fn last_trace_path() -> PathBuf {
    logs_dir().join("last_scan_trace.txt")
}

/// Removes log/trace archive files older than `retention_days` (never touches today's log or `last_scan_trace.txt`).
/// Returns `(removed_count, kept_count, total_kept_bytes)`.
pub fn cleanup_old_logs(retention_days: u64) -> (usize, usize, u64) {
    let dir = logs_dir();
    let Ok(entries) = fs::read_dir(&dir) else {
        return (0, 0, 0);
    };
    let today_name = format!("pcpulse-{}.log", today_date_str());
    let max_age = Duration::from_secs(retention_days.saturating_mul(86_400));
    let now = SystemTime::now();
    let mut removed = 0usize;
    let mut kept = 0usize;
    let mut kept_bytes = 0u64;

    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        let name = path
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("")
            .to_string();
        let lower = name.to_ascii_lowercase();
        let is_log_ext = lower.ends_with(".log") || lower.ends_with(".txt");
        if !is_log_ext {
            continue;
        }
        let is_protected = name.eq_ignore_ascii_case(&today_name)
            || name.eq_ignore_ascii_case("last_scan_trace.txt");

        let Ok(meta) = fs::metadata(&path) else {
            continue;
        };
        let is_old = meta
            .modified()
            .ok()
            .and_then(|m| now.duration_since(m).ok())
            .map(|age| age > max_age)
            .unwrap_or(false);

        if !is_protected && is_old {
            if fs::remove_file(&path).is_ok() {
                removed += 1;
                continue;
            }
        }
        kept += 1;
        kept_bytes = kept_bytes.saturating_add(meta.len());
    }
    (removed, kept, kept_bytes)
}

pub fn logs_stats() -> serde_json::Value {
    let dir = logs_dir();
    let mut file_count = 0usize;
    let mut total_bytes = 0u64;
    if let Ok(entries) = fs::read_dir(&dir) {
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_file() {
                if let Ok(meta) = fs::metadata(&path) {
                    file_count += 1;
                    total_bytes = total_bytes.saturating_add(meta.len());
                }
            }
        }
    }
    serde_json::json!({
        "path": sanitize_for_share(&log_file_path().to_string_lossy()),
        "dir": sanitize_for_share(&dir.to_string_lossy()),
        "retentionDays": LOG_RETENTION_DAYS,
        "fileCount": file_count,
        "totalKb": ((total_bytes + 512) / 1024)
    })
}

pub fn log_line(level: &str, source: &str, msg: &str) {
    let lock = LOG_LOCK.get_or_init(|| Mutex::new(()));
    let Ok(_guard) = lock.lock() else { return };
    let dir = logs_dir();
    let _ = fs::create_dir_all(&dir);
    let path = dir.join(format!("pcpulse-{}.log", today_date_str()));
    let clean_msg = sanitize_for_share(&msg.replace('\r', "").replace('\n', " | "));
    let line = format!("[{}] [{level}] [{source}] {clean_msg}\n", now_log_ts());
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(path) {
        let _ = f.write_all(line.as_bytes());
    }
}

pub fn init_logger() {
    let dir = logs_dir();
    let _ = fs::create_dir_all(&dir);
    let (removed, kept, kept_bytes) = cleanup_old_logs(LOG_RETENTION_DAYS);
    let path = log_file_path();
    if let Ok(meta) = fs::metadata(&path) {
        if meta.len() > MAX_DAILY_LOG_BYTES {
            let prev = dir.join(format!("pcpulse-{}.prev.log", today_date_str()));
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
            "=== PC Pulse v{APP_VERSION} iniciado | pid={} | arch={} | os={} | retenção={}d | limpos={} | mantidos={} ({} KB) ===",
            std::process::id(),
            env::consts::ARCH,
            env::consts::OS,
            LOG_RETENTION_DAYS,
            removed,
            kept,
            (kept_bytes + 512) / 1024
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

pub fn sanitize_for_share(text: &str) -> String {
    let user = env::var("USERNAME").unwrap_or_default();
    if user.trim().is_empty() || user.eq_ignore_ascii_case("USER") {
        return text.to_string();
    }
    let step1 = mask_user_segments(text, &user, '\\');
    mask_user_segments(&step1, &user, '/')
}

pub fn log_scan_report(parsed: &serde_json::Value) {
    let mut out = String::with_capacity(32 * 1024);
    let ver = parsed["version"].as_str().unwrap_or(APP_VERSION);
    let ts = parsed["timestamp"].as_str().unwrap_or("-");
    let dur = parsed["meta"]["durationMs"].as_i64().unwrap_or(0);
    let ps_ver = parsed["meta"]["psVersion"].as_str().unwrap_or("-");
    let is_admin = parsed["meta"]["isAdmin"].as_bool().unwrap_or(false);
    let score = parsed["score"].as_i64().unwrap_or(0);
    let grade = parsed["grade"].as_str().unwrap_or("?");
    let c_ok = parsed["counts"]["ok"].as_i64().unwrap_or(0);
    let c_warn = parsed["counts"]["warn"].as_i64().unwrap_or(0);
    let c_act = parsed["counts"]["action"].as_i64().unwrap_or(0);
    let c_info = parsed["counts"]["info"].as_i64().unwrap_or(0);
    let c_tot = parsed["counts"]["total"].as_i64().unwrap_or(0);
    let warns = parsed["meta"]["warnings"].as_array();
    let warn_cnt = warns.map(|a| a.len()).unwrap_or(0);

    out.push_str(&format!(
        "=== PC PULSE v{ver} — RAIO-X TÉCNICO DO SCAN ===\n\
         Data: {ts} | Duração PS1: {dur} ms | PS: {ps_ver} | Admin: {is_admin}\n\
         Score: {score}/100 (Nota {grade}) | OK={c_ok} WARN={c_warn} ACTION={c_act} INFO={c_info} TOTAL={c_tot} | PS Warnings={warn_cnt}\n"
    ));
    if let Some(sp) = parsed["specs"].as_object() {
        out.push_str(&format!(
            "Specs: CPU={} ({}) | GPU={} ({}) | RAM={} | OS={} | Monitor={} | Rede={}\n",
            sp.get("cpu").and_then(|v| v.as_str()).unwrap_or("-"),
            sp.get("cpuCores").and_then(|v| v.as_str()).unwrap_or("-"),
            sp.get("gpu").and_then(|v| v.as_str()).unwrap_or("-"),
            sp.get("gpuDriver").and_then(|v| v.as_str()).unwrap_or("-"),
            sp.get("ram").and_then(|v| v.as_str()).unwrap_or("-"),
            sp.get("os").and_then(|v| v.as_str()).unwrap_or("-"),
            sp.get("monitor").and_then(|v| v.as_str()).unwrap_or("-"),
            sp.get("network").and_then(|v| v.as_str()).unwrap_or("-"),
        ));
    }

    out.push_str("\n=== [1] RAW DIAGNOSTIC TRACE ===\n");
    if let Some(traces) = parsed["meta"]["debugTrace"].as_array() {
        if traces.is_empty() {
            out.push_str("(vazio)\n");
        } else {
            for t in traces {
                if let Some(s) = t.as_str() {
                    out.push_str(s);
                    out.push('\n');
                }
            }
        }
    }

    out.push_str("\n=== [2] ALL CHECKS BY CATEGORY ===\n");
    if let Some(cats) = parsed["categories"].as_array() {
        for cat in cats {
            let ct = cat["title"].as_str().unwrap_or("?");
            out.push_str(&format!("\n-- Categoria: {ct} --\n"));
            if let Some(checks) = cat["checks"].as_array() {
                for c in checks {
                    let st = c["status"].as_str().unwrap_or("?").to_ascii_uppercase();
                    let imp = c["impact"].as_str().unwrap_or("-");
                    let id = c["id"].as_str().unwrap_or("-");
                    let title = c["title"].as_str().unwrap_or("-");
                    let val = c["value"].as_str().unwrap_or("-");
                    out.push_str(&format!("[{st}] [{imp}] {id} | {title} = {val}\n"));
                    let det = c["detail"].as_str().unwrap_or("").trim();
                    if !det.is_empty() {
                        out.push_str(&format!("   detail: {det}\n"));
                    }
                    let fix = c["fix"].as_str().unwrap_or("").trim();
                    if !fix.is_empty() {
                        out.push_str(&format!("   fix: {fix}\n"));
                    }
                }
            }
        }
    }

    out.push_str("\n=== [3] INSTALLED GAMES & CONFIG CHECKS ===\n");
    if let Some(games) = parsed["supportedGames"].as_array() {
        for g in games {
            let gid = g["id"].as_str().unwrap_or("");
            let gname = g["name"].as_str().unwrap_or("?");
            let inst = g["installed"].as_bool().unwrap_or(false);
            let gs = &parsed["gameScores"][gid];
            if !inst {
                out.push_str(&format!("[OFF] {gname} ({gid})\n"));
                continue;
            }
            let gscore = gs["score"].as_i64().unwrap_or(0);
            let ggrade = gs["grade"].as_str().unwrap_or("?");
            let gsum = g["configSummary"].as_str().unwrap_or("");
            out.push_str(&format!("[INSTALLED] {gname} ({gid}) | Score={gscore}/100 ({ggrade}) | {gsum}\n"));
            for bucket in ["configChecks", "graphicsChecks"] {
                if let Some(arr) = gs[bucket].as_array() {
                    for c in arr {
                        let st = c["status"].as_str().unwrap_or("?").to_ascii_uppercase();
                        let id = c["id"].as_str().unwrap_or("-");
                        let title = c["title"].as_str().unwrap_or("-");
                        let val = c["value"].as_str().unwrap_or("-");
                        out.push_str(&format!("   [{st}] {id} | {title} = {val}\n"));
                    }
                }
            }
        }
    }

    out.push_str("\n=== [4] SCANNER WARNINGS ===\n");
    if let Some(w_arr) = warns {
        if w_arr.is_empty() {
            out.push_str("(0 avisos)\n");
        } else {
            for w in w_arr {
                if let Some(s) = w.as_str() {
                    out.push_str(s);
                    out.push('\n');
                }
            }
        }
    }

    let sanitized = sanitize_for_share(&out);
    let lock = LOG_LOCK.get_or_init(|| Mutex::new(()));
    let Ok(_guard) = lock.lock() else { return };
    let dir = logs_dir();
    let _ = fs::create_dir_all(&dir);

    let trace_file = dir.join("last_scan_trace.txt");
    let _ = fs::write(&trace_file, sanitized.as_bytes());

    let daily_file = dir.join(format!("pcpulse-{}.log", today_date_str()));
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(&daily_file) {
        let header = format!("\n[{}] [INFO] [SCAN_REPORT] --- SCAN START ---\n", now_log_ts());
        let footer = format!("[{}] [INFO] [SCAN_REPORT] --- SCAN END ---\n\n", now_log_ts());
        let _ = f.write_all(header.as_bytes());
        let _ = f.write_all(sanitized.as_bytes());
        let _ = f.write_all(footer.as_bytes());
    }
    drop(_guard);
    let _ = cleanup_old_logs(LOG_RETENTION_DAYS);
}

pub fn read_last_scan_trace() -> String {
    match fs::read_to_string(last_trace_path()) {
        Ok(c) if !c.trim().is_empty() => sanitize_for_share(&c),
        _ => "Nenhuma análise concluída ainda.".into(),
    }
}

pub fn read_recent_logs(max_lines: usize) -> String {
    let path = log_file_path();
    let content = match fs::read_to_string(&path) {
        Ok(c) => c,
        Err(_) => return "Nenhum log registrado hoje ainda.".into(),
    };
    let lines: Vec<&str> = content.lines().collect();
    let start = lines.len().saturating_sub(max_lines);
    sanitize_for_share(&lines[start..].join("\n"))
}

pub fn truncate_chars(s: &str, max_chars: usize) -> String {
    let mut iter = s.chars();
    let collected: String = iter.by_ref().take(max_chars).collect();
    if iter.next().is_some() {
        format!("{collected}... [truncado]")
    } else {
        collected
    }
}

pub fn export_bug_report(note_and_specs: &str) -> Result<PathBuf, String> {
    let desktop = env::var("USERPROFILE")
        .map(PathBuf::from)
        .unwrap_or_else(|_| env::temp_dir())
        .join("Desktop");
    let path = desktop.join(format!("PC_Pulse_BugReport_{}.txt", now_file_ts()));
    let trace = read_last_scan_trace();
    let logs = read_recent_logs(400);
    let body = format!(
        "PC Pulse v{APP_VERSION} — Pacote Pro de Diagnóstico / Bug Report\n\
         Gerado em: {}\n\
         Arch: {} | OS: {} | Retenção de logs: {} dias\n\
         Nota: caminhos com nome de usuário foram anonimizados (<USER>).\n\
         ----------------------------------------------------------------\n\
         {}\n\
         ----------------------------------------------------------------\n\
         {}\n\
         ----------------------------------------------------------------\n\
         LOG DIÁRIO RECENTE (últimas 400 linhas):\n\
         {}\n",
        now_log_ts(),
        env::consts::ARCH,
        env::consts::OS,
        LOG_RETENTION_DAYS,
        sanitize_for_share(note_and_specs.trim()),
        trace,
        logs
    );
    fs::write(&path, body.as_bytes()).map_err(|e| e.to_string())?;
    log_line("INFO", "BUGREPORT", &format!("Salvo em {}", path.to_string_lossy()));
    Ok(path)
}

pub fn open_logs_folder() -> Result<(), String> {
    let dir = logs_dir();
    let _ = fs::create_dir_all(&dir);
    Command::new("explorer.exe")
        .arg(&dir)
        .spawn()
        .map_err(|e| e.to_string())?;
    Ok(())
}
