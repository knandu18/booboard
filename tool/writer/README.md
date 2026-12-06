# Writing help test pack (dev-signed)

`make_writer_pack.ps1` builds `writer-qwen35-2b.boopack` from local files only (no downloads) and signs it
with the **dev** pack key (`%USERPROFILE%\.booboard\keys\pack-dev.pem`; keys from a `release` folder are refused).
For debug builds and tests; a release pack needs the release key and the real licence text.

```
powershell -ExecutionPolicy Bypass -File tool\writer\make_writer_pack.ps1 [-LicenseFile ..]
```

Defaults sit under `%USERPROFILE%\.booboard\` (the GGUF and `SOURCES.txt` in `packs\download\writer`, output in
`packs\signed\dev-signed`, staging in `packs\staging\writer-qwen35-2b`); every path is a parameter.

## Pinned input

- `unsloth/Qwen3.5-2B-GGUF` at `f6d5376be1edb4d416d56da11e5397a961aca8ae`, file `Qwen3.5-2B-Q4_K_M.gguf`
  (Apache-2.0, Qwen team; sha256 `aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223`). Until 1.9.0 the
  pack was `writer-qwen35-0-8b` (`ggml-org/Qwen3.5-0.8B-GGUF`, `Qwen3.5-0.8B-Q4_0.gguf`); the 2B model fixes clearly
  more sentences (tests of 2026-12-02). The script checks the file's SHA-256 against the line in `SOURCES.txt` before it
  stages anything and stops on a mismatch.

## What is in the pack

| File | Purpose |
|---|---|
| `model.gguf` | A copy of the GGUF (about 1.28 GB). |
| `writer.json` | What the `:writer` helper process and `writerInfo` read (below). |
| `LICENSE.txt` | Licence notice with the full Apache-2.0 text (`pack-files/LICENSE.txt`). |

Manifest: id `writer-qwen35-2b` (it must match `PackStore.ID_RE`), kind `writer`, engine `llama-cpp-gguf`,
languages `en`, licence `Apache-2.0`.

### writer.json

```json
{"model":"model.gguf","template":"chatml_nothink","bos":"","name":"Qwen3.5 2B","threads":4,"context":2048}
```

| Key | Meaning |
|---|---|
| `model` | GGUF path inside the pack folder (required; no `..`, no link out of the folder). |
| `template` | Prompt format name, lower case letters, digits and `_` (required). The keyboard's Dart code builds the prompt from it; `chatml_nothink` is ChatML with an empty think block. |
| `bos` | Text every prompt starts with (for example `<s>`). Default empty. |
| `name` | Shown in settings. Default: the pack's manifest name. |
| `threads` | 1..16. Default `min(4, cores)`. |
| `context` | 256..8192 tokens. Default 2048. |

A `writer.json` that is missing, malformed or points to a missing model counts as "no writer pack" (settings show
the pack as not usable; the keyboard reports `noPack`).

## Using it

Install it like any other dev-signed pack (the debug build trusts the dev key). Writing help also needs a build with the engine
(`-P booboardWriter=true`); without it the keyboard reports `notBuilt` whatever packs are installed.
