# third_party

## llama.cpp (writing help)

llama.cpp (MIT) runs the writing-help model (`libbooboard_writer.so`, built by `android/app/src/main/cpp/writer.cmake`,
arm64-v8a and x86_64 only, opt-in with `-P booboardWriter=true`). The library has no network code: curl, OpenSSL, the
server, RPC and every GPU backend are off, and the app must never gain the INTERNET permission.

**Version:** release `b12921`, commit `08dc1cea9e96f2f6fab5ba0dcb29d5f2b802090d` (`08dc1ce`), upstream
`ggml-org/llama.cpp` (since 1.9.1; until 1.9.0 it was `b10715` / `92cedc8` from the unsloth fork). The newer version
is needed for current small models and builds the engine without changes.

**Where it comes from today:** it is NOT in this repository and NOT a submodule yet. The build uses a local shallow
clone of the upstream tag (`git clone --depth 1 --branch b12921 https://github.com/ggml-org/llama.cpp <folder>`), in a
local folder such as `<home>/.booboard/tools/llama.cpp-b12921`. Its path is passed to Gradle as an absolute path:

    cd android
    ./gradlew assembleFossDebug -P booboardWriter=true -P booboardLlamaDir=<absolute path to llama.cpp>

CMake gets it as `BOOBOARD_LLAMA_DIR` and stops with a clear message when the path is missing. Never build inside that
directory (treat it as read-only): the build writes only to the Gradle build tree.

**TODO (needs network, the owner must approve):** pin llama.cpp as a git submodule `third_party/llama.cpp` at the
upstream tag `b12921` (`https://github.com/ggml-org/llama.cpp`, commit `08dc1ce`), then make `booboardLlamaDir` default to that submodule, and add the licence to
`THIRD_PARTY_NOTICES.md`.

**How it is built:** llama.cpp is built with `ExternalProject_Add` (its own configure and build with the same NDK
toolchain, ABI, platform, STL and generator, always `Release`) into static libraries that `booboard_writer` links.
arm64-v8a is compiled with `-march=armv8.2-a+dotprod` (open question: ARMv8.0-only phones, before about 2018,
would fault on those instructions and need a baseline fallback). x86_64 uses llama.cpp's defaults.

**Smoke test (not in the APK):** `-DBOOBOARD_WRITER_SMOKE=ON` also builds `writer_smoke`, a command line program that
runs the engine directly (prefix cache, stop at newline, cancel, seeds, too-long). Build it with the SDK's CMake and
the NDK toolchain (`-DANDROID_ABI=x86_64 -DBOOBOARD_WRITER=ON`), push it with a GGUF model to
`/data/local/tmp/writer-test/` and run `./writer_smoke <model.gguf> 4 2048`.

**Updating:** read `include/llama.h` again (the C API changes often: this version uses `llama_model_load_from_file`
with `load_mode`, `llama_memory_*`, `llama_state_seq_*`), fix `writer_engine.cpp`, run the smoke test on an emulator and
repeat the network-symbol check on `libbooboard_writer.so` (no socket, connect, getaddrinfo, SSL, curl, http).
