#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod core;

use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use serde::Deserialize;
use std::env;
use std::fs;
use std::thread;
use std::time::Duration;
use tao::{
    dpi::LogicalSize,
    event::{Event, WindowEvent},
    event_loop::{ControlFlow, EventLoopBuilder},
    window::WindowBuilder,
};
use wry::WebViewBuilder;

use core::actions::{export_report, handle_fix, open_https_url, run_manage_apps, set_clipboard};
use core::logger::{
    cleanup_old_logs, export_bug_report, init_logger, last_trace_path, log_file_path, log_line,
    logs_stats, open_logs_folder, read_last_scan_trace, read_recent_logs, truncate_chars,
    LOG_RETENTION_DAYS,
};
use core::prefs::{load_prefs_json, save_prefs_json};
use core::runner::{run_scanner, run_valorant_net_test};
use core::updater::{allowed_release_url, apply_update, check_for_update, is_newer_version, GITHUB_REPO};

pub const APP_VERSION: &str = env!("CARGO_PKG_VERSION");

const ICON_RGBA: &[u8] = include_bytes!("assets/icon_64.rgba");
const MASCOT_NORMAL_WEBP: &[u8] = include_bytes!("assets/mascot_normal.webp");
const MASCOT_POUT_WEBP: &[u8] = include_bytes!("assets/mascot_pout.webp");
const MASCOT_POINT_WEBP: &[u8] = include_bytes!("assets/mascot_point.webp");

const UI_INDEX_HTML: &str = include_str!("ui/index.html");
const CSS_THEME: &str = include_str!("ui/css/theme.css");
const CSS_VIEWS: &str = include_str!("ui/css/views.css");
const CSS_MASCOT: &str = include_str!("ui/css/mascot.css");
const JS_00: &str = include_str!("ui/js/00_state.js");
const JS_10: &str = include_str!("ui/js/10_idol.js");
const JS_20: &str = include_str!("ui/js/20_overview.js");
const JS_30: &str = include_str!("ui/js/30_games.js");
const JS_40: &str = include_str!("ui/js/40_catalog.js");
const JS_50: &str = include_str!("ui/js/50_apps.js");
const JS_90: &str = include_str!("ui/js/90_app.js");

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

fn build_ui_html() -> String {
    let css = format!("{CSS_THEME}\n{CSS_VIEWS}\n{CSS_MASCOT}");
    let js = format!("{JS_00}\n{JS_10}\n{JS_20}\n{JS_30}\n{JS_40}\n{JS_50}\n{JS_90}");
    let mascot_normal_uri = format!("data:image/webp;base64,{}", B64.encode(MASCOT_NORMAL_WEBP));
    let mascot_pout_uri = format!("data:image/webp;base64,{}", B64.encode(MASCOT_POUT_WEBP));
    let mascot_point_uri = format!("data:image/webp;base64,{}", B64.encode(MASCOT_POINT_WEBP));
    UI_INDEX_HTML
        .replace("/*__APP_CSS__*/", &css)
        .replace("/*__APP_JS__*/", &js)
        .replace("__APP_VERSION__", APP_VERSION)
        .replace("__INITIAL_PREFS_JSON__", &load_prefs_json())
        .replace("__MASCOT_NORMAL_URI__", &mascot_normal_uri)
        .replace("__MASCOT_POUT_URI__", &mascot_pout_uri)
        .replace("__MASCOT_POINT_URI__", &mascot_point_uri)
}

fn js_call(fn_name: &str, arg: &str) -> String {
    let quoted = serde_json::to_string(arg).unwrap_or_else(|_| "\"\"".into());
    format!("window.{fn_name}({quoted});")
}

