use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::Command;

fn find_rc_exe() -> Option<PathBuf> {
    if let Ok(output) = Command::new("where").arg("rc.exe").output() {
        if output.status.success() {
            let line = String::from_utf8_lossy(&output.stdout)
                .lines()
                .next()
                .unwrap_or("")
                .trim()
                .to_string();
            if !line.is_empty() {
                return Some(PathBuf::from(line));
            }
        }
    }

    let kits_bin = PathBuf::from(r"C:\Program Files (x86)\Windows Kits\10\bin");
    if kits_bin.is_dir() {
        let mut versions: Vec<PathBuf> = fs::read_dir(kits_bin)
            .ok()?
            .filter_map(|e| e.ok())
            .map(|e| e.path().join("x64").join("rc.exe"))
            .filter(|p| p.is_file())
            .collect();
        versions.sort();
        return versions.pop();
    }
    None
}

fn rc_escape_path(p: &PathBuf) -> String {
    p.to_string_lossy().replace('\\', "\\\\")
}

fn make_rc(
    ico_esc: &str,
    manifest_esc: &str,
    ver_csv: &str,
    ver_str: &str,
    file_desc: &str,
    internal_name: &str,
    original_filename: &str,
) -> String {
    format!(
        r#"1 ICON "{ico_esc}"
1 24 "{manifest_esc}"

1 VERSIONINFO
FILEVERSION {ver_csv}
PRODUCTVERSION {ver_csv}
FILEFLAGSMASK 0x3fL
FILEFLAGS 0x0L
FILEOS 0x40004L
FILETYPE 0x1L
FILESUBTYPE 0x0L
BEGIN
    BLOCK "StringFileInfo"
    BEGIN
        BLOCK "040904b0"
        BEGIN
            VALUE "CompanyName", "PC Pulse Open Source"
            VALUE "FileDescription", "{file_desc}"
            VALUE "FileVersion", "{ver_str}"
            VALUE "InternalName", "{internal_name}"
            VALUE "LegalCopyright", "MIT License - github.com/ari123rm/pc-pulse"
            VALUE "OriginalFilename", "{original_filename}"
            VALUE "ProductName", "PC Pulse"
            VALUE "ProductVersion", "{ver_str}"
        END
    END
    BLOCK "VarFileInfo"
    BEGIN
        VALUE "Translation", 0x409, 1200
    END
END
"#
    )
}

fn main() {
    println!("cargo:rerun-if-changed=src/app.rc");
    println!("cargo:rerun-if-changed=src/app.manifest");
    println!("cargo:rerun-if-changed=src/assets/pcpulse.ico");
    println!("cargo:rerun-if-changed=Cargo.toml");

    if env::var("CARGO_CFG_TARGET_OS").unwrap_or_default() != "windows" {
        return;
    }

    // Rust 1.87+ stopped implicitly linking advapi32.lib; webview2-com-sys (wry 0.50) needs it.
    println!("cargo:rustc-link-lib=advapi32");

    let Some(rc_exe) = find_rc_exe() else {
        println!("cargo:warning=rc.exe not found; executable resources skipped");
        return;
    };

    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").expect("CARGO_MANIFEST_DIR missing"));
    let out_dir = PathBuf::from(env::var("OUT_DIR").expect("OUT_DIR missing"));
    let pkg_ver = env::var("CARGO_PKG_VERSION").unwrap_or_else(|_| "0.0.0".into());
    let mut parts = pkg_ver.split('.').map(|s| s.parse::<u32>().unwrap_or(0));
    let major = parts.next().unwrap_or(0);
    let minor = parts.next().unwrap_or(0);
    let patch = parts.next().unwrap_or(0);
    let ver_csv = format!("{major},{minor},{patch},0");
    let ver_str = format!("{major}.{minor}.{patch}.0");

    let ico_esc = rc_escape_path(&manifest_dir.join("src").join("assets").join("pcpulse.ico"));
    let manifest_esc = rc_escape_path(&manifest_dir.join("src").join("app.manifest"));

    let targets = [
        (
            "PCPulse",
            "pcpulse",
            "PC Pulse - Gaming Diagnostics and Optimizer",
            "PCPulse",
            "PCPulse.exe",
        ),
        (
            "PCPulse_Setup",
            "pcpulse_setup",
            "PC Pulse Setup Installer",
            "PCPulse_Setup",
            "PCPulse_Setup.exe",
        ),
    ];

    for (bin_name, stem, desc, internal, orig) in targets {
        let rc_path = out_dir.join(format!("{stem}.rc"));
        let res_path = out_dir.join(format!("{stem}.res"));
        let rc_content = make_rc(&ico_esc, &manifest_esc, &ver_csv, &ver_str, desc, internal, orig);
        fs::write(&rc_path, rc_content.as_bytes()).expect("failed to write generated .rc");

        let status = Command::new(&rc_exe)
            .args(["/nologo", "/fo"])
            .arg(&res_path)
            .arg(&rc_path)
            .status()
            .expect("failed to execute rc.exe");
        if !status.success() {
            panic!("rc.exe failed for {bin_name} with status {status}");
        }
        println!("cargo:rustc-link-arg-bin={bin_name}={}", res_path.display());
    }
}
