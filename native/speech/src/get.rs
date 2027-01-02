//! What speech needs and does not ship with: ONNX Runtime, the Kokoro model
//! and its voices; and to hear, TinyASR's models. Each is one published file, known by its size and SHA-256;
//! other bytes are never used. The system's own curl fetches them, for the
//! reason the overlay's collect/src/sys/http.rs gives: a firewall that lets
//! out only named programs knows curl and not this one.

use std::fs::{self, File};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use flate2::read::GzDecoder;
use sha2::{Digest, Sha256};

pub const MODEL: &str = "kokoro-q8f16.onnx";
pub const RUNTIME: &str = if cfg!(windows) {
    "onnxruntime-1.32.0.dll"
} else {
    "libonnxruntime-1.32.0.dylib"
};

/// The models `hear` uses, named with their commit: a file that is there is not
/// fetched again, so other ones need another name.
pub const HEAR_MODEL: &str = "en-ru-uk-e536ec4.tzf";
pub const HEAR_VAD: &str = "silero-vad-e536ec4.onnx";

/// The file of the voice `name`.
pub fn voice_file(name: &str) -> String {
    format!("voice-{name}.bin")
}

/// One file to have in the folder.
#[derive(Clone)]
pub struct Part {
    pub name: String,
    pub url: String,
    pub sha256: &'static str,
    pub bytes: u64,
    pub packed: Packed,
}

