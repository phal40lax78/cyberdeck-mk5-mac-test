# chatq-speech

Makes a skin's spoken lines for the overlay and the desk device: text in, sound out, part by
part: a sentence, or what stands before a colon. A program of its own, so that
its memory is held only while there is something to say, and so that only a user
who switches speech on downloads any of it. The overlay starts it from its own
folder, with the parts in
`data/speech` ([speaker.rs](../overlay/src/device/speaker.rs)). It ships in the
Windows releases beside `chatq-overlay.exe`
([native/stage.ps1](../stage.ps1)), without the parts: the Settings window's
Skin and Desk device pages download them when the user asks
([voice.rs](../overlay/src/settings/voice.rs)).

The text becomes sounds with [loqui-g2p](https://crates.io/crates/loqui-g2p)
(MIT; its word lists Apache-2.0), the sounds become a voice with
[Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) (Apache-2.0) on
[ONNX Runtime](https://onnxruntime.ai) (MIT), and the voice goes through the
skin's filter ([filter::finish](src/filter.rs)). Nothing said leaves the PC.

The pauses between the parts are this program's own. The voice puts about 250 ms of
silence before each part and 500 ms after it, and next to none at a colon, whatever
mark stands there. So both ends are cut off ([filter::trim](src/filter.rs)) and a
pause is put in their place, about 200 ms as heard after a sentence and 130 ms
after a colon ([filter::pause](src/filter.rs)).

It also does the reverse, sound in and words out, as a process of its own:
"Make words of a recording" below. The overlay starts that one when the user
speaks to the device ([hearer.rs](../overlay/src/device/hearer.rs)).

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

`chatq-speech get <dir> hear` fetches what `hear` needs instead, 35 MB
([get::hear_parts](src/get.rs)), for any computer.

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
| `{"say":7,"voice":"am_echo","filter":"metal","text":"..."}` | say this, after what is waiting. `7` is the caller's own number for it, never used twice; it may be below 0 |
| `{"drop":7}` | it is no longer wanted: nothing more of it comes but its end |

`filter` is `metal` or left out. Out, for each line said:

| Line | Meaning |
|---|---|
| `{"id":7,"bytes":n}` | one part, with the pause after it; its sound is the next `n` bytes, 16-bit little-endian, 16,000 a second, one channel |
| `{"id":7,"end":true}` | all of it came, or it was dropped |
| `{"id":7,"err":"..."}` | it could not be said, or not to its end |
| `{"err":"..."}` | the program cannot work and ends; exit code 1 |

It ends by itself after five minutes with nothing to say
([serve::IDLE](src/serve.rs)), and when its stdin closes. A line told to it just
then is lost, so the overlay closes it a minute before. A `say` with no words
makes nothing and starts the five minutes anew.

One runs at a time over a folder ([turn::wait](src/turn.rs)): the overlay and
the desk device's link each start their own, and two would take the memory
twice. It holds `<dir>/run.lock`. A second one waits for that before it loads
the model, and while it waits there is a file `<dir>/run.want`; the overlay then
closes the first as soon as it has nothing to make.

Only English is said. What the converter has no sounds for, such as Korean, is
left out. The words it says wrong are in [words.tsv](src/words.tsv), one to a
line: a wrong word is put right there, and its first lines say how. Most of its
developer words are from
[pronounce](https://github.com/anzy-renlab-ai/pronounce) (MIT).
[text::spell](src/text.rs) puts them in, writes figures out as they are read
aloud (`3.5B` as "3.5 billion", `3.5 GB` as "3.5 gigabytes", `14:05` as
"14 oh 5"), and parts names into their words: `main.rs` is "main dot rs",
`fix/snake_case` "fix snake case", `Ctrl+C` "control C".

Some words the converter has right and the model says wrong: in some sentences it
opens the "ee" of "needed" to "ay". [text::long_e](src/text.rs) gives the words of
[text::LONG_E](src/text.rs) a long "ee" with no stress, which it does not open.
And at a word's end it lets go of an "ah", so that "Ha ha ha." was
"How how how.": a line that is only "ha"
([text::laugh](src/text.rs)) is cut out of another word, where the "ah" stays
open ([filter::laugh](src/filter.rs)).

It says "Noooooo!" as a plain "no", however many o's, and slowed down it breaks
the word up. [filter::cry](src/filter.rs) makes the cry of a plain "no": it takes
single periods of the voice and sets them again at the pitch of `CRY`, measured
of the one in the game (up past a high F, flat on it for 2.5 s, down at the
end). `scream` then overdrives it and takes its lowest tones, as a small speaker
would. What follows "Increasing volume by 33%." is raised by
[text::louder](src/text.rs): 6 dB at 33%, as in the game. From 66% on it is
nearly 10 dB, where the game has 12: there is no more room, and past that words
break up.

## Make words of a recording

```
chatq-speech hear <dir>
```

One JSON line in for each thing to do, and a piece of sound right after the line
that names it:

| Line | Meaning |
|---|---|
| `{"hear":7}` | a recording begins. `7` is the caller's own number for it, as above |
| `{"sound":7,"bytes":n}` | its next piece is the `n` bytes after this line, whole samples, 16-bit little-endian, 16,000 a second, one channel |
| `{"end":7}` | that was all of it |
| `{"drop":7}` | it is no longer wanted: nothing more of it comes but its end |

Out:

| Line | Meaning |
|---|---|
| `{"id":7,"words":"..."}` | its next sentence. One can come before the recording ends, after a pause in it |
| `{"id":7,"end":true}` | all of it came, or it was dropped. With no words before it, none were heard |
| `{"err":"..."}` | the program cannot work and ends; exit code 1 |

One recording is heard at a time: a `hear` before the last one's `end` drops that
one. It ends by itself as `run` does, and holds about 80 MB until then.

[TinyASR](https://github.com/dkaraush/tinyasr) (Apache-2.0,
[vendor/README.md](vendor/README.md)) makes the words, and
[Silero VAD](https://github.com/snakers4/silero-vad) (MIT) tells it where speech
is. English only. The sound stays in memory and the words go to stdout alone:
neither is written to a file or leaves the PC.

## Tests (Tier 0)

```
cargo test --config native/.cargo/config.toml --manifest-path native/speech/Cargo.toml
```

No model, no runtime and no network: stand-ins make the sound and the
words, and the downloads come from this computer. Not checked there: the voice
itself, and how well it hears. For those, build a release, `get` into a folder,
and listen, or have it hear recordings
(TESTING.md, "The speech program").