fn run_self_test() -> ! {
    let semver_ok = is_newer_version("v3.3.1", APP_VERSION)
        && !is_newer_version(APP_VERSION, APP_VERSION)
        && !is_newer_version("3.2.1", APP_VERSION)
        && is_newer_version("v4.0.0", APP_VERSION)
        && allowed_release_url(&format!("https://github.com/{GITHUB_REPO}/releases/download/v3.4.0/PCPulse.exe"))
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
            let ps_warnings = v["meta"]["warnings"].as_array().map(|a| a.len()).unwrap_or(0);
            let log_ok = fs::metadata(log_file_path()).map(|m| m.len() > 0).unwrap_or(false);
            let last_trace_ok = fs::metadata(last_trace_path()).map(|m| m.len() > 500).unwrap_or(false);
            let trace_lines = v["meta"]["debugTrace"].as_array().map(|a| a.len()).unwrap_or(0);
            let supported_count = v["supportedGames"].as_array().map(|a| a.len()).unwrap_or(0);
            let deadlock_present = v["gameScores"]["deadlock"]["score"].is_i64();
            let rl_present = v["gameScores"]["rocket_league"]["score"].is_i64();
            let game_scores_ok = v["gameScores"]["valorant"]["score"].is_i64()
                && v["gameScores"]["cs2"]["score"].is_i64()
                && v["gameScores"]["lol"]["score"].is_i64()
                && v["gameScores"]["minecraft"]["score"].is_i64()
                && deadlock_present
                && rl_present;
            let cs2_fps_removed = v["games"]["cs2"]["fpsSupport"].as_str() == Some("none")
                && v["games"]["cs2"].get("sessions").is_none();
            let score_breakdown_ok = v["scoreBreakdown"]["perCategory"].as_array().map(|a| !a.is_empty()).unwrap_or(false)
                && v["scoreBreakdown"]["deductions"].is_array();
            let specs_full_ok = v["specsFull"]["ram"]["sticks"].as_array().map(|a| !a.is_empty()).unwrap_or(false)
                && v["specsFull"]["gpus"].as_array().map(|a| !a.is_empty()).unwrap_or(false);
            let val_net_count = v["valorantNet"].as_array().map(|a| a.len()).unwrap_or(0);
            let mut physical_info_ok = true;
            let mut hags_summary = String::from("missing");
            let mut fast_start_summary = String::from("missing");
            if let Some(cats) = v["categories"].as_array() {
                for cat in cats {
                    if let Some(checks) = cat["checks"].as_array() {
                        for c in checks {
                            let id = c["id"].as_str().unwrap_or("");
                            let st = c["status"].as_str().unwrap_or("");
                            let val = c["value"].as_str().unwrap_or("");
                            if id == "hags" {
                                hags_summary = format!("{st}:{val}");
                            } else if id == "fast_startup" {
                                fast_start_summary = format!("{st}:{val}");
                            }
                            if matches!(
                                id,
                                "ram_channel"
                                    | "ram_kits"
                                    | "mon_hz"
                                    | "mon_mixed"
                                    | "net_type"
                                    | "mouse_sens"
                                    | "vrr_mpo"
                                    | "visual_dwm"
                                    | "bios_virt_iommu"
                                    | "gpu_hw_scaling"
                                    | "win_sysmain"
                                    | "win_focus_assist"
                                    | "ntfs_lastaccess"
                                    | "ntfs_8dot3"
                                    | "net_nagle"
                            ) && (st == "warn" || st == "action")
                            {
                                physical_info_ok = false;
                            }
                        }
                    }
                }
            }
            let val_sessions = v["games"]["valorantSessions"].as_array().map(|a| a.len()).unwrap_or(0);
            let lol_sessions = v["games"]["lol"]["sessions"].as_array().map(|a| a.len()).unwrap_or(0);
            let mc_sessions = v["games"]["minecraft"]["sessions"].as_array().map(|a| a.len()).unwrap_or(0);
            let installed_supported = v["supportedGames"]
                .as_array()
                .map(|arr| arr.iter().filter(|g| g["installed"].as_bool() == Some(true)).count())
                .unwrap_or(0);

            println!(
                "SELF_TEST_OK version={} score={} grade={} ok={} warn={} action={} total={} utf8_clean=true log_file_ok={log_ok} last_trace_ok={last_trace_ok} trace_lines={trace_lines} ps_warnings={ps_warnings}",
                v["version"], v["score"], v["grade"], v["counts"]["ok"], v["counts"]["warn"], v["counts"]["action"], v["counts"]["total"]
            );
            println!(
                "hags=[{hags_summary}] fast_startup=[{fast_start_summary}]"
            );
            println!(
                "score_breakdown_ok={score_breakdown_ok} specs_full_ok={specs_full_ok} val_net_count={val_net_count} physical_info_ok={physical_info_ok} game_scores_ok={game_scores_ok}"
            );
            let total_checks = v["counts"]["total"].as_u64().unwrap_or(0);
            let installed_names: Vec<&str> = v["supportedGames"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter(|g| g["installed"].as_bool() == Some(true))
                        .filter_map(|g| g["name"].as_str())
                        .collect()
                })
                .unwrap_or_default();
            println!(
                "supported_games_count={supported_count} installed_supported={installed_supported} installed_names={:?} deadlock_present={deadlock_present} rocket_league_present={rl_present} cs2_fps_removed={cs2_fps_removed}",
                installed_names
            );
            println!(
                "val_sessions={val_sessions} lol_sessions={lol_sessions} mc_sessions={mc_sessions} running_apps={}",
                v["runningApps"].as_array().map(|a| a.len()).unwrap_or(0)
            );
            let val_ded_ids: Vec<&str> = v["gameScores"]["valorant"]["deductions"]
                .as_array()
                .map(|arr| arr.iter().filter_map(|d| d["id"].as_str()).collect())
                .unwrap_or_default();
            let val_gfx_cnt = v["gameScores"]["valorant"]["graphicsChecks"]
                .as_array()
                .map(|a| a.len())
                .unwrap_or(0);
            let val_cfg_cnt = v["gameScores"]["valorant"]["configChecks"]
                .as_array()
                .map(|a| a.len())
                .unwrap_or(0);
            println!(
                "val_score={} cs2_score={} lol_score={} mc_score={} deadlock_score={} rl_score={} val_cfg={val_cfg_cnt} val_gfx={val_gfx_cnt} val_ded={:?}",
                v["gameScores"]["valorant"]["score"],
                v["gameScores"]["cs2"]["score"],
                v["gameScores"]["lol"]["score"],
                v["gameScores"]["minecraft"]["score"],
                v["gameScores"]["deadlock"]["score"],
                v["gameScores"]["rocket_league"]["score"],
                val_ded_ids
            );
            let ota = check_for_update(false);
            println!(
                "semver_ok={semver_ok} github_repo={GITHUB_REPO} live_ota_status={} live_ota_latest={}",
                ota["status"], ota["latest"]
            );
            if !game_scores_ok || supported_count < 22 || !cs2_fps_removed || !physical_info_ok || total_checks < 100 || !last_trace_ok {
                eprintln!("SELF_TEST_FAIL: structural contract violated (total_checks={total_checks}, last_trace_ok={last_trace_ok})");
                std::process::exit(1);
            }
            std::process::exit(0);
        }
        Err(e) => {
            eprintln!("SELF_TEST_FAIL: {e}");
            std::process::exit(1);
        }
    }
}

