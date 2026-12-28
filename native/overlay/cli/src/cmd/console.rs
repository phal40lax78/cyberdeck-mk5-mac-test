//! chatconsole: what `cyberdeck -Console` does (src/overlay.ps1). A running
//! overlay is told to open its console; else the panel's exe is started with
//! it open, through its own launcher.

use crate::out::{self, Colour};
use crate::req::Request;

#[cfg(not(windows))]
pub fn run(_: &Request) -> i32 {
    out::say(
        "  the console is Windows only for now - chatq, chatqlist and chatqrm do the same from a shell",
        Colour::Yellow,
    );
    1
}

#[cfg(windows)]
pub fn run(r: &Request) -> i32 {
    let paths = r.paths();
    let data = std::path::PathBuf::from(&paths.data);
    if chatq_core::fsx::lock_held(&data.join("overlay.lock")) {
        front(&data);
        let stamp = chrono::Utc::now().format("%Y-%m-%dT%H:%M:%S%.6fZ");
        let line = format!("{stamp} console\n");
        if let Err(e) = chatq_core::fsx::append(&data.join("overlay-cmd"), &line) {
            out::say(&format!("  the overlay was not told: {e}"), Colour::Yellow);
            return 1;
        }
        out::say(
            "  the console opens beside the panel - the queue button on the panel's bar closes it",
            Colour::DarkGray,
        );
        return 0;
    }
    start(r, &paths, &data)
}

/// The focus goes to what the user started: the running host is allowed to
/// take it (Grant-ChatOverlayHostFront, src/overlay-data.ps1).
#[cfg(windows)]
fn front(data: &std::path::Path) {
    use windows::Win32::UI::WindowsAndMessaging::AllowSetForegroundWindow;
    if std::env::var_os("CHATQ_NOFRONT").is_some_and(|v| !v.is_empty()) {
        return;
    }
    let pid = std::fs::read_to_string(data.join("overlay.pid"))
        .ok()
        .and_then(|t| t.trim().trim_start_matches('\u{feff}').parse::<u32>().ok());
    if let Some(pid) = pid.filter(|p| *p > 0) {
        // SAFETY: a process id; a refusal leaves the window where it is
        let _ = unsafe { AllowSetForegroundWindow(pid) };
    }
}

#[cfg(windows)]
fn start(r: &Request, paths: &chatq_core::paths::Paths, data: &std::path::Path) -> i32 {
    use chatq_core::launch;
    use chatq_overlay_collect::sys::spawn;

    let version = launch::read_loader_version(&paths.loader()).unwrap_or_else(|| r.loader.clone());
    let exe = launch::overlay_path(paths, &version);
    if !exe.is_file() {
        let root = std::path::Path::new(&r.root);
        let fix = if root.join("native/overlay/Cargo.toml").is_file() {
            format!(
                "build and stage it from {}: powershell -File native\\stage.ps1",
                r.root
            )
        } else {
            format!(
                "install the VS Code extension, or put chatq-overlay.exe at {}",
                exe.display()
            )
        };
        out::say(
            &format!("  cannot start the overlay: no chatq-overlay.exe for {version} - {fix}"),
            Colour::Yellow,
        );
        return 1;
    }
    // in the home folder, never the caller's: the panel outlives the shell.
    // Started with no handle inherited, or a pipe of the shell's would live
    // as long as the panel and a captured chatconsole would not return
    let home = std::env::var("USERPROFILE").unwrap_or_else(|_| paths.data.clone());
    let args = [
        "--launch".to_string(),
        data.display().to_string(),
        "--open".to_string(),
        "console".to_string(),
    ];
    let child = match spawn::launch_kept(&exe.display().to_string(), &args, &home, &[]) {
        Ok(child) => child,
        Err(e) => {
            out::say(
                &format!("  cannot start the overlay: {} - {e}", exe.display()),
                Colour::Yellow,
            );
            return 1;
        }
    };
    spawn::wait_pid(child.pid(), std::time::Duration::from_secs(1));
    // 0, 4 and 5 of --launch, or still watching: the launcher has it
    if !matches!(child.code(), None | Some(0 | 4 | 5)) {
        out::say(
            "  cannot start the overlay: it ended at once - data/logs/overlay.log may say why",
            Colour::Yellow,
        );
        return 1;
    }
    out::say(
        "  starting the overlay with its console beside the panel - a few seconds; the queue button on the panel's bar closes it",
        Colour::DarkGray,
    );
    0
}
