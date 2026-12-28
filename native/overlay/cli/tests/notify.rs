//! `chatnotify` through the built exe, on a scratch root: every send to the
//! capture seam, every watcher start recorded and not made, no server
//! reached. What is pinned here: no secret in anything said or logged, and
//! what a refusal or a switch-off may and may not touch.
#![cfg(any(windows, target_os = "macos"))]

use serde_json::{Value, json};
use std::fs;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

const KEY: &str = "0123456789abcdef0123456789abcdef";
const TOKEN: &str = "tk_secretsecretsecretsecret";
const TOPIC: &str = "topic-nobody-should-see-4711";
const COMMAND: &str = "Invoke-Thing -With 'hunter2-hunter2'";
const ENDPOINT: &str = "https://fcm.googleapis.com/fcm/send/endpoint-nobody-should-see";
/// 32 bytes of 7 as base64url: an answer's key, of no phone.
const D: &str = "BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc";
const HINT: &str = "open nothing until the phone is paired";

struct Root(PathBuf);

impl Drop for Root {
    fn drop(&mut self) {
        if !std::thread::panicking() {
            let _ = fs::remove_dir_all(&self.0);
        }
    }
}

impl Root {
    fn new(name: &str, config: &Value) -> Root {
        let base = std::env::temp_dir().join(format!("chatq-notify-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        for d in ["root/data/native/req", "capture", "home", "claude"] {
            fs::create_dir_all(base.join(d)).unwrap();
        }
        fs::write(
            base.join("seams.json"),
            json!({"spawn": true, "capture": base.join("capture"), "alive": true,
                "idleSeconds": 99999})
            .to_string(),
        )
        .unwrap();
        let root = Root(base);
        fs::write(root.path("config.json"), config.to_string()).unwrap();
        root
    }

    fn path(&self, name: &str) -> PathBuf {
        self.0.join("root").join("data").join(name)
    }

    /// `chatnotify` with `args`, the request in a file as the thin function
    /// sends a secret one: the exit code and all that was said.
    fn run(&self, args: Value) -> (i32, String) {
        let text = |p: &str| self.0.join(p).to_string_lossy().into_owned();
        let request = self.path("native/req/r.json");
        fs::write(
            &request,
            json!({"v": 1, "cmd": "chatnotify", "args": args, "cwd": text("root"),
                "root": text("root"), "claude": text("claude"),
                "loader": env!("CARGO_PKG_VERSION"), "ps": "core"})
            .to_string(),
        )
        .unwrap();
        let mut exe = Command::new(env!("CARGO_BIN_EXE_chatq-cli"));
        exe.arg("--req-file")
            .arg(&request)
            .env("CHATQ_CLI_TEST_ROOT", &self.0)
            .env("CHATQ_NATIVE_SEAMS", self.0.join("seams.json"))
            .env("CLAUDE_CONFIG_DIR", self.0.join("claude"))
            .env_remove("CHATQ_WATCHER")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        for home in [
            "HOME",
            "USERPROFILE",
            "APPDATA",
            "LOCALAPPDATA",
            "XDG_CONFIG_HOME",
            "CODEX_HOME",
            "COPILOT_HOME",
            "GEMINI_CLI_HOME",
        ] {
            exe.env(home, self.0.join("home"));
        }
        let mut child = exe.spawn().unwrap();
        let until = Instant::now() + Duration::from_secs(60);
        while child.try_wait().unwrap().is_none() {
            if Instant::now() > until {
                child.kill().unwrap();
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        let out = child.wait_with_output().unwrap();
        assert!(!request.exists(), "the request file stays");
        let said = format!(
            "{}{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
        (out.status.code().unwrap_or(-1), said)
    }

    fn config(&self) -> Value {
        serde_json::from_slice(&fs::read(self.path("config.json")).unwrap()).unwrap()
    }

    fn files(&self) -> (Vec<u8>, Vec<u8>) {
        (
            fs::read(self.path("config.json")).unwrap_or_default(),
            fs::read(self.path("replies.json")).unwrap_or_default(),
        )
    }

    fn logs(&self) -> String {
        let mut all = String::new();
        for e in fs::read_dir(self.path("logs")).into_iter().flatten() {
            all.push_str(&String::from_utf8_lossy(
                &fs::read(e.unwrap().path()).unwrap_or_default(),
            ));
        }
        all
    }

    fn captured(&self) -> usize {
        fs::read_dir(self.0.join("capture")).unwrap().count()
    }

    /// Nothing of `secrets` in what was said or logged. Never printed: that
    /// would put what is looked for in the test's output.
    fn hides(&self, said: &str, secrets: &[&str]) {
        let logs = self.logs();
        for (i, s) in secrets.iter().enumerate() {
            assert!(!said.contains(s), "secret {i} in the output");
            assert!(!logs.contains(s), "secret {i} in a log");
        }
    }
}

fn plain(value: &str) -> Value {
    json!({"value": value, "protected": false})
}

fn mine() -> Value {
    json!({"mine": {"kept": [1, 2]}, "toast": false,
        "join": {"apiKey": plain(KEY), "device": "group.android", "later": "kept too"}})
}

#[test]
fn keys_and_topics_are_saved_and_never_said() {
    let root = Root::new(
        "secrets",
        &json!({"mine": {"kept": [1, 2]}, "toast": false,
        "join": {"later": "kept too"}}),
    );
    let (code, said) = root.run(json!({"ApiKey": KEY, "Device": ["group.android"]}));
    assert_eq!(code, 0, "{said}");
    assert!(root.captured() > 0, "no test alert: {said}");
    // no one to ask: the pairing hint once, and nothing paired
    assert_eq!(said.matches(HINT).count(), 1, "{said}");
    assert!(
        root.config()
            .get("reply")
            .is_none_or(|r| r.get("pairing").is_none())
    );
    root.hides(&said, &[KEY]);
    let (code, said) = root.run(json!({"Ntfy": TOPIC, "NtfyToken": TOKEN}));
    assert_eq!(code, 0, "{said}");
    assert_eq!(said.matches(HINT).count(), 1, "{said}");
    root.hides(&said, &[KEY, TOPIC, TOKEN]);
    let (code, said) = root.run(json!({"Command": COMMAND}));
    assert_eq!(code, 0, "{said}");
    root.hides(&said, &[KEY, TOPIC, TOKEN, "hunter2"]);
    // the status names every channel, and no secret of one
    let (code, said) = root.run(json!({}));
    assert_eq!(code, 0, "{said}");
    assert!(
        said.contains("Join on") && said.contains("ntfy on"),
        "{said}"
    );
    root.hides(&said, &[KEY, TOPIC, TOKEN, "hunter2"]);
    // a setting this version does not know survives every write
    let cfg = root.config();
    assert_eq!(cfg["mine"], json!({"kept": [1, 2]}));
    assert_eq!(cfg["join"]["later"], json!("kept too"));
}

#[test]
fn a_refused_value_saves_nothing_and_quotes_no_secret() {
    let root = Root::new("refused", &mine());
    let before = root.files();
    for bad in [
        json!({"ApiKey": TOKEN, "QuietHours": "25:00-07:00"}),
        json!({"Ntfy": TOPIC, "Reping": "3"}),
        json!({"Command": COMMAND, "ReplyPage": "http://page.example"}),
    ] {
        let (code, said) = root.run(bad);
        assert_eq!(code, 1, "{said}");
        root.hides(&said, &[KEY, TOPIC, TOKEN, "hunter2"]);
    }
    assert!(root.files() == before);
    assert_eq!(root.captured(), 0);
}

#[test]
fn a_config_that_will_not_read_is_never_written() {
    let root = Root::new("unreadable", &mine());
    let torn = b"{\"toast\": false, \"mine\"";
    fs::write(root.path("config.json"), torn).unwrap();
    for args in [
        json!({}),
        json!({"Toast": "on"}),
        json!({"Off": true}),
        json!({"Forget": true}),
        json!({"Ask": "on"}),
        json!({"Pair": true}),
        json!({"Test": true}),
    ] {
        let (code, said) = root.run(args.clone());
        assert_eq!(code, 1, "{args}: {said}");
        assert_eq!(fs::read(root.path("config.json")).unwrap(), torn, "{args}");
    }
    assert_eq!(root.captured(), 0);
}

#[test]
fn a_block_that_takes_no_key_stops_before_the_first_write() {
    let mut cfg = mine();
    cfg["ask"] = json!("mine");
    let root = Root::new("block", &cfg);
    let before = root.files();
    let (code, said) = root.run(json!({"Toast": "on", "AskWait": "30"}));
    assert_eq!(code, 1, "{said}");
    assert!(said.contains("is no block of settings"), "{said}");
    assert!(root.files() == before);
}

#[test]
fn off_takes_the_channels_and_nothing_else() {
    let mut cfg = mine();
    cfg["ntfy"] = json!({"topic": plain(TOPIC)});
    cfg["command"] = json!(COMMAND);
    cfg["reply"] = json!({"on": true, "mine": 1});
    cfg["phoneEvents"] = json!(["done"]);
    let root = Root::new("off", &cfg);
    let (code, said) = root.run(json!({"Off": true}));
    assert_eq!(code, 0, "{said}");
    let now = root.config();
    for gone in ["join", "ntfy", "command"] {
        assert!(now.get(gone).is_none(), "{gone} stays");
    }
    for kept in ["mine", "toast", "reply", "phoneEvents"] {
        assert_eq!(now[kept], cfg[kept], "{kept}");
    }
    assert_eq!(root.captured(), 0);
    root.hides(&said, &[KEY, TOPIC, "hunter2"]);
}

#[test]
fn pairing_confirming_and_forgetting_touch_the_pairing_alone() {
    let root = Root::new(
        "pair",
        &json!({"mine": 7, "toast": false, "ntfy": {"topic": plain(TOPIC)}}),
    );
    let (code, said) = root.run(json!({"Pair": true}));
    assert_eq!(code, 0, "{said}");
    assert!(said.contains("pairing alert sent"), "{said}");
    assert!(said.contains("chatnotify -Confirm"), "{said}");
    assert_eq!(root.captured(), 1);
    root.hides(&said, &[TOPIC]);

    let pid = root.config()["reply"]["pairing"]["id"].clone();
    let replies = root.path("replies.json");
    let mut state: Value = serde_json::from_slice(&fs::read(&replies).unwrap()).unwrap();
    state["pairCandidates"] = json!([{"id": "zzzzzz", "pid": pid, "label": "Test phone",
        "code": "123 456", "d": plain(D),
        "at": "2999-01-01T00:00:00Z", "expires": "2999-01-01T00:00:00Z"}]);
    fs::write(&replies, state.to_string()).unwrap();
    let (code, said) = root.run(json!({}));
    assert_eq!(code, 0, "{said}");
    assert!(
        said.contains("Test phone answered at")
            && said.contains("code 123 456")
            && said.contains("chatnotify -Confirm 123456"),
        "{said}"
    );
    root.hides(&said, &[TOPIC, D]);
    let (code, said) = root.run(json!({"Confirm": "123456"}));
    assert_eq!(code, 0, "{said}");
    assert!(said.contains("paired - Test phone"), "{said}");
    root.hides(&said, &[TOPIC, D]);

    // a QR code that cannot be shown or cannot be made changes nothing
    let before = root.files();
    let sent = root.captured();
    let (code, said) = root.run(json!({"Pair": true, "Qr": true}));
    assert_eq!(code, 1, "{said}");
    assert!(
        said.contains("the phone paired before still works"),
        "{said}"
    );
    assert!(root.files() == before);
    assert_eq!(root.captured(), sent);

    let mut long = root.config();
    long["reply"]["page"] = json!(format!("https://page.example/{}", "a".repeat(900)));
    fs::write(root.path("config.json"), long.to_string()).unwrap();
    let before = root.files();
    let (code, said) = root.run(json!({"Qr": true}));
    assert_eq!(code, 1, "{said}");
    assert!(
        said.contains("characters, more than a QR code here holds (858)"),
        "{said}"
    );
    assert!(root.files() == before);
    assert_eq!(root.captured(), sent);

    let (code, said) = root.run(json!({"Forget": true}));
    assert_eq!(code, 0, "{said}");
    assert!(said.contains("phone forgotten"), "{said}");
    let cfg = root.config();
    assert_eq!(cfg["mine"], json!(7));
    assert_eq!(cfg["ntfy"]["topic"], plain(TOPIC));
    assert!(
        cfg["reply"]
            .get("phone")
            .is_none_or(|p| p.as_str() == Some(""))
    );

    for (args, words) in [
        (json!({"Forget": true}), "no phone was paired"),
        (json!({"CancelPair": true}), "no pairing was waiting"),
        (json!({"Pair": true}), "pairing alert sent"),
        (json!({"CancelPair": true}), "pairing cancelled"),
    ] {
        let (code, said) = root.run(args.clone());
        assert_eq!(code, 0, "{args}: {said}");
        assert!(said.contains(words), "{args}: {said}");
    }
}

#[test]
fn the_status_names_the_pushed_phone_and_no_endpoint() {
    let mut cfg = mine();
    cfg["push"] = json!({"on": true, "key": plain(TOKEN), "subs": [{"name": "Pixel 8",
        "endpoint": ENDPOINT, "p256dh": D, "auth": plain(TOPIC)}]});
    let root = Root::new("push", &cfg);
    let (code, said) = root.run(json!({}));
    assert_eq!(code, 0, "{said}");
    assert!(
        said.contains("push on") && said.contains("Pixel 8"),
        "{said}"
    );
    root.hides(&said, &[ENDPOINT, "endpoint-nobody", TOKEN, TOPIC, KEY]);
}

#[test]
fn replies_on_with_no_phone_paired_pairs_only_when_reply_on_is_asked() {
    let root = Root::new(
        "unasked",
        &json!({"mine": 7, "toast": false, "ntfy": {"topic": plain(TOPIC)},
            "reply": {"on": true}}),
    );
    fs::write(root.path("replies.json"), "{}").unwrap();
    let before = root.files();
    let (code, said) = root.run(json!({}));
    assert_eq!(code, 0, "{said}");
    assert!(said.contains("replies from the phone"), "{said}");
    assert_eq!(root.captured(), 0, "{said}");
    assert!(root.files() == before, "the status wrote a file");

    // an unrelated switch changes that one setting and pairs nothing
    let mut want = root.config();
    want["phoneButtons"] = false.into();
    let (code, said) = root.run(json!({"Buttons": "off"}));
    assert_eq!(code, 0, "{said}");
    assert_eq!(root.captured(), 0, "{said}");
    assert_eq!(root.config(), want);
    assert!(root.files().1 == before.1);

    let (code, said) = root.run(json!({"Reply": "on"}));
    assert_eq!(code, 0, "{said}");
    assert!(said.contains("pairing alert sent"), "{said}");
    assert_eq!(root.captured(), 1);
    let reply = root.config()["reply"].clone();
    let topic = chatq_core::secret::unprotect(reply.get("topic")).unwrap();
    assert!(topic.len() > 8, "no topic of its own");
    root.hides(&said, &[topic.as_str(), TOPIC]);
}

#[test]
fn the_pairing_hint_is_said_while_replies_are_not_turned_off() {
    let root = Root::new(
        "hint",
        &json!({"toast": false, "ntfy": {"topic": plain(TOPIC)}}),
    );
    for args in [json!({}), json!({"Test": true})] {
        let (code, said) = root.run(args.clone());
        assert_eq!(code, 0, "{args}: {said}");
        assert_eq!(said.matches(HINT).count(), 1, "{args}: {said}");
    }
    let mut off = root.config();
    off["reply"] = json!({"on": false});
    fs::write(root.path("config.json"), off.to_string()).unwrap();
    for args in [json!({}), json!({"Test": true})] {
        let (code, said) = root.run(args.clone());
        assert_eq!(code, 0, "{args}: {said}");
        assert_eq!(said.matches(HINT).count(), 0, "{args}: {said}");
    }
}
