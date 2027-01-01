# PC Pulse

Analisador e otimizador leve para PC Gaming (Windows 10/11), compilado em Rust + WebView2 (**~1 MB**, zero telemetria, 100% local).

## Recursos

- **Diagnóstico focado em Software & BIOS (55+ verificações):** BIOS, XMP/EXPO, Resizable BAR, idade do driver de vídeo, HAGS, Otimização de Jogos em Janela, VBS/HVCI, MMCSS, Power Throttling, Modo de Jogo, Inicialização Rápida, Startup Bloat, Antivírus de terceiros, `%TEMP%`, overlays/RGB, SSDs/TRIM, rede, portas UDP e DNS. Itens físicos (monitor, 1 pente de RAM, Wi-Fi) aparecem como `Info` e não tiram pontos.
- **Nota 100% transparente:** painel mostrando a fórmula, pontuação por categoria, onde você acertou (`+5/+3 pts`) e exatamente onde perdeu pontos (`-X,X pts`).
- **Aba `Meu PC` (inventário completo):** CPU (socket, caches L2/L3), placa-mãe/BIOS/TPM, RAM pente por pente (slot, marca, MHz, Part Number), GPUs, monitores, discos físicos/volumes, rede e áudio.
- **Jogos & Rede:**
  - **Teste de Rede VALORANT / Riot:** mede ping, mín/máx, jitter e perda de pacotes em tempo real (10 pacotes) para Riot Edge BR (`glz-br-1.na.a.pvp.net`), AWS São Paulo, Riot Direct BR, NA East e EU.
  - **VALORANT:** histórico das últimas sessões (`ShooterGame*.log`) com gráfico de FPS médio/mínimo/máximo, `% ≥ 300 FPS`, GPU ms, CPU % e configs.
  - **CS2**, **League of Legends** e **Minecraft (Java & Bedrock)** com dicas práticas.
- **Ícone nativo** na barra de tarefas, Explorer e atalho opcional na **Área de Trabalho** no instalador.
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