/// How the download holds the file.
#[derive(Clone, Copy)]
pub enum Packed {
    /// it is the file
    No,
    Gzip,
    /// a zip, and this entry of it is the file
    Zip(&'static str),
}

/// onnx-community's Kokoro-82M, at one commit, so its files stay these.
const KOKORO: &str = "https://huggingface.co/onnx-community/Kokoro-82M-v1.0-ONNX/resolve/1939ad2a8e416c0acfeecc08a694d14ef25f2231";

/// Everything `run` needs on this computer, or None where there is no runtime
/// for it.
pub fn parts() -> Option<Vec<Part>> {
    // Microsoft's own Python packages: the same library as in its release
    // zip, which is five times the download. 1.32 loads the model in half the time 1.31
    // takes (2026-12-31)
    let (url, sha256, bytes, entry) = if cfg!(all(windows, target_arch = "x86_64")) {
        (
            "https://files.pythonhosted.org/packages/6f/ee/a776ccc71ba54de3739c20c7c815d9695c55db1d08e2b3c621452676c23f/onnxruntime-1.32.0-cp313-cp313-win_amd64.whl",
            "c7f9aa98036ba2a47aa041a4a8c6d0a1f7bfe1bde44c131dcd15ce334f2f148d",
            16_697_937,
            "onnxruntime/capi/onnxruntime.dll",
        )
    } else if cfg!(all(target_os = "macos", target_arch = "aarch64")) {
        (
            "https://files.pythonhosted.org/packages/f1/0c/97eb4ac42266545d7630e8231f8cc969f5c3f144d2ee6cb568ef45f81360/onnxruntime-1.32.0-cp313-cp313-macosx_14_0_arm64.whl",
            "27bf5dad46355a8a435c9c4e1556464d99ca834ea44e0f452909712068b8821b",
            22_518_865,
            "onnxruntime/capi/libonnxruntime.1.32.0.dylib",
        )
    } else {
        return None;
    };
    Some(vec![
        Part {
            name: RUNTIME.into(),
            url: url.into(),
            sha256,
            bytes,
            packed: Packed::Zip(entry),
        },
        Part {
            name: voice_file("am_echo"),
            url: format!("{KOKORO}/voices/am_echo.bin"),
            sha256: "3968b92c3c4cd1c4416dbded36c13eaa388a90d5788d02a13e4d781f5f8cf3c3",
            bytes: 522_240,
            packed: Packed::No,
        },
        Part {
            name: MODEL.into(),
            url: format!("{KOKORO}/onnx/model_q8f16.onnx"),
            sha256: "04c658aec1b6008857c2ad10f8c589d4180d0ec427e7e6118ceb487e215c3cd0",
            bytes: 86_033_585,
            packed: Packed::No,
        },
    ])
}

/// Everything `hear` needs, on any computer. TinyASR's model for English
/// has Russian and Ukrainian too.
pub fn hear_parts() -> Vec<Part> {
    const TINYASR: &str = "https://huggingface.co/TelegramMessenger/TinyASR/resolve/e536ec4abc61625b162a37275b9bdb6b23c1cc5d/models";
    vec![
        Part {
            name: HEAR_VAD.into(),
            url: format!("{TINYASR}/silero_vad.onnx.gz"),
            sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13",
            bytes: 1_936_861,
            packed: Packed::Gzip,
        },
        Part {
            name: HEAR_MODEL.into(),
            url: format!("{TINYASR}/en-ru-uk.tzf.gz"),
            sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53",
            bytes: 33_400_935,
            packed: Packed::Gzip,
        },
    ]
}

/// Set once the download is no longer wanted.
#[derive(Clone, Default)]
pub struct Stop(Arc<AtomicBool>);

impl Stop {
    pub fn set(&self) {
        self.0.store(true, Ordering::Relaxed);
    }
    fn is_set(&self) -> bool {
        self.0.load(Ordering::Relaxed)
    }
}

/// Fetch every part `dir` does not have. `progress` gets the bytes had and
/// the bytes of all of them. What a broken download left is carried on by the
/// next one.
pub fn get(
    dir: &Path,
    parts: &[Part],
    stop: &Stop,
    progress: &mut dyn FnMut(u64, u64),
) -> Result<(), String> {
    let disk = |e: std::io::Error| format!("The file could not be saved: {e}.");
    fs::create_dir_all(dir).map_err(disk)?;
    let of = parts.iter().map(|p| p.bytes).sum();
    let mut before = 0;
    for p in parts {
        let to = dir.join(&p.name);
        if !to.exists() {
            let part = dir.join(format!("{}.part", p.name));
            download(p, &part, stop, &mut |got| progress(before + got, of))?;
            if sha256(&part).map_err(disk)? != p.sha256 {
                let _ = fs::remove_file(&part);
                return Err(
                    "What came is not the file this version knows, so it was not used.".into(),
                );
            }
            match p.packed {
                Packed::No => fs::rename(&part, &to).map_err(disk)?,
                how => {
                    let out = dir.join(format!("{}.out", p.name));
                    unpack(&part, how, &out)?;
                    fs::rename(&out, &to).map_err(disk)?;
                    let _ = fs::remove_file(&part);
                }
            }
        }
        before += p.bytes;
        progress(before, of);
    }
    Ok(())
}

fn size(p: &Path) -> u64 {
    fs::metadata(p).map_or(0, |m| m.len())
}

fn curl() -> PathBuf {
    if cfg!(windows) {
        let root = std::env::var_os("SystemRoot").unwrap_or_else(|| r"C:\Windows".into());
        PathBuf::from(root).join(r"System32\curl.exe")
    } else {
        "/usr/bin/curl".into()
    }
}

fn download(p: &Part, part: &Path, stop: &Stop, got: &mut dyn FnMut(u64)) -> Result<(), String> {
    if size(part) > p.bytes {
        let _ = fs::remove_file(part);
    }
    if size(part) == p.bytes {
        return Ok(());
    }
    // the tests' server is a plain one on this computer
    let proto = if cfg!(test) { "=http" } else { "=https" };
    let mut child = Command::new(curl())
        // -q first: no .curlrc of the user's changes the call
        .args(["-q", "--fail", "--silent", "--show-error", "--location"])
        .args(["--proto", proto, "--proto-redir", proto])
        .args([
            "--connect-timeout",
            "30",
            "--speed-limit",
            "1",
            "--speed-time",
            "60",
        ])
        .args(["--continue-at", "-", "--output"])
        .arg(part)
        .arg(&p.url)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("curl did not start: {e}."))?;
    let status = loop {
        if let Some(s) = child.try_wait().map_err(|e| e.to_string())? {
            break s;
        }
        let have = size(part);
        if stop.is_set() || have > p.bytes {
            let _ = child.kill();
            let _ = child.wait();
            return Err(if have > p.bytes {
                "What came is not the file this version knows, so it was not used.".into()
            } else {
                "The download was stopped.".into()
            });
        }
        got(have);
        std::thread::sleep(Duration::from_millis(200));
    };
    if status.success() {
        return Ok(());
    }
    let mut why = String::new();
    if let Some(mut e) = child.stderr.take() {
        let _ = e.read_to_string(&mut why);
    }
    Err(format!("The download did not finish ({}).", why.trim()))
}

