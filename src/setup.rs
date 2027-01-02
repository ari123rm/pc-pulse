#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use serde::Deserialize;
use std::env;
use std::fs;
use std::os::windows::process::CommandExt;
use std::path::PathBuf;
use std::process::Command;
use std::thread;
use tao::{
    dpi::LogicalSize,
    event::{Event, WindowEvent},
    event_loop::{ControlFlow, EventLoopBuilder},
    window::WindowBuilder,
};
use wry::WebViewBuilder;

const APP_VERSION: &str = env!("CARGO_PKG_VERSION");
const CREATE_NO_WINDOW: u32 = 0x08000000;
const APP_BYTES: &[u8] = include_bytes!("../target/release/PCPulse.exe");
const ICON_RGBA: &[u8] = include_bytes!("assets/icon_64.rgba");

#[derive(Debug)]
enum SetupEvent {
    Installed(Result<String, String>),
    Uninstalled(Result<(), String>),
}

#[derive(Deserialize)]
struct SetupMsg {
    cmd: String,
    desktop: Option<bool>,
    start_menu: Option<bool>,
}

fn install_dir() -> PathBuf {
    env::var("LOCALAPPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(|_| env::temp_dir())
        .join("PCPulse")
}

fn is_installed() -> bool {
    install_dir().join("PCPulse.exe").exists()
}

fn run_ps_hidden(script: &str) -> Result<(), String> {
    let pid = std::process::id();
    let tmp_ps1 = env::temp_dir().join(format!("pcpulse_setup_{pid}.ps1"));
    let mut bytes = Vec::with_capacity(3 + script.len());
    bytes.extend_from_slice(&[0xEF, 0xBB, 0xBF]);
    bytes.extend_from_slice(script.as_bytes());
    fs::write(&tmp_ps1, bytes).map_err(|e| e.to_string())?;
    let status = Command::new("powershell")
        .args([
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            &tmp_ps1.to_string_lossy(),
        ])
        .creation_flags(CREATE_NO_WINDOW)
        .status();
    let _ = fs::remove_file(&tmp_ps1);
    let status = status.map_err(|e| e.to_string())?;
    if status.success() {
        Ok(())
    } else {
        Err("Falha ao executar comando de instalação".into())
    }
}

fn do_install(create_desktop: bool, create_start: bool) -> Result<String, String> {
    let dir = install_dir();
    fs::create_dir_all(&dir).map_err(|e| format!("Falha ao criar pasta: {e}"))?;
    let exe = dir.join("PCPulse.exe");
    fs::write(&exe, APP_BYTES).map_err(|e| format!("Falha ao gravar PCPulse.exe (feche se estiver aberto): {e}"))?;

    let uninst = dir.join("uninstall.bat");
    let uninst_content = "\
@echo off\r\n\
title Desinstalar PC Pulse\r\n\
echo Removendo atalhos e registro...\r\n\
del /f /q \"%USERPROFILE%\\Desktop\\PC Pulse.lnk\" >nul 2>&1\r\n\
del /f /q \"%APPDATA%\\Microsoft\\Windows\\Start Menu\\Programs\\PC Pulse.lnk\" >nul 2>&1\r\n\
reg delete \"HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\PCPulse\" /f >nul 2>&1\r\n\
echo Removendo arquivos...\r\n\
start /b \"\" cmd /c \"timeout /t 1 >nul & rmdir /s /q \"%LOCALAPPDATA%\\PCPulse\"\"\r\n\
echo PC Pulse desinstalado com sucesso!\r\n\
timeout /t 2 >nul\r\n\
exit /b 0\r\n";
    fs::write(&uninst, uninst_content).map_err(|e| format!("Falha ao criar desinstalador: {e}"))?;

    let size_kb = (APP_BYTES.len() / 1024).max(1);
    let exe_esc = exe.to_string_lossy().replace('\'', "''");
    let dir_esc = dir.to_string_lossy().replace('\'', "''");
    let uninst_esc = uninst.to_string_lossy().replace('\'', "''");
    let do_desk = if create_desktop { "$true" } else { "$false" };
    let do_start = if create_start { "$true" } else { "$false" };

    let ps = format!(
        r#"
$w = New-Object -ComObject WScript.Shell
$targets = @()
if ({do_desk}) {{ $targets += [Environment]::GetFolderPath('Desktop') }}
if ({do_start}) {{ $targets += [Environment]::GetFolderPath('Programs') }}
foreach ($target in $targets) {{
    if ($target) {{
        $lnkPath = Join-Path $target 'PC Pulse.lnk'
        $lnk = $w.CreateShortcut($lnkPath)
        $lnk.TargetPath = '{exe_esc}'
        $lnk.WorkingDirectory = '{dir_esc}'
        $lnk.IconLocation = '{exe_esc},0'
        $lnk.Description = 'PC Pulse - Analisador e Otimizador Gaming'
        $lnk.Save()
    }}
}}
$reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\PCPulse'
New-Item -Path $reg -Force | Out-Null
Set-ItemProperty $reg DisplayName 'PC Pulse'
Set-ItemProperty $reg DisplayVersion '{APP_VERSION}'
Set-ItemProperty $reg Publisher 'PC Pulse Community'
Set-ItemProperty $reg InstallLocation '{dir_esc}'
Set-ItemProperty $reg DisplayIcon '{exe_esc},0'
Set-ItemProperty $reg UninstallString 'cmd /c "{uninst_esc}"'
Set-ItemProperty $reg EstimatedSize -Value {size_kb} -Type DWord
Set-ItemProperty $reg NoModify -Value 1 -Type DWord
Set-ItemProperty $reg NoRepair -Value 1 -Type DWord
"#
    );
    run_ps_hidden(&ps)?;
    let mut parts = Vec::new();
    if create_desktop {
        parts.push("Área de Trabalho");
    }
    if create_start {
        parts.push("Menu Iniciar");
    }
    if parts.is_empty() {
        Ok("Instalado com sucesso!".into())
    } else {
        Ok(format!("Instalado com sucesso! Atalho criado em: {}.", parts.join(" e ")))
    }
}

fn do_uninstall() -> Result<(), String> {
    let ps = r#"
Remove-Item "$env:USERPROFILE\Desktop\PC Pulse.lnk" -Force -ErrorAction SilentlyContinue
Remove-Item "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\PC Pulse.lnk" -Force -ErrorAction SilentlyContinue
Remove-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\PCPulse' -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item "$env:LOCALAPPDATA\PCPulse" -Recurse -Force -ErrorAction SilentlyContinue
"#;
    run_ps_hidden(ps)
}

fn installer_html(already: bool, size_mb: String) -> String {
    let installed_flag = if already { "true" } else { "false" };
    format!(
        r#"<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="UTF-8">
<meta name="color-scheme" content="light dark">
<title>PC Pulse v{APP_VERSION} — Instalador</title>
<style>
:root {{
  color-scheme: light dark;
  --bg: light-dark(#f4f5f7, #0f1115);
  --card: light-dark(#ffffff, #161920);
  --border: light-dark(#e2e6ed, #272c38);
  --border-strong: light-dark(#cbd2df, #373f51);
  --text: light-dark(#111827, #eceff4);
  --muted: light-dark(#5b6475, #949eb0);
  --accent: light-dark(#1d4ed8, #60a5fa);
  --accent-fg: light-dark(#ffffff, #0b1220);
  --ok: light-dark(#15803d, #34d399);
  --err: light-dark(#be123c, #fb7185);
  --err-soft: light-dark(#ffe4e6, rgba(251, 113, 133, 0.14));
}}
* {{ box-sizing: border-box; }}
body {{
  margin: 0; padding: 24px;
  background: var(--bg);
  color: var(--text);
  font-family: "Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif;
  display: flex; flex-direction: column; justify-content: space-between;
  height: 100vh;
}}
.top {{ display: flex; align-items: center; gap: 14px; }}
.logo {{
  width: 44px; height: 44px; border-radius: 10px;
  background: var(--accent);
  display: grid; place-items: center; flex-shrink: 0;
}}
.logo svg {{ width: 24px; height: 24px; stroke: var(--accent-fg); stroke-width: 2.5; fill: none; }}
h1 {{ margin: 0; font-size: 20px; font-weight: 700; letter-spacing: -0.02em; }}
.sub {{ font-size: 12.5px; color: var(--muted); margin-top: 2px; }}
.card {{
  background: var(--card); border: 1px solid var(--border); border-radius: 10px;
  padding: 15px 17px; font-size: 13px; line-height: 1.55;
}}
.card ul {{ margin: 8px 0 0; padding-left: 18px; color: var(--muted); }}
.card li {{ margin: 3px 0; }}
.card code {{
  background: light-dark(#eef1f5, #1d212b);
  padding: 1px 5px; border-radius: 4px; font-size: 12px;
}}
.status {{ font-size: 12.5px; font-weight: 600; min-height: 20px; color: var(--accent); }}
.status.ok {{ color: var(--ok); }}
.status.err {{ color: var(--err); }}
.btns {{ display: flex; justify-content: flex-end; gap: 8px; flex-wrap: wrap; }}
button {{
  font: inherit; font-weight: 600; padding: 8px 15px; border-radius: 8px;
  border: 1px solid var(--border-strong); background: var(--card); color: var(--text); cursor: pointer;
}}
button:hover:not(:disabled) {{ border-color: var(--accent); }}
button:disabled {{ opacity: .55; cursor: not-allowed; }}
button.primary {{ background: var(--accent); color: var(--accent-fg); border-color: transparent; }}
button.primary:hover:not(:disabled) {{ filter: brightness(1.06); }}
button.danger {{ background: var(--err-soft); border-color: var(--err); color: var(--err); }}
.hidden {{ display: none; }}
</style>
</head>
<body>
  <div class="top">
    <div class="logo"><svg viewBox="0 0 24 24"><polyline points="2 12 6 12 9 4 13 20 16 12 22 12"/></svg></div>
    <div>
      <h1>PC Pulse v{APP_VERSION}</h1>
      <div class="sub">Instalador leve · {size_mb} MB · Sem precisar de Admin</div>
    </div>
  </div>

  <div class="card">
    <strong>O que este instalador faz:</strong>
    <ul>
      <li>Instala em <code>%LOCALAPPDATA%\PCPulse</code> (não exige UAC)</li>
      <li>Registra em <em>Aplicativos Instalados</em> com ícone e desinstalação limpa</li>
    </ul>
    <div style="display:flex;flex-direction:column;gap:6px;margin-top:10px;font-size:12.5px;">
      <label style="display:inline-flex;align-items:center;gap:7px;cursor:pointer;">
        <input type="checkbox" id="chk-desk" checked>
        Criar atalho na <strong>Área de Trabalho</strong>
      </label>
      <label style="display:inline-flex;align-items:center;gap:7px;cursor:pointer;">
        <input type="checkbox" id="chk-start" checked>
        Criar atalho no <strong>Menu Iniciar</strong>
      </label>
    </div>
  </div>

  <div id="status" class="status"></div>

  <div class="btns">
    <button id="btn-uninst" class="danger hidden">Desinstalar</button>
    <button id="btn-open" class="primary hidden">Abrir PC Pulse</button>
    <button id="btn-install" class="primary">Instalar agora</button>
  </div>

<script>
const installed = {installed_flag};
const st = document.getElementById('status');
const bInst = document.getElementById('btn-install');
const bUninst = document.getElementById('btn-uninst');
const bOpen = document.getElementById('btn-open');

if (installed) {{
  bInst.textContent = 'Reinstalar / Atualizar';
  bUninst.classList.remove('hidden');
  st.textContent = 'PC Pulse já está instalado neste computador.';
}}

function post(obj) {{ window.ipc.postMessage(JSON.stringify(obj)); }}

bInst.addEventListener('click', () => {{
  bInst.disabled = true; bUninst.disabled = true;
  st.className = 'status'; st.textContent = 'Instalando arquivos e criando atalhos...';
  post({{
    cmd: 'install',
    desktop: document.getElementById('chk-desk').checked,
    start_menu: document.getElementById('chk-start').checked
  }});
}});
bUninst.addEventListener('click', () => {{
  bInst.disabled = true; bUninst.disabled = true;
  st.className = 'status'; st.textContent = 'Removendo PC Pulse...';
  post({{ cmd: 'uninstall' }});
}});
bOpen.addEventListener('click', () => post({{ cmd: 'launch' }}));

window.__onInstalled = (ok, msg) => {{
  bInst.disabled = false; bUninst.disabled = false;
  if (ok) {{
    st.className = 'status ok'; st.textContent = msg || 'Instalado com sucesso!';
    bInst.classList.add('hidden');
    bUninst.classList.remove('hidden');
    bOpen.classList.remove('hidden');
  }} else {{
    st.className = 'status err'; st.textContent = 'Erro: ' + msg;
  }}
}};
window.__onUninstalled = (ok, msg) => {{
  bInst.disabled = false; bUninst.disabled = false;
  if (ok) {{
    st.className = 'status ok'; st.textContent = 'Desinstalado com sucesso!';
    bUninst.classList.add('hidden');
    bOpen.classList.add('hidden');
    bInst.classList.remove('hidden');
    bInst.textContent = 'Instalar agora';
  }} else {{
    st.className = 'status err'; st.textContent = 'Erro: ' + msg;
  }}
}};
</script>
</body>
</html>"#
    )
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.iter().any(|a| a == "--check") {
        if !APP_BYTES.is_empty() {
            println!("SETUP_CHECK_OK embedded_bytes={}", APP_BYTES.len());
            std::process::exit(0);
        } else {
            eprintln!("SETUP_CHECK_FAIL empty payload");
            std::process::exit(1);
        }
    }

    let size_mb = format!("{:.2}", APP_BYTES.len() as f64 / (1024.0 * 1024.0));
    let html = installer_html(is_installed(), size_mb);

    let event_loop = EventLoopBuilder::<SetupEvent>::with_user_event().build();
    let proxy = event_loop.create_proxy();

    let win_icon = tao::window::Icon::from_rgba(ICON_RGBA.to_vec(), 64, 64).ok();
    let window = WindowBuilder::new()
        .with_title(format!("PC Pulse v{APP_VERSION} — Instalador"))
        .with_window_icon(win_icon)
        .with_inner_size(LogicalSize::new(520.0, 420.0))
        .with_resizable(false)
        .with_maximizable(false)
        .build(&event_loop)
        .expect("Falha ao criar janela do instalador");

    let webview = WebViewBuilder::new()
        .with_html(&html)
        .with_ipc_handler(move |req| {
            let Ok(msg) = serde_json::from_str::<SetupMsg>(req.body()) else {
                return;
            };
            let proxy = proxy.clone();
            match msg.cmd.as_str() {
                "install" => {
                    let create_desk = msg.desktop.unwrap_or(true);
                    let create_start = msg.start_menu.unwrap_or(true);
                    thread::spawn(move || {
                        let _ = proxy.send_event(SetupEvent::Installed(do_install(create_desk, create_start)));
                    });
                }
                "uninstall" => {
                    thread::spawn(move || {
                        let _ = proxy.send_event(SetupEvent::Uninstalled(do_uninstall()));
                    });
                }
                "launch" => {
                    let exe = install_dir().join("PCPulse.exe");
                    let _ = Command::new(exe).spawn();
                    std::process::exit(0);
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
            Event::UserEvent(SetupEvent::Installed(Ok(msg))) => {
                let q = serde_json::to_string(&msg).unwrap_or_else(|_| "\"Instalado!\"".into());
                let _ = webview.evaluate_script(&format!("window.__onInstalled(true, {q});"));
            }
            Event::UserEvent(SetupEvent::Installed(Err(e))) => {
                let q = serde_json::to_string(&e).unwrap_or_else(|_| "\"erro\"".into());
                let _ = webview.evaluate_script(&format!("window.__onInstalled(false, {q});"));
            }
            Event::UserEvent(SetupEvent::Uninstalled(Ok(()))) => {
                let _ = webview.evaluate_script("window.__onUninstalled(true, '');");
            }
            Event::UserEvent(SetupEvent::Uninstalled(Err(e))) => {
                let q = serde_json::to_string(&e).unwrap_or_else(|_| "\"erro\"".into());
                let _ = webview.evaluate_script(&format!("window.__onUninstalled(false, {q});"));
            }
            _ => {}
        }
    });
}
