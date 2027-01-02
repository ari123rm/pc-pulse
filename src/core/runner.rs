use std::env;
use std::fs;
use std::os::windows::process::CommandExt;
use std::process::{Command, ExitStatus};
use std::time::Instant;

use crate::core::logger::{log_line, truncate_chars};
use crate::APP_VERSION;

pub const CREATE_NO_WINDOW: u32 = 0x08000000;

const SCANNER_00: &str = include_str!("../scanner/00_core.ps1");
const SCANNER_10: &str = include_str!("../scanner/10_hardware.ps1");
const SCANNER_20: &str = include_str!("../scanner/20_system_net.ps1");
const SCANNER_30: &str = include_str!("../scanner/30_games_core.ps1");
const SCANNER_40: &str = include_str!("../scanner/40_games_catalog.ps1");
const SCANNER_90: &str = include_str!("../scanner/90_finalize.ps1");

pub fn run_ps_script_status(tag: &str, script: &str) -> std::io::Result<ExitStatus> {
    let pid = std::process::id();
    let tmp_ps1 = env::temp_dir().join(format!("pcpulse_{tag}_{pid}.ps1"));
    let mut bytes = Vec::with_capacity(3 + script.len());
    bytes.extend_from_slice(&[0xEF, 0xBB, 0xBF]);
    bytes.extend_from_slice(script.as_bytes());
    fs::write(&tmp_ps1, bytes)?;
    let res = Command::new("powershell")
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
    res
}

pub fn build_scanner_script() -> String {
    let parts = [
        SCANNER_00,
        SCANNER_10,
        SCANNER_20,
        SCANNER_30,
        SCANNER_40,
        SCANNER_90,
    ];
    let mut out = String::with_capacity(
        parts.iter().map(|p| p.len() + 2).sum(),
    );
    for p in parts {
        out.push_str(p.trim_start_matches('\u{FEFF}'));
        out.push_str("\r\n");
    }
    out
}

pub fn run_scanner() -> Result<String, String> {
    let started = Instant::now();
    log_line("INFO", "SCANNER", "Iniciando análise do sistema...");
    let pid = std::process::id();
    let tmp_ps1 = env::temp_dir().join(format!("pcpulse_scan_{pid}.ps1"));
    let tmp_out = env::temp_dir().join(format!("pcpulse_out_{pid}.json"));
    let ps1_text = build_scanner_script();
    let mut bytes = Vec::with_capacity(3 + ps1_text.len());
    bytes.extend_from_slice(&[0xEF, 0xBB, 0xBF]);
    bytes.extend_from_slice(ps1_text.as_bytes());
    if let Err(e) = fs::write(&tmp_ps1, bytes) {
        let msg = format!("Falha ao gravar scanner temporário: {e}");
        log_line("ERROR", "SCANNER", &msg);
        return Err(msg);
    }
    let _ = fs::remove_file(&tmp_out);

    let output = Command::new("powershell")
        .args([
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            &tmp_ps1.to_string_lossy(),
            "-OutFile",
            &tmp_out.to_string_lossy(),
            "-AppVersion",
            APP_VERSION,
        ])
        .creation_flags(CREATE_NO_WINDOW)
        .output();
    let _ = fs::remove_file(&tmp_ps1);

    let output = output.map_err(|e| {
        let _ = fs::remove_file(&tmp_out);
        let msg = format!("Falha ao iniciar PowerShell: {e}");
        log_line("ERROR", "SCANNER", &msg);
        msg
    })?;

    let stderr_str = String::from_utf8_lossy(&output.stderr).trim().to_string();
    if !stderr_str.is_empty() {
        log_line("WARN", "SCANNER_STDERR", &truncate_chars(&stderr_str, 1500));
    }

    if !output.status.success() {
        let _ = fs::remove_file(&tmp_out);
        let msg = format!(
            "PowerShell retornou erro (code={:?}): {}",
            output.status.code(),
            truncate_chars(&stderr_str, 800)
        );
        log_line("ERROR", "SCANNER", &msg);
        return Err(msg);
    }

    let raw = fs::read_to_string(&tmp_out).map_err(|e| {
        let msg = format!("Falha ao ler saída UTF-8 do scanner: {e}");
        log_line("ERROR", "SCANNER", &msg);
        msg
    })?;
    let _ = fs::remove_file(&tmp_out);

    let trimmed = raw.trim().trim_start_matches('\u{FEFF}');
    let json_start = trimmed.find('{').ok_or_else(|| {
        let msg = "Saída inválida do scanner (JSON não encontrado)".to_string();
        log_line("ERROR", "SCANNER", &msg);
        msg
    })?;
    let json_str = trimmed[json_start..].trim().to_string();
    let parsed: serde_json::Value = serde_json::from_str(&json_str).map_err(|e| {
        let msg = format!("JSON inválido: {e}");
        log_line("ERROR", "SCANNER", &msg);
        msg
    })?;

    let elapsed = started.elapsed().as_millis();
    let ps_warns = parsed["meta"]["warnings"].as_array().cloned().unwrap_or_default();
    log_line(
        "INFO",
        "SCANNER",
        &format!(
            "Análise OK em {elapsed} ms (ps_ms={}, bytes={}, ps_ver={}, score={}, grade={}, games={}, ps_warnings={})",
            parsed["meta"]["durationMs"],
            json_str.len(),
            parsed["meta"]["psVersion"],
            parsed["score"],
            parsed["grade"],
            parsed["supportedGames"].as_array().map(|a| a.len()).unwrap_or(0),
            ps_warns.len()
        ),
    );
    for w in ps_warns {
        if let Some(ws) = w.as_str() {
            log_line("WARN", "PS1", ws);
        }
    }
    crate::core::logger::log_scan_report(&parsed);
    Ok(json_str)
}

