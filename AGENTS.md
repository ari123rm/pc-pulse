# AGENTS.md — Regras de Desenvolvimento e Release (PC Pulse)

Este arquivo define regras **obrigatórias** para qualquer agente ou desenvolvedor trabalhando neste repositório.

## Gate obrigatório antes de subir ou publicar qualquer versão nova

1. **Sincronizar a versão** em todos os 5 lugares antes de compilar:
   - `Cargo.toml` (`version`)
   - `src/scanner.ps1` (`version`)
   - `src/main.rs` (`APP_VERSION` e asserções de `is_newer_version` no `--self-test`)
   - `src/ui.html` (`<title>`, badge `.ver`, rodapé, `buildTextReport`, `buildBugHeader`)
   - `src/setup.rs` (`DisplayVersion`, `<title>`, `<h1>`)

2. **Validar localmente antes de dar push:**
   ```powershell
   cargo build --release --locked --bin PCPulse
   cargo build --release --locked --bin PCPulse_Setup
   ```
   - Executar `PCPulse.exe --self-test` (via `Start-Process -Wait -PassThru -RedirectStandardOutput ...`) e exigir:
     - `ExitCode=0`
     - `utf8_clean=true`
     - `semver_ok=true`
     - `log_file_ok=true`
     - `score_breakdown_ok=true`
     - `specs_full_ok=true`
     - `physical_info_ok=true`
   - Executar `PCPulse_Setup.exe --check` e exigir `ExitCode=0`.

3. **Nunca criar/subir tag `v*` nem publicar Release antes do CI passar verde:**
   - Primeiro faça `git push origin main` e **aguarde o workflow `.github/workflows/ci.yml` concluir com `conclusion: success`** no GitHub Actions (`windows-latest`).
   - Lembrete: o runner `windows-latest` usa Rust **stable mais recente**, diferente da toolchain local (`rustc 1.86.0`) — um build local verde **não substitui** a validação do CI!

4. **Só após `ci.yml` verde:**
   - Crie e envie a tag `vX.Y.Z` (`git tag -a vX.Y.Z -m "..." && git push origin vX.Y.Z`).
   - **Acompanhe o workflow `.github/workflows/release.yml` até `conclusion: success`** antes de anunciar a nova versão ao usuário ou aos amigos.

## Regras técnicas do projeto

- **NÃO apagar `Cargo.lock`** nem rodar `cargo update` sem necessidade (dependências travadas para compatibilidade com `rustc 1.86.0` local).
- **Manter `println!("cargo:rustc-link-lib=advapi32");` em `build.rs`:** obrigatório no Rust 1.87+ para linkar `webview2-com-sys` (`wry 0.50`) sem erro `LNK2019` (`EventRegister`, `RegOpenKeyExW`, etc.).
- **Windows PowerShell 5.1 em `src/scanner.ps1`:**
  - Nunca usar `&&`, `||`, `??`, `?:`.
  - Nunca usar `@($list)` dentro de literais `[ordered]@{}` (causa `ArgumentException` em PS 5.1); use `$list.ToArray()`.
  - Sempre gravar saída JSON via `-OutFile` em UTF-8 sem BOM (`[System.Text.UTF8Encoding]::new($false)`).
  - Não duplicar UTF-8 BOM ao gravar o script temporário em `src/main.rs` (`trim_start_matches('\u{FEFF}')`).
- **Ícones nativos:** `src/assets/pcpulse.ico` + `src/assets/icon_64.rgba` + `src/app.rc` são embutidos tanto via `build.rs` (`rc.exe`) quanto via `with_window_icon(...)` em `PCPulse` e `PCPulse_Setup`.
- **Segurança OTA:** `apply_update` aceita downloads **somente** de `https://github.com/ari123rm/pc-pulse/releases/download/`, valida tamanho mínimo (> 200 KB), header PE (`MZ`) e `SHA256SUMS.txt`.
