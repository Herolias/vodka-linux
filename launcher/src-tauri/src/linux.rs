//! Linux: `vodka.exe` is a Windows program, so the launcher runs it inside
//! Proton through `linux/run.sh --exec` (the same script, Proton choice,
//! prefix and NVIDIA settings as a launch from a terminal). The launcher's
//! folders are the scripts' own (`docs/linux.md`): data in
//! `~/.local/share/vodka`, caches in `~/.cache/vodka`, runtimes in
//! `~/.local/share/vodka/runtimes`, each movable by the same variables.

use std::{
    ffi::{OsStr, OsString},
    os::unix::ffi::{OsStrExt, OsStringExt},
    path::{Path, PathBuf},
    process::{Command, Stdio},
};

use anyhow::{Context, Result};

fn env_dir(key: &str) -> Option<PathBuf> {
    std::env::var_os(key).filter(|v| !v.is_empty()).map(PathBuf::from)
}

fn home() -> PathBuf {
    env_dir("HOME").unwrap_or_else(|| PathBuf::from("/"))
}

/// `~/.local/share/vodka` (`LARP_LINUX_DATA`, `LARP_HOME`, `XDG_DATA_HOME`).
pub fn data_home() -> PathBuf {
    env_dir("LARP_LINUX_DATA")
        .or_else(|| env_dir("LARP_HOME"))
        .unwrap_or_else(|| env_dir("XDG_DATA_HOME").unwrap_or_else(|| home().join(".local/share")).join("vodka"))
}

/// `~/.cache/vodka` (`LARP_LINUX_CACHE`, `LARP_HOME/cache`, `XDG_CACHE_HOME`).
pub fn cache_home() -> PathBuf {
    env_dir("LARP_LINUX_CACHE")
        .or_else(|| env_dir("LARP_HOME").map(|home| home.join("cache")))
        .unwrap_or_else(|| env_dir("XDG_CACHE_HOME").unwrap_or_else(|| home().join(".cache")).join("vodka"))
}

/// Where the runtimes (DLSS, Streamline, FSR, …) are installed and looked
/// for: `linux/get-runtimes.sh`'s folder (`LARP_LINUX_RUNTIMES`).
pub fn runtimes_dir() -> PathBuf {
    env_dir("LARP_LINUX_RUNTIMES").unwrap_or_else(|| data_home().join("runtimes"))
}

/// `path` as Wine sees it: `Z:` and the path with backslashes.
pub fn wine_path(path: &Path) -> OsString {
    let mut out = b"Z:".to_vec();
    out.extend(path.as_os_str().as_bytes().iter().map(|&b| if b == b'/' { b'\\' } else { b }));
    OsString::from_vec(out)
}

/// A value for vodka.exe: an absolute Unix path becomes its Wine path, any
/// other value is passed as it is.
fn for_wine(value: &OsStr) -> OsString {
    if value.as_bytes().first() == Some(&b'/') {
        wine_path(Path::new(value))
    } else {
        value.to_owned()
    }
}

/// `linux/run.sh` for `exe`: beside it in a release package (`vodka.exe`
/// at the package's root), or at the checkout's root for a build
/// (`target/x86_64-pc-windows-msvc/<profile>/vodka.exe`).
pub fn run_script(exe: &Path) -> Option<PathBuf> {
    exe.ancestors()
        .skip(1)
        .take(5)
        .map(|dir| dir.join("linux").join("run.sh"))
        .find(|script| script.is_file())
}