pub fn run_valorant_net_test() -> Result<String, String> {
    let started = Instant::now();
    log_line("INFO", "VALNET", "Iniciando teste completo de rede VALORANT (10 pacotes)...");
    let pid = std::process::id();
    let tmp_out = env::temp_dir().join(format!("pcpulse_valnet_{pid}.json"));
    let _ = fs::remove_file(&tmp_out);
    let out_esc = tmp_out.to_string_lossy().replace('\'', "''");
    let ps = format!(
        r#"
$ErrorActionPreference = 'SilentlyContinue'
function Measure-ValHost([string]$targetHost, [string]$label, [string]$region, [int]$count) {{
    $times = New-Object System.Collections.Generic.List[double]
    $lost = 0
    $method = 'ICMP'
    $pingObj = New-Object System.Net.NetworkInformation.Ping
    for ($i = 0; $i -lt $count; $i++) {{
        try {{
            $reply = $pingObj.Send($targetHost, 1200)
            if ($reply -and $reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {{
                [void]$times.Add([double]$reply.RoundtripTime)
            }} else {{ $lost++ }}
        }} catch {{ $lost++ }}
    }}
    $pingObj.Dispose()
    if ($times.Count -eq 0 -and $targetHost -match '[a-zA-Z]') {{
        $method = 'TCP'
        $lost = 0
        for ($i = 0; $i -lt $count; $i++) {{
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            try {{
                $tc = New-Object System.Net.Sockets.TcpClient
                $ar = $tc.BeginConnect($targetHost, 443, $null, $null)
                if ($ar.AsyncWaitHandle.WaitOne(1200, $false) -and $tc.Connected) {{
                    $sw.Stop()
                    [void]$times.Add([double]$sw.ElapsedMilliseconds)
                }} else {{ $lost++ }}
                $tc.Close()
            }} catch {{ $lost++ }}
        }}
    }}
    if ($times.Count -gt 0) {{
        $avg = [math]::Round(($times | Measure-Object -Average).Average, 1)
        $min = [math]::Round(($times | Measure-Object -Minimum).Minimum, 1)
        $max = [math]::Round(($times | Measure-Object -Maximum).Maximum, 1)
        $jit = [math]::Round($max - $min, 1)
        $lossPct = [int][math]::Round(($lost / $count) * 100, 0)
        $q = if ($lossPct -eq 0 -and $avg -le 35 -and $jit -le 10) {{ 'excelente' }} elseif ($lossPct -le 10 -and $avg -le 75 -and $jit -le 20) {{ 'bom' }} else {{ 'instavel' }}
        return [ordered]@{{ name=$label; host=$targetHost; region=$region; avgMs=$avg; minMs=$min; maxMs=$max; jitterMs=$jit; lossPct=$lossPct; sent=$count; quality=$q; method=$method }}
    }}
    return [ordered]@{{ name=$label; host=$targetHost; region=$region; avgMs=-1; minMs=-1; maxMs=-1; jitterMs=-1; lossPct=100; sent=$count; quality='offline'; method=$method }}
}}
$gw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Where-Object {{ $_.NextHop -ne '0.0.0.0' }} | Select-Object -First 1).NextHop
$list = New-Object System.Collections.Generic.List[object]
$targets = @()
if ($gw) {{ $targets += @{{ Label="Roteador ($gw)"; Host=$gw; Region='Rede Local' }} }}
$targets += @{{ Label='Cloudflare (1.1.1.1)'; Host='1.1.1.1'; Region='DNS' }}
$targets += @{{ Label='VALORANT BR — Riot Edge'; Host='glz-br-1.na.a.pvp.net'; Region='Brasil (Riot)' }}
$targets += @{{ Label='VALORANT BR — AWS São Paulo'; Host='dynamodb.sa-east-1.amazonaws.com'; Region='São Paulo' }}
$targets += @{{ Label='Riot Direct BR'; Host='br.api.riotgames.com'; Region='Brasil (API)' }}
$targets += @{{ Label='VALORANT NA East'; Host='dynamodb.us-east-1.amazonaws.com'; Region='Virginia' }}
$targets += @{{ Label='VALORANT EU Central'; Host='dynamodb.eu-central-1.amazonaws.com'; Region='Frankfurt' }}
foreach ($t in $targets) {{
    [void]$list.Add((Measure-ValHost $t.Host $t.Label $t.Region 10))
}}
$json = $list.ToArray() | ConvertTo-Json -Depth 4 -Compress
[System.IO.File]::WriteAllText('{out_esc}', $json, [System.Text.UTF8Encoding]::new($false))
"#
    );
    let status = run_ps_script_status("valnet", &ps)
        .map_err(|e| format!("Falha ao executar teste de rede: {e}"))?;
    if !status.success() {
        let _ = fs::remove_file(&tmp_out);
        return Err("Teste de rede VALORANT falhou.".into());
    }
    let raw = fs::read_to_string(&tmp_out).map_err(|e| format!("Falha ao ler resultado de rede: {e}"))?;
    let _ = fs::remove_file(&tmp_out);
    log_line("INFO", "VALNET", &format!("Teste completo OK em {} ms", started.elapsed().as_millis()));
    Ok(raw.trim().trim_start_matches('\u{FEFF}').to_string())
}

pub fn run_clean_temp() -> String {
    log_line("INFO", "TEMP", "Limpando arquivos temporários (%TEMP%)...");
    let temp = env::temp_dir();
    let mut removed_files = 0u64;
    let mut freed_bytes = 0u64;
    if let Ok(entries) = fs::read_dir(&temp) {
        for entry in entries.flatten() {
            let path = entry.path();
            let name = path.file_name().unwrap_or_default().to_string_lossy().to_lowercase();
            if name.starts_with("pcpulse") || name.starts_with("pc_pulse") {
                continue;
            }
            if path.is_file() {
                if let Ok(meta) = fs::metadata(&path) {
                    let sz = meta.len();
                    if fs::remove_file(&path).is_ok() {
                        removed_files += 1;
                        freed_bytes += sz;
                    }
                }
            }
        }
    }
    let freed_mb = freed_bytes as f64 / (1024.0 * 1024.0);
    let msg = format!("Limpeza concluída: {removed_files} arquivo(s) removido(s) ({freed_mb:.1} MB liberados).");
    log_line("INFO", "TEMP", &msg);
    msg
}
