# AGENTS.md — Regras de Desenvolvimento e Release (PC Pulse)

Este arquivo define regras **obrigatórias** para qualquer agente ou desenvolvedor trabalhando neste repositório.

## Arquitetura Modular (v3.0+)

- **`Cargo.toml`** é a **única fonte de verdade** da versão (`env!("CARGO_PKG_VERSION")` é propagado para `PCPulse`, `PCPulse_Setup`, `-AppVersion` no scanner e `__APP_VERSION__` na UI).
- **`src/core/`** — módulos Rust:
  - `logger.rs`: log rotativo em `%LOCALAPPDATA%\PCPulse\logs\pcpulse.log`, panic hook e relatórios de bug anonimizados (`<USER>`).
  - `prefs.rs`: persistência real em `%LOCALAPPDATA%\PCPulse\prefs.json` (WebView2 `with_html` usa origem opaca onde `localStorage` pode falhar).
  - `updater.rs`: OTA via redirect `HEAD /releases/latest` (sem rate limit de API), validação PE (`MZ`) e `SHA256SUMS.txt`.
  - `runner.rs`: concatena `src/scanner/*.ps1` (6 módulos), executa PowerShell em UTF-8 sem BOM, teste de rede VALORANT e limpeza `%TEMP%`.
  - `actions.rs`: gerenciador seguro de apps, elevação UAC, clipboard, exportação e URLs.
- **`src/scanner/`** — módulos PowerShell 5.1 concatenados em ordem:
  - `00_core.ps1`, `10_hardware.ps1`, `20_system_net.ps1`, `30_games_core.ps1`, `40_games_catalog.ps1`, `90_finalize.ps1`.
- **`src/ui/`** — interface modular concatenada em build-time:
  - `index.html`, `css/{theme,views,mascot}.css`, `js/{00_state,10_idol,20_overview,30_games,40_catalog,50_apps,90_app}.js`.

## Gate obrigatório antes de subir ou publicar qualquer versão nova

1. **Atualizar a versão** em `Cargo.toml` e as asserções `is_newer_version` no `run_self_test()` em `src/main.rs`.
2. **Validar localmente antes de dar push:**
   ```powershell
   cargo build --release --offline --bin PCPulse   # apenas quando mudar version no Cargo.toml
   cargo build --release --locked --bin PCPulse
   cargo build --release --locked --bin PCPulse_Setup
   ```
   - `PCPulse.exe --self-test` deve sair com `ExitCode=0`, `ps_warnings=0`, `utf8_clean=true`, `semver_ok=true`, `log_file_ok=true`, `score_breakdown_ok=true`, `specs_full_ok=true`, `physical_info_ok=true`, `game_scores_ok=true`, `supported_games_count >= 22`, `cs2_fps_removed=true`.
   - `PCPulse_Setup.exe --check` deve sair com `ExitCode=0`.
   - `node --check` em todos os arquivos `src/ui/js/*.js` deve sair com `0`.
3. **Nunca publicar tag/release antes do CI passar verde:**
   - Faça `git push origin main` e aguarde `.github/workflows/ci.yml` concluir com `conclusion: success` (`windows-latest` usa Rust stable mais recente).
   - Em seguida, acompanhe o workflow automático `.github/workflows/release.yml` (`workflow_run`) até `conclusion: success` antes de anunciar a release.

## Regras técnicas do projeto

- **NÃO apagar `Cargo.lock`** nem rodar `cargo update` sem necessidade (compatibilidade com `rustc 1.86.0` local).
- **Manter `println!("cargo:rustc-link-lib=advapi32");` em `build.rs`.**
- **Windows PowerShell 5.1 em `src/scanner/*.ps1`:**
  - Nunca usar `&&`, `||`, `??`, `?:`.
  - Nunca usar `@($list)` dentro de `[ordered]@{}` (use `$list.ToArray()`).
  - Não duplicar UTF-8 BOM ao concatenar módulos em `src/core/runner.rs`.
  - Consultas que exigem Admin (`Get-StorageReliabilityCounter`, `Win32_Tpm`) devem ficar dentro de `if ($isAdmin)`.
- **Ícones nativos:** `src/assets/pcpulse.ico` + `src/assets/icon_64.rgba` + `src/app.rc` via `build.rs` e `with_window_icon(...)`.
- **Segurança OTA:** `apply_update` aceita downloads somente de `https://github.com/ari123rm/pc-pulse/releases/download/`.