/// `vodka` (a command for `vodka.exe`, its arguments and environment as on
/// Windows, paths in Unix form) as the command that runs it in Proton.
/// Output comes on standard output (the script follows `play.log`).
///
/// `managed` names the variables the launcher decides about: those it did
/// not set stay unset in the game (`LARP_LINUX_UNSET`), whatever defaults
/// `run.sh` or `linux.env` would give them.
pub fn through_proton<'a>(vodka: &Command, managed: impl IntoIterator<Item = &'a str>) -> Result<Command> {
    let exe = Path::new(vodka.get_program());
    let script = run_script(exe).with_context(|| {
        format!(
            "linux/run.sh was not found beside {} or above it. Keep the linux/ folder of the VODKA package (or checkout) beside vodka.exe.",
            exe.display()
        )
    })?;
    let mut command = Command::new("bash");
    command.arg(&script).arg("--exec").arg("--exe").arg(exe);
    let mut exposed: Vec<PathBuf> = Vec::new();
    let mut expose = |value: &OsStr| {
        if value.as_bytes().first() == Some(&b'/') {
            let path = Path::new(value);
            // A file (or what will be one: it has an extension) is given by its folder.
            let file = path.is_file() || (!path.is_dir() && path.extension().is_some());
            let dir = if file { path.parent().unwrap_or(path) } else { path };
            if !exposed.iter().any(|known| known == dir) {
                exposed.push(dir.to_owned());
            }
        }
    };
    for (key, value) in vodka.get_envs() {
        match value {
            Some(value) => {
                expose(value);
                command.env(key, for_wine(value));
            }
            None => {
                command.env_remove(key);
            }
        }
    }
    let args: Vec<OsString> = vodka
        .get_args()
        .map(|arg| {
            expose(arg);
            for_wine(arg)
        })
        .collect();
    // Steam's container sees the home folder by itself; a game or cache
    // elsewhere (another drive under /mnt) is given to it by name.
    for dir in exposed.iter().filter(|dir| !dir.starts_with(home())) {
        command.arg("--expose").arg(dir);
    }
    let set: Vec<&OsStr> = vodka.get_envs().filter(|(_, v)| v.is_some()).map(|(k, _)| k).collect();
    let unset: Vec<&str> = managed.into_iter().filter(|key| !set.contains(&OsStr::new(key))).collect();
    command.env("LARP_LINUX_UNSET", unset.join(" "));
    command.arg("--").args(args);
    if let Some(dir) = vodka.get_current_dir() {
        command.current_dir(dir);
    }
    command.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped());
    Ok(command)
}

/// Asks `linux/run.sh` (process `pid`) to end the game: it ends vodka.exe
/// inside Proton, waits for Proton and exits.
pub fn ask_to_stop(pid: u32) -> bool {
    Command::new("kill")
        .arg("-TERM")
        .arg(pid.to_string())
        .status()
        .is_ok_and(|status| status.success())
}

/// Kills (SIGKILL) the processes of `exe` running in Proton: those whose
/// command line starts with its Wine path, as `linux/run.sh` finds them.
pub fn kill_vodka(exe: &Path) {
    let wine = wine_path(exe);
    for entry in std::fs::read_dir("/proc").into_iter().flatten().flatten() {
        let Ok(pid) = entry.file_name().to_string_lossy().parse::<u32>() else { continue };
        let Ok(cmdline) = std::fs::read(entry.path().join("cmdline")) else { continue };
        if cmdline.split(|&b| b == 0).next() == Some(wine.as_bytes()) {
            let _ = Command::new("kill").arg("-KILL").arg(pid.to_string()).status();
        }
    }
}

/// Opens `target` (a folder or a link) with the desktop's default program.
pub fn open(target: &OsStr) -> Result<()> {
    Command::new("xdg-open")
        .arg(target)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .context("Starting xdg-open")?;
    Ok(())
}

/// The graphics card the game runs on, as the Linux driver tells it.
#[derive(Debug, Default, Clone)]
pub struct Gpu {
    pub name: String,
    /// PCI vendor: 0x10de NVIDIA, 0x1002 AMD, 0x8086 Intel.
    pub vendor: u32,
    pub vram_bytes: u64,
    /// NVIDIA's driver version (e.g. 620.85), from `nvidia-smi`.
    pub nvidia_driver: Option<(u32, u32)>,
    /// Graphics cards of those three vendors (more than one: a laptop or a
    /// desktop with an iGPU on).
    pub adapters: usize,
}

fn read_trimmed(path: impl AsRef<Path>) -> Option<String> {
    std::fs::read_to_string(path).ok().map(|text| text.trim().to_owned())
}

