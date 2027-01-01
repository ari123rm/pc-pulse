# PC Pulse

Analisador e otimizador leve para PC Gaming (Windows 10/11), compilado em Rust + WebView2 (**~1 MB**, zero telemetria, 100% local).

## Recursos

- **Diagnóstico completo (49+ verificações):** BIOS, XMP/EXPO, Dual Channel, Resizable BAR, GPU/driver, VBS/HVCI, MMCSS, Power Throttling, SSDs/TRIM, rede, portas UDP, DNS e ping/jitter.
- **Jogos & FPS:**
  - **VALORANT:** histórico das últimas sessões (`ShooterGame*.log`) com gráfico de FPS médio/mínimo/máximo, `% ≥ 300 FPS`, GPU ms, CPU % e configs.
  - **CS2:** resolução, modo de tela, VSync, MSAA, NVIDIA Reflex e `fps_max`.
  - **League of Legends:** modo de tela, VSync, limite de FPS, DX9 legado e partidas recentes.
  - **Minecraft (Java & Bedrock):** VSync, Max FPS, Render Distance, mods de performance (Sodium/Lithium/OptiFine) e `-Xmx`.
- **Apps & Limpeza dinâmica:** escolha exatamente quais processos **Manter**, **Rebaixar** ou **Fechar** com estimativa de RAM liberada.
- **Otimizações com reanálise automática:** ao aplicar qualquer ajuste, o app aguarda a conclusão e reanalisa o PC sozinho.
- **Tema Claro / Escuro** nativo + **Logs & Relatório de Bug** anonimizados (`<USER>`).
- **Auto-Update OTA sem backend:** verifica novas versões direto nas [GitHub Releases](https://github.com/ari123rm/pc-pulse/releases), valida header PE e SHA256, substitui o executável e reinicia automaticamente.

## Download

Baixe em [Releases](https://github.com/ari123rm/pc-pulse/releases/latest):
- **`PCPulse_Setup.exe`** — instalador leve (cria atalho no Desktop e Menu Iniciar, sem precisar de Admin).
- **`PCPulse.exe`** — versão portátil.

## Compilar localmente

```powershell
cargo build --release --locked --bin PCPulse
cargo build --release --locked --bin PCPulse_Setup
```

## Publicar nova versão (CI/CD automático)

1. Atualize a versão em `Cargo.toml`, `src/scanner.ps1`, `src/setup.rs`, `src/main.rs` e `src/ui.html`.
2. Crie a tag e envie:
   ```powershell
   git tag -a v2.4.0 -m "PC Pulse v2.4.0"
   git push origin main --tags
   ```
3. O workflow `.github/workflows/release.yml` compila `PCPulse.exe`, `PCPulse_Setup.exe`, gera `SHA256SUMS.txt` e publica a Release automaticamente — todos os apps instalados recebem o aviso na próxima abertura.
