# chatq-speech

Makes a skin's spoken lines for the desk device: text in, sound out, one
sentence at a time. A program of its own, so that its memory is held only while
there is something to say, and so that only a user who switches speech on
downloads any of it. The overlay starts it from its own folder, with the parts in
`data/speech` ([speaker.rs](../overlay/src/device/speaker.rs)). No release has it
yet, and nothing in the overlay fetches the parts
(FUTURE_WORK.md, the voice plan, step 1b).

The text becomes sounds with [loqui-g2p](https://crates.io/crates/loqui-g2p)
(MIT; its word lists Apache-2.0), the sounds become a voice with
[Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) (Apache-2.0) on
[ONNX Runtime](https://onnxruntime.ai) (MIT), and the voice goes through the
skin's filter ([filter::finish](src/filter.rs)). Nothing said leaves the PC.

## Fetch what it needs

```
chatq-speech get <dir>
```

About 103 MB, into `<dir>`: the runtime, the model and the voice, each pinned to
one published file by its size and SHA-256 ([get::parts](src/get.rs)). A file
that is there already is not fetched again, and a download that broke is carried
on. Each line out is one of:

| Line | Meaning |
|---|---|
| `{"got":n,"of":n}` | bytes so far, of all of them |
| `{"done":true}` | everything is there; exit code 0 |
| `{"err":"..."}` | why not, in words for the user; exit code 1 |

Closing its stdin stops the download. What came stays for the next time.

There is a runtime for Windows on x64 and macOS on Apple silicon. The one for
Windows needs the Microsoft Visual C++ Redistributable, which most PCs have.

## Make speech

```
chatq-speech run <dir>
```

One JSON line in for each thing to do:

| Line | Meaning |
|---|---|
| `{"say":7,"voice":"am_echo","filter":"metal","text":"..."}` | say this, after what is waiting. `7` is the caller's own number for it, never used twice |
| `{"drop":7}` | it is no longer wanted: nothing more of it comes but its end |

`filter` is `metal` or left out. Out, for each line said:

| Line | Meaning |
|---|---|
| `{"id":7,"bytes":n}` | one sentence; its sound is the next `n` bytes, 16-bit little-endian, 16,000 a second, one channel |
| `{"id":7,"end":true}` | all of it came, or it was dropped |
| `{"id":7,"err":"..."}` | it could not be said, or not to its end |
| `{"err":"..."}` | the program cannot work and ends; exit code 1 |

It ends by itself after five minutes with nothing to say
([serve::IDLE](src/serve.rs)), and when its stdin closes.

Only English is said. What the converter has no sounds for, such as Korean, is
left out. The words it says wrong are in [text::WORDS](src/text.rs).

## Tests (Tier 0)

```
cargo test --config native/.cargo/config.toml --manifest-path native/speech/Cargo.toml
```

No model, no runtime and no network: a stand-in makes the sound, and the
downloads come from this computer. Not checked there: the voice itself. For
that, build a release, `get` into a folder, and listen
(TESTING.md, "The speech program").
