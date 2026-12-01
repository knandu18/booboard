# third_party

## stable-diffusion.cpp (offline image engine)

Git submodule `third_party/stable-diffusion.cpp`, upstream `https://github.com/leejet/stable-diffusion.cpp` (MIT).
Built into the app as `libbooboard_images.so` by `android/app/src/main/cpp/CMakeLists.txt` (arm64-v8a and x86_64
only). The library has no network code; the app must never gain the INTERNET permission.

**Pinned:** tag `master-1133-52491bd`, commit `52491bd`. Its nested `ggml` submodule is pinned at `eeda9ec`.
Only `ggml` is needed; do not initialise the others (frontend, cutlass, libwebm, libwebp).

Fresh checkout:

    git submodule update --init third_party/stable-diffusion.cpp
    git -C third_party/stable-diffusion.cpp submodule update --init ggml

The submodule is marked `ignore = dirty` in `.gitmodules` because the build patches its working tree.

### Patch: `patches/sdcpp-host-headroom.patch`

`ModelManager::ensure_host_capacity` keeps 1 GB of free RAM spare before loading weights. That is fine on a desktop
but too much on a phone: on a 4 GB device the 1.7 GB model failed with "RAM weight capacity exceeded"; with the
margin at 256 MB it ran (about 1.5 GB free is needed). The patch changes that one constant to 256 MB.

CMake applies it at configure time, idempotently: `git apply --check --reverse` says it is already applied, else
`git apply --check` then `git apply`; if neither works (for example the submodule is at another commit) the
configure step fails with a message.

### Updating the engine

1. Check out the new tag in the submodule (`git -C third_party/stable-diffusion.cpp fetch --tags`, `git checkout
   <tag>`), then check out the commit its `ggml` entry points to (`git -C third_party/stable-diffusion.cpp
   submodule update --init ggml`). Commit the new submodule pointer.
2. Reset the working tree change first (`git -C third_party/stable-diffusion.cpp checkout -- .`), so the patch is
   tested on a clean tree.
3. Check the patch: `git -C third_party/stable-diffusion.cpp apply --check ../patches/sdcpp-host-headroom.patch`.
   If the code moved, redo the one-line change and regenerate the patch with `git diff` (keep the explanation lines
   at its top).
4. The C API changes between releases (this one is key based: `sd_ctx_create`, `sd_opt_set_*`,
   `sd_generate_image`). Re-read `include/stable-diffusion.h` and update `booboard_images_jni.cpp`.
5. Build both ABIs in release mode and repeat the network-symbol check on `libbooboard_images.so` (no socket,
   connect, getaddrinfo, SSL, curl, http). Update the version in `docs/waves/images.md` and
   `THIRD_PARTY_NOTICES.md`.

## llama.cpp (writing help)

llama.cpp (MIT) runs the writing-help model (`libbooboard_writer.so`, built by `android/app/src/main/cpp/writer.cmake`,
arm64-v8a and x86_64 only, opt-in with `-P booboardWriter=true`). The library has no network code: curl, OpenSSL, the
server, RPC and every GPU backend are off, and the app must never gain the INTERNET permission.

**Version:** release `b10715`, commit `92cedc8679d145902ead3f006258e8672eac11e6` (`92cedc8`).

**Where it comes from today:** it is NOT in this repository and NOT a submodule yet. The build uses a local copy, the
source tree of the unsloth fork (`unslothai/llama.cpp`, source asset `llama.cpp-source-commit-92cedc8...tar.gz`,
sha256 `0cc7f57a8456d07bf104f2a77a3d1995b6c367d0f33fca253725ec2e362439cc`) at
a local folder such as `<home>/.unsloth/llama.cpp` (no `.git` inside). Its path is passed to Gradle as an absolute path:

    cd android
    ./gradlew assembleFossDebug -P booboardWriter=true -P booboardLlamaDir=<absolute path to llama.cpp>

CMake gets it as `BOOBOARD_LLAMA_DIR` and stops with a clear message when the path is missing. Never build inside that
directory (treat it as read-only): the build writes only to the Gradle build tree.

**TODO (needs network, the owner must approve):** pin llama.cpp as a git submodule `third_party/llama.cpp` at the
upstream tag `b10715` (`https://github.com/ggml-org/llama.cpp`; check that commit `92cedc8` exists upstream, because
the local copy is the unsloth fork's), then make `booboardLlamaDir` default to that submodule, and add the licence to
`THIRD_PARTY_NOTICES.md`.

**How it is built:** stable-diffusion.cpp's ggml and llama.cpp's ggml both define a CMake target `ggml`, so llama.cpp
is built with `ExternalProject_Add` (its own configure and build with the same NDK toolchain, ABI, platform, STL and
generator, always `Release`) into static libraries that `booboard_writer` links. Images and writer can be built
together. arm64-v8a is compiled with `-march=armv8.2-a+dotprod` (open question: ARMv8.0-only phones, before about 2018,
would fault on those instructions and need a baseline fallback). x86_64 uses llama.cpp's defaults.

**Smoke test (not in the APK):** `-DBOOBOARD_WRITER_SMOKE=ON` also builds `writer_smoke`, a command line program that
runs the engine directly (prefix cache, stop at newline, cancel, seeds, too-long). Build it with the SDK's CMake and
the NDK toolchain (`-DANDROID_ABI=x86_64 -DBOOBOARD_WRITER=ON`), push it with a GGUF model to
`/data/local/tmp/writer-test/` and run `./writer_smoke <model.gguf> 4 2048`.

**Updating:** read `include/llama.h` again (the C API changes often: this version uses `llama_model_load_from_file`
with `load_mode`, `llama_memory_*`, `llama_state_seq_*`), fix `writer_engine.cpp`, run the smoke test on an emulator and
repeat the network-symbol check on `libbooboard_writer.so` (no socket, connect, getaddrinfo, SSL, curl, http).