/// The card: NVIDIA's through `nvidia-smi`, else the first card of a known
/// vendor in `/sys/class/drm`.
pub fn gpu() -> Option<Gpu> {
    let mut vendors = Vec::new();
    let mut amd_vram = 0u64;
    if let Ok(entries) = std::fs::read_dir("/sys/class/drm") {
        let mut cards: Vec<PathBuf> = entries
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.file_name().and_then(OsStr::to_str).is_some_and(|n| n.starts_with("card") && !n.contains('-')))
            .collect();
        cards.sort();
        for card in cards {
            let Some(vendor) = read_trimmed(card.join("device/vendor"))
                .and_then(|v| u32::from_str_radix(v.trim_start_matches("0x"), 16).ok())
            else {
                continue;
            };
            if matches!(vendor, 0x10de | 0x1002 | 0x8086) {
                vendors.push(vendor);
                if vendor == 0x1002 {
                    amd_vram = amd_vram.max(
                        read_trimmed(card.join("device/mem_info_vram_total")).and_then(|v| v.parse().ok()).unwrap_or(0),
                    );
                }
            }
        }
    }
    let adapters = vendors.len();
    if let Ok(out) = Command::new("nvidia-smi")
        .args(["--query-gpu=name,memory.total,driver_version", "--format=csv,noheader,nounits"])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        && out.status.success()
        && let Some(line) = String::from_utf8_lossy(&out.stdout).lines().next()
    {
        let fields: Vec<&str> = line.split(',').map(str::trim).collect();
        if let [name, mib, driver, ..] = fields.as_slice() {
            let mut version = driver.split('.').map(|part| part.parse::<u32>().ok());
            let nvidia_driver = match (version.next().flatten(), version.next().flatten()) {
                (Some(major), Some(minor)) => Some((major, minor)),
                _ => None,
            };
            return Some(Gpu {
                name: (*name).to_owned(),
                vendor: 0x10de,
                vram_bytes: mib.parse::<u64>().unwrap_or(0) << 20,
                nvidia_driver,
                adapters: adapters.max(1),
            });
        }
    }
    // Without nvidia-smi: an NVIDIA card first, as the game would pick it.
    let vendor = [0x10de, 0x1002, 0x8086].into_iter().find(|v| vendors.contains(v))?;
    let name = match vendor {
        0x10de => "NVIDIA graphics card",
        0x1002 => "AMD graphics card",
        _ => "Intel graphics",
    };
    Some(Gpu {
        name: name.to_owned(),
        vendor,
        vram_bytes: if vendor == 0x1002 { amd_vram } else { 0 },
        nvidia_driver: None,
        adapters,
    })
}

/// Installed RAM in bytes (`/proc/meminfo`).
pub fn ram_bytes() -> Option<u64> {
    let text = std::fs::read_to_string("/proc/meminfo").ok()?;
    let kib = text.lines().find_map(|l| l.strip_prefix("MemTotal:"))?.trim().trim_end_matches("kB").trim().parse::<u64>().ok()?;
    Some(kib * 1024)
}

/// The distribution and kernel, e.g. `Fedora Linux 45 · 7.3.8-300.fc45.x86_64`.
pub fn os_name() -> String {
    let pretty = std::fs::read_to_string("/etc/os-release").ok().and_then(|text| {
        text.lines()
            .find_map(|l| l.strip_prefix("PRETTY_NAME="))
            .map(|v| v.trim_matches('"').to_owned())
    });
    let kernel = read_trimmed("/proc/sys/kernel/osrelease");
    match (pretty, kernel) {
        (Some(p), Some(k)) => format!("{p} · {k}"),
        (Some(p), None) => p,
        (None, Some(k)) => format!("Linux · {k}"),
        (None, None) => "Linux".into(),
    }
}

/// Free space in GiB on the file system holding `path` (or its nearest
/// existing folder).
pub fn free_gb(path: &Path) -> Option<f64> {
    let existing = path.ancestors().find(|dir| dir.exists())?;
    let out = Command::new("df").args(["--output=avail", "-B1"]).arg(existing).stdin(Stdio::null()).output().ok()?;
    let bytes: f64 = String::from_utf8_lossy(&out.stdout).lines().nth(1)?.trim().parse().ok()?;
    Some(bytes / (1u64 << 30) as f64)
}