fn sha256(p: &Path) -> std::io::Result<String> {
    let (mut f, mut h, mut b) = (File::open(p)?, Sha256::new(), vec![0; 1 << 16]);
    loop {
        match f.read(&mut b)? {
            0 => return Ok(h.finalize().iter().map(|b| format!("{b:02x}")).collect()),
            n => h.update(&b[..n]),
        }
    }
}

fn unpack(part: &Path, how: Packed, out: &Path) -> Result<(), String> {
    let bad = |e: &dyn std::fmt::Display| format!("What came could not be unpacked: {e}.");
    let from = File::open(part).map_err(|e| bad(&e))?;
    let mut to = File::create(out).map_err(|e| bad(&e))?;
    match how {
        Packed::No | Packed::Gzip => std::io::copy(&mut GzDecoder::new(from), &mut to),
        Packed::Zip(entry) => {
            let mut z = zip::ZipArchive::new(from).map_err(|e| bad(&e))?;
            std::io::copy(&mut z.by_name(entry).map_err(|e| bad(&e))?, &mut to)
        }
    }
    .map_err(|e| bad(&e))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::io::Write;
    use std::sync::Mutex;

    use super::*;

    /// A folder of the test's own under the build folder, empty.
    fn dir(name: &str) -> PathBuf {
        let d = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("target/test-tmp")
            .join(name);
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        d
    }

    /// A server on this computer that answers every GET with `body`, from the
    /// byte a Range asks for. Gives its address and the ranges it was asked.
    fn server(body: Vec<u8>) -> (String, Arc<Mutex<Vec<usize>>>) {
        let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/f", l.local_addr().unwrap());
        let asked = Arc::new(Mutex::new(Vec::new()));
        let log = asked.clone();
        std::thread::spawn(move || {
            for s in l.incoming() {
                let mut s = s.unwrap();
                let (mut head, mut b) = (Vec::new(), [0u8; 1]);
                while !head.ends_with(b"\r\n\r\n") && s.read(&mut b).unwrap() > 0 {
                    head.push(b[0]);
                }
                let head = String::from_utf8(head).unwrap().to_lowercase();
                let from = head
                    .split_once("range: bytes=")
                    .map_or(0, |(_, r)| r.split('-').next().unwrap().parse().unwrap());
                log.lock().unwrap().push(from);
                let say = if from > 0 {
                    format!(
                        "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes {from}-{}/{}\r\n",
                        body.len() - 1,
                        body.len()
                    )
                } else {
                    "HTTP/1.1 200 OK\r\n".into()
                };
                let _ = write!(
                    s,
                    "{say}Content-Length: {}\r\nConnection: close\r\n\r\n",
                    body.len() - from
                );
                let _ = s.write_all(&body[from..]);
            }
        });
        (url, asked)
    }

    fn part(url: &str, body: &[u8], packed: Packed) -> Part {
        let sum: String = Sha256::digest(body)
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        Part {
            name: "f".into(),
            url: url.into(),
            sha256: sum.leak(),
            bytes: body.len() as u64,
            packed,
        }
    }

    #[test]
    fn a_file_comes_once_and_says_how_far_it_is() {
        let d = dir("once");
        let body = vec![7u8; 300_000];
        let (url, asked) = server(body.clone());
        let p = [part(&url, &body, Packed::No)];
        let mut last = (0, 0);
        get(&d, &p, &Stop::default(), &mut |g, o| last = (g, o)).unwrap();
        assert_eq!(fs::read(d.join("f")).unwrap(), body);
        assert_eq!(last, (300_000, 300_000));
        get(&d, &p, &Stop::default(), &mut |_, _| {}).unwrap();
        assert_eq!(
            *asked.lock().unwrap(),
            [0],
            "a file that is there is not fetched again"
        );
        assert!(!d.join("f.part").exists());
    }

    #[test]
    fn a_broken_download_is_carried_on() {
        let d = dir("resume");
        let body: Vec<u8> = (0..200_000u32).map(|i| i as u8).collect();
        let (url, asked) = server(body.clone());
        fs::write(d.join("f.part"), &body[..50_000]).unwrap();
        get(
            &d,
            &[part(&url, &body, Packed::No)],
            &Stop::default(),
            &mut |_, _| {},
        )
        .unwrap();
        assert_eq!(*asked.lock().unwrap(), [50_000]);
        assert_eq!(fs::read(d.join("f")).unwrap(), body);
    }

    #[test]
    fn other_bytes_are_not_used() {
        let d = dir("other");
        let (url, _) = server(vec![1; 1000]);
        let e = get(
            &d,
            &[part(&url, &[2; 1000], Packed::No)],
            &Stop::default(),
            &mut |_, _| {},
        )
        .unwrap_err();
        assert!(e.contains("not the file"), "{e}");
        assert!(!d.join("f").exists() && !d.join("f.part").exists());
    }

    #[test]
    fn a_server_that_is_not_there_is_an_error() {
        let d = dir("gone");
        let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/f", l.local_addr().unwrap());
        drop(l);
        let e = get(
            &d,
            &[part(&url, b"x", Packed::No)],
            &Stop::default(),
            &mut |_, _| {},
        )
        .unwrap_err();
        assert!(e.contains("did not finish"), "{e}");
    }

    #[test]
    fn a_stopped_download_ends_and_keeps_what_it_has() {
        // a server that takes the call and says nothing
        let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/f", l.local_addr().unwrap());
        let d = dir("stop");
        fs::write(d.join("f.part"), b"ab").unwrap();
        let stop = Stop::default();
        stop.set();
        let e = get(
            &d,
            &[part(&url, b"abcd", Packed::No)],
            &stop,
            &mut |_, _| {},
        )
        .unwrap_err();
        assert!(e.contains("stopped"), "{e}");
        assert_eq!(fs::read(d.join("f.part")).unwrap(), b"ab");
    }

    #[test]
    fn a_library_comes_out_of_its_zip() {
        let d = dir("zip");
        let mut z = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
        for (name, text) in [("a/other", "no"), ("a/lib", "the library")] {
            z.start_file(name, zip::write::SimpleFileOptions::default())
                .unwrap();
            z.write_all(text.as_bytes()).unwrap();
        }
        let body = z.finish().unwrap().into_inner();
        let (url, _) = server(body.clone());
        get(
            &d,
            &[part(&url, &body, Packed::Zip("a/lib"))],
            &Stop::default(),
            &mut |_, _| {},
        )
        .unwrap();
        assert_eq!(fs::read(d.join("f")).unwrap(), b"the library");
        assert_eq!(fs::read_dir(&d).unwrap().count(), 1, "nothing else stays");
    }

    #[test]
    fn a_model_comes_out_of_its_gz() {
        let d = dir("gz");
        let mut z = flate2::write::GzEncoder::new(Vec::new(), Default::default());
        z.write_all(b"the model").unwrap();
        let body = z.finish().unwrap();
        let (url, _) = server(body.clone());
        get(
            &d,
            &[part(&url, &body, Packed::Gzip)],
            &Stop::default(),
            &mut |_, _| {},
        )
        .unwrap();
        assert_eq!(fs::read(d.join("f")).unwrap(), b"the model");
        assert_eq!(fs::read_dir(&d).unwrap().count(), 1, "nothing else stays");
    }

    #[test]
    fn every_part_is_pinned() {
        for p in parts().unwrap_or_default().into_iter().chain(hear_parts()) {
            assert!(
                p.url.starts_with("https://") && !p.url.contains("/main/"),
                "{}",
                p.url
            );
            assert_eq!(p.sha256.len(), 64);
        }
    }
}
