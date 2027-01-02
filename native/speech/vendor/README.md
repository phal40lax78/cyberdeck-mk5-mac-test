# Vendored crates

## tinyasr

Turns a recording into words for `chatq-speech hear`
([hear.rs](../src/hear.rs)). Licence: Apache-2.0, as upstream (`LICENSE`); its
model is under it too, and Silero VAD's is MIT.

From [dkaraush/tinyasr](https://github.com/dkaraush/tinyasr) at commit
`82df8aaa266baacd80f54f80459028dd24e55b31`: its `src/`, `Cargo.toml` and
`LICENSE`, unchanged. `git rev-parse HEAD:native/speech/vendor/tinyasr/src`
gives upstream's own tree, `7a3514990bcfe15cdc9cb7c1258243d386782dde`.

Why a copy:

- crates.io has 0.1.0 under GPL-3.0, older than this commit
  ([issue 106](https://github.com/dkaraush/tinyasr/issues/106)).
- As a git dependency it would bring the repository's models, about 1.3 GB, to
  every build.

To move to a newer commit: copy the three over, write the new commit and tree
here, and hear the recordings of TESTING.md, "The speech
program", again. The models are pinned apart, in
[get::hear_parts](../src/get.rs).
