// SPDX-License-Identifier: GPL-3.0-or-later
//
// Plain C++ API of the writing-help engine (llama.cpp behind it). No JNI, no Android types: the JNI bridge
// (booboard_writer_jni.cpp) and the desktop-free smoke test (writer_smoke.cpp) both use this header only.
// No network code. PRIVACY: prompts and generated text are never logged.

#pragma once

#include <atomic>
#include <memory>
#include <string>
#include <vector>

namespace booboard {

enum class WriterResult : int {
    Ok = 0,
    Cancelled = 1,
    Error = 2,
};

struct WriterRequest {
    std::string cache_prefix;  // evaluated once and reused while it is one of the last two used (empty: none)
    std::string prompt;        // evaluated every call, after the prefix
    int max_tokens = 0;
    float temperature = 0.0f;  // <= 0: greedy
    int seed = 0;
    bool stop_at_newline = false;
};

// Numbers about the last generate() call (no text).
struct WriterStats {
    bool prefix_reused = false;  // the prefix came from the cache (state restore)
    int prefix_tokens = 0;
    int prompt_tokens = 0;
    int generated_tokens = 0;
    double prefix_ms = 0;        // building the prefix, or restoring it from the cache
    double prompt_ms = 0;        // evaluating the prompt
    double decode_ms = 0;        // generating
};

class WriterEngine {
public:
    // Loads the GGUF model (mmap) and creates one context of `context_size` tokens. nullptr on failure;
    // writer_last_error() says why.
    static std::unique_ptr<WriterEngine> load(const std::string& model_path, int threads, int context_size);

    ~WriterEngine();
    WriterEngine(const WriterEngine&) = delete;
    WriterEngine& operator=(const WriterEngine&) = delete;

    // Not thread-safe (one call at a time per engine), except cancel().
    WriterResult generate(const WriterRequest& request);

    // Text of the last generate(): whole UTF-8 characters only, without end-of-generation tokens.
    const std::string& last_text() const { return text_; }
    const WriterStats& stats() const { return stats_; }
    int context_size() const;
    // True for models with recurrent state (Mamba, hybrids such as Qwen3.5). Informational: every prefix is
    // remembered as a state copy, for every kind of model.
    bool uses_state_snapshot() const;
    // Up to two evaluated prefixes are remembered (least recently used is dropped first); an empty prefix never
    // touches them. This is how many there are right now, and the bytes of all their copies (0 when none).
    size_t cached_prefix_count() const;
    size_t state_snapshot_bytes() const;

    // Thread-safe: stops a running generate() after the current token (or inside the current batch).
    void cancel() { cancel_.store(true); }

private:
    struct Impl;
    explicit WriterEngine(std::unique_ptr<Impl> impl);

    std::unique_ptr<Impl> impl_;
    std::atomic<bool> cancel_{false};
    std::string text_;
    WriterStats stats_;
};

// Short error code of the last failure in this process ("too_long", "model_open_failed", ...), "" if none.
// Never contains prompt or output text. Thread-safe.
std::string writer_last_error();

}  // namespace booboard
