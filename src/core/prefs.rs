use std::env;
use std::fs;
use std::path::PathBuf;

use crate::core::logger::log_line;

const MAX_PREFS_BYTES: usize = 32_768;

pub fn prefs_file_path() -> PathBuf {
    env::var("LOCALAPPDATA")
        .map(|base| PathBuf::from(base).join("PCPulse").join("prefs.json"))
        .unwrap_or_else(|_| env::temp_dir().join("pcpulse_prefs.json"))
}

pub fn load_prefs_json() -> String {
    let path = prefs_file_path();
    let Ok(raw) = fs::read_to_string(&path) else {
        return "{}".into();
    };
    let trimmed = raw.trim();
    if trimmed.len() > MAX_PREFS_BYTES {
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

pub fn save_prefs_json(raw: &str) {
    if raw.len() > MAX_PREFS_BYTES {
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