fn main() {
    init_logger();
    if env::args().any(|a| a == "--self-test") {
        run_self_test();
    }

    let event_loop = EventLoopBuilder::<UserEvent>::with_user_event().build();
    let proxy = event_loop.create_proxy();

    let win_icon = tao::window::Icon::from_rgba(ICON_RGBA.to_vec(), 64, 64).ok();
    let window = WindowBuilder::new()
        .with_title(format!("PC Pulse v{APP_VERSION} — Analisador Gaming"))
        .with_window_icon(win_icon)
        .with_inner_size(LogicalSize::new(1240.0, 810.0))
        .with_min_inner_size(LogicalSize::new(920.0, 640.0))
        .build(&event_loop)
        .expect("Falha ao criar janela");

    let html_final = build_ui_html();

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
                    thread::spawn(move || match handle_fix(&action) {
                        Ok(m) => {
                            let _ = proxy.send_event(UserEvent::FixDone(m));
                            thread::sleep(Duration::from_millis(350));
                            let _ = proxy.send_event(UserEvent::ScanDone(run_scanner()));
                        }
                        Err(e) => {
                            let _ = proxy.send_event(UserEvent::Toast(e));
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
                        thread::sleep(Duration::from_millis(300));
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
                        let mut payload = logs_stats();
                        payload["content"] = serde_json::Value::String(read_recent_logs(600));
                        payload["trace"] = serde_json::Value::String(read_last_scan_trace());
                        let _ = proxy.send_event(UserEvent::LogsLoaded(payload.to_string()));
                    });
                }
                "cleanup_logs" => {
                    thread::spawn(move || {
                        let (removed, kept, kept_bytes) = cleanup_old_logs(LOG_RETENTION_DAYS);
                        let kb = (kept_bytes + 512) / 1024;
                        let msg = format!(
                            "Logs antigos limpos (>{LOG_RETENTION_DAYS}d): {removed} removido(s), {kept} mantido(s) ({kb} KB)."
                        );
                        log_line("INFO", "LOGS", &msg);
                        let _ = proxy.send_event(UserEvent::Toast(msg));
                        let mut payload = logs_stats();
                        payload["content"] = serde_json::Value::String(read_recent_logs(600));
                        payload["trace"] = serde_json::Value::String(read_last_scan_trace());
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
                    thread::spawn(move || match run_valorant_net_test() {
                        Ok(json) => {
                            let _ = proxy.send_event(UserEvent::ValNetResult(json));
                        }
                        Err(e) => {
                            log_line("ERROR", "VALNET", &e);
                            let _ = proxy.send_event(UserEvent::Toast(e));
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
                    thread::spawn(move || match apply_update(&url, sha_url.as_deref(), &version) {
                        Ok(()) => {
                            let _ = proxy.send_event(UserEvent::UpdateReadyToRestart);
                        }
                        Err(e) => {
                            log_line("ERROR", "UPDATE", &e);
                            let _ = proxy.send_event(UserEvent::UpdateError(e));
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