/// What `linux/setup.sh --check` says about Proton and the prefix, for
/// PC Setup: `(found, line)` for each of its lines of `key: value`.
pub fn setup_check(exe: &Path) -> Option<Vec<(String, String)>> {
    let script = run_script(exe)?.with_file_name("setup.sh");
    let out = Command::new("bash").arg(&script).arg("--check").stdin(Stdio::null()).stderr(Stdio::null()).output().ok()?;
    Some(
        String::from_utf8_lossy(&out.stdout)
            .lines()
            .filter_map(|line| line.split_once(':'))
            .map(|(key, value)| (key.trim().to_owned(), value.trim().to_owned()))
            .collect(),
    )
}

/// Runs `linux/setup.sh` (Proton prefix, d3dcompiler_47.dll) and
/// returns its last lines.
pub fn run_setup(exe: &Path) -> Result<String> {
    let script = run_script(exe).context("linux/run.sh not found beside vodka.exe")?.with_file_name("setup.sh");
    // The runtimes are the launcher's own Runtimes list, not setup.sh's.
    let out = Command::new("bash")
        .arg(&script)
        .arg("--skip-runtimes")
        .stdin(Stdio::null())
        .output()
        .context("Starting linux/setup.sh")?;
    let text = String::from_utf8_lossy(&out.stdout).into_owned() + &String::from_utf8_lossy(&out.stderr);
    let tail: Vec<&str> = text.lines().filter(|l| !l.trim().is_empty()).collect();
    let tail = tail[tail.len().saturating_sub(4)..].join(" ");
    anyhow::ensure!(out.status.success(), "linux/setup.sh failed: {tail}");
    Ok(format!("Proton is set up. {tail}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unix_paths_become_wine_paths() {
        assert_eq!(wine_path(Path::new("/home/a b/x.exe")), OsString::from(r"Z:\home\a b\x.exe"));
        assert_eq!(for_wine(OsStr::new("/mnt/game")), OsString::from(r"Z:\mnt\game"));
        assert_eq!(for_wine(OsStr::new("--execute")), OsString::from("--execute"));
        assert_eq!(for_wine(OsStr::new("dlss")), OsString::from("dlss"));
    }

    #[test]
    fn vodka_commands_run_through_run_sh() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path();
        std::fs::create_dir_all(root.join("linux")).unwrap();
        std::fs::write(root.join("linux/run.sh"), "").unwrap();
        std::fs::create_dir_all(root.join("target/x86_64-pc-windows-msvc/release")).unwrap();
        let exe = root.join("target/x86_64-pc-windows-msvc/release/vodka.exe");
        std::fs::write(&exe, "").unwrap();
        let mut vodka = Command::new(&exe);
        vodka
            .env("LARP_CACHE_DIR", "/mnt/cache/vodka")
            .env("LARP_LOG", "info")
            .env_remove("LARP_RT")
            .arg("run")
            .arg("/mnt/games/game_scarlett_master.exe")
            .arg("--execute");
        let command = through_proton(&vodka, ["LARP_LOG", "LARP_MFG_UNLOCKER", "LARP_RT"]).unwrap();
        let args: Vec<_> = command.get_args().map(|a| a.to_string_lossy().into_owned()).collect();
        assert_eq!(args[0], root.join("linux/run.sh").to_string_lossy());
        assert_eq!(&args[1..4], ["--exec", "--exe", &exe.to_string_lossy()]);
        assert!(args.windows(2).any(|w| w == ["--expose", "/mnt/cache/vodka"]));
        assert!(args.windows(2).any(|w| w == ["--expose", "/mnt/games"]));
        let tail = args.iter().position(|a| a == "--").unwrap();
        assert_eq!(&args[tail + 1..], ["run", r"Z:\mnt\games\game_scarlett_master.exe", "--execute"]);
        let envs: Vec<_> = command.get_envs().collect();
        assert!(envs.contains(&(OsStr::new("LARP_CACHE_DIR"), Some(OsStr::new(r"Z:\mnt\cache\vodka")))));
        assert!(envs.contains(&(OsStr::new("LARP_LOG"), Some(OsStr::new("info")))));
        assert!(envs.contains(&(OsStr::new("LARP_RT"), None)));
        assert!(envs.contains(&(OsStr::new("LARP_LINUX_UNSET"), Some(OsStr::new("LARP_MFG_UNLOCKER LARP_RT")))));
    }
}
