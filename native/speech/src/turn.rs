//! One `run` at a time over a folder: the overlay and the desk device's link
//! each start their own, and two would hold the model twice. The second waits
//! for the first to end and leaves [WANT], on which the first one's owner lets
//! it go as soon as it has nothing to make (speaker.rs, `Speaker::rest`).

use std::fs::{self, File, TryLockError};
use std::path::Path;
use std::time::Duration;

/// Held by the one that runs.
const LOCK: &str = "run.lock";
/// There while another waits for it (speaker.rs has the name too).
const WANT: &str = "run.want";

/// This program's turn, which it keeps until it ends. None once `closed`: its
/// owner has gone, and nobody waits for it any more.
pub fn wait(dir: &Path, closed: &dyn Fn() -> bool) -> Option<()> {
    let want = dir.join(WANT);
    // a folder that cannot be locked is no reason to say nothing
    let Ok(lock) = File::create(dir.join(LOCK)) else {
        return Some(());
    };
    while let Err(TryLockError::WouldBlock) = lock.try_lock() {
        if closed() {
            let _ = fs::remove_file(want);
            return None;
        }
        let _ = fs::write(&want, "");
        std::thread::sleep(Duration::from_millis(50));
    }
    let _ = fs::remove_file(want);
    // the system lets go of it as the program ends
    std::mem::forget(lock);
    Some(())
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::time::Instant;

    use super::*;

    fn folder(name: &str) -> std::path::PathBuf {
        let root = std::env::current_exe()
            .unwrap()
            .with_file_name("turn-tests");
        let dir = root.join(format!("{name}.{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn the_second_says_it_waits_and_has_its_turn_as_the_first_ends() {
        let dir = folder("second");
        let first = File::create(dir.join(LOCK)).unwrap();
        first.try_lock().unwrap();
        let (d, t0) = (dir.clone(), Instant::now());
        let t = std::thread::spawn(move || wait(&d, &|| false));
        while !dir.join(WANT).exists() {
            assert!(t0.elapsed() < Duration::from_secs(5), "it says nothing");
            std::thread::sleep(Duration::from_millis(10));
        }
        assert!(!t.is_finished());
        drop(first);
        assert_eq!(t.join().unwrap(), Some(()));
        assert!(!dir.join(WANT).exists());
    }

    #[test]
    fn one_whose_owner_goes_waits_no_more() {
        let dir = folder("gone");
        let first = File::create(dir.join(LOCK)).unwrap();
        first.try_lock().unwrap();
        let asked = AtomicBool::new(false);
        // gone at the second look
        let got = wait(&dir, &|| asked.swap(true, Ordering::Relaxed));
        assert_eq!(got, None);
        assert!(!dir.join(WANT).exists());
    }
}
