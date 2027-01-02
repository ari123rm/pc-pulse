use std::env;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::PathBuf;
use std::process::Command;
use std::sync::{Mutex, OnceLock};

use crate::APP_VERSION;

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
    logs_dir().join("pcpulse.log")
}

pub fn log_line(level: &str, source: &str, msg: &str) {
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

pub fn init_logger() {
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

pub fn sanitize_for_share(text: &str) -> String {
    let user = env::var("USERNAME").unwrap_or_default();
    if user.trim().is_empty() || user.eq_ignore_ascii_case("USER") {
        return text.to_string();
    }
    let step1 = mask_user_segments(text, &user, '\\');
    mask_user_segments(&step1, &user, '/')
}

pub fn read_recent_logs(max_lines: usize) -> String {
    let path = log_file_path();
    let content = match fs::read_to_string(&path) {
        Ok(c) => c,
        Err(_) => return "Nenhum log registrado ainda.".into(),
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

pub fn open_logs_folder() -> Result<(), String> {
    let dir = logs_dir();
    let _ = fs::create_dir_all(&dir);
    Command::new("explorer.exe")
        .arg(&dir)
        .spawn()
        .map_err(|e| e.to_string())?;
    Ok(())
}
