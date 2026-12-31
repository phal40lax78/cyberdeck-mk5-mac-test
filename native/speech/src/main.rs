//! `chatq-speech get <dir>` fetches what speech needs into <dir>;
//! `chatq-speech run <dir>` makes speech with it. Both talk over stdin and
//! stdout (README.md) and end when stdin closes, so neither outlives the
//! program that started it.

mod filter;
mod get;
mod model;
mod serve;
mod text;

use std::io::{BufReader, Read, Write};
use std::path::Path;
use std::process::ExitCode;

use serde_json::json;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let done = match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["get", dir] => fetch(Path::new(dir)),
        ["run", dir] => {
            let dir = Path::new(dir).to_path_buf();
            serve::serve(
                BufReader::new(std::io::stdin()),
                &mut std::io::stdout().lock(),
                move || model::Kokoro::load(&dir),
                serve::IDLE,
            )
        }
        _ => {
            eprintln!("usage: chatq-speech get <dir> | chatq-speech run <dir>");
            return ExitCode::from(2);
        }
    };
    match done {
        Ok(()) => ExitCode::SUCCESS,
        Err(why) => {
            // stdout may be the pipe that just broke
            let _ = writeln!(std::io::stdout(), "{}", json!({ "err": why }));
            ExitCode::FAILURE
        }
    }
}

fn fetch(dir: &Path) -> Result<(), String> {
    let stop = get::Stop::default();
    let closed = stop.clone();
    std::thread::spawn(move || {
        let _ = std::io::stdin().read_to_end(&mut Vec::new());
        closed.set();
    });
    let parts = get::parts().ok_or("There is no speech for this kind of computer yet.")?;
    get::get(dir, &parts, &stop, &mut |got, of| {
        println!("{}", json!({ "got": got, "of": of }));
    })?;
    println!("{}", json!({ "done": true }));
    Ok(())
}
