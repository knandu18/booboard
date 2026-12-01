// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing-help engine: llama.cpp (see third_party/README.md) with one model, one context and a reusable prefix.
// No network code. PRIVACY: prompts and generated text are never logged; engine log lines (WARN and above only)
// are llama.cpp's own and carry no prompt text; error codes set here are fixed strings.

#include "writer_engine.h"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <exception>
#include <fstream>
#include <mutex>

#include "llama.h"

#ifdef __ANDROID__
#include <android/log.h>
#endif

namespace booboard {

namespace {

constexpr const char* kLogTag = "BooBoardWriter";

// ---- Last error (process wide, fixed codes only) --------------------------------------------------------
std::mutex g_error_mutex;
std::string g_last_error;

void set_error(const char* code) {
    std::lock_guard<std::mutex> lock(g_error_mutex);
    g_last_error = code;
}

// ---- Engine log: WARN and above only, never prompt text -------------------------------------------------
void engine_log(ggml_log_level level, const char* text, void*) {
    static std::atomic<bool> continuing{false};
    if (level == GGML_LOG_LEVEL_CONT) {
        if (!continuing.load()) return;
    } else if (level == GGML_LOG_LEVEL_WARN || level == GGML_LOG_LEVEL_ERROR) {
        continuing.store(true);
    } else {
        continuing.store(false);
        return;
    }
    if (!text) return;
#ifdef __ANDROID__
    __android_log_write(level == GGML_LOG_LEVEL_WARN ? ANDROID_LOG_WARN : ANDROID_LOG_ERROR, kLogTag, text);
#else
    (void)kLogTag;
    std::fputs(text, stderr);
#endif
}

void init_backend_once() {
    static std::once_flag once;
    std::call_once(once, [] {
        llama_log_set(engine_log, nullptr);
        llama_backend_init();
    });
}

using Clock = std::chrono::steady_clock;

double ms_since(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}

// Text -> tokens with special tokens parsed (<|im_start|>, <s>) and no automatic BOS/EOS.
bool tokenize(const llama_vocab* vocab, const std::string& text, std::vector<llama_token>& out) {
    out.clear();
    if (text.empty()) return true;
    if (text.size() > (1u << 24)) return false;
    const int32_t length = static_cast<int32_t>(text.size());
    int32_t needed = llama_tokenize(vocab, text.data(), length, nullptr, 0, /*add_special=*/false, /*parse_special=*/true);
    if (needed == INT32_MIN) return false;
    if (needed < 0) needed = -needed;
    out.resize(static_cast<size_t>(needed));
    const int32_t got = llama_tokenize(vocab, text.data(), length, out.data(), needed, false, true);
    if (got < 0) {
        out.clear();
        return false;
    }
    out.resize(static_cast<size_t>(got));
    return true;
}

// Keeps whole UTF-8 characters only: an incomplete character at the end is dropped, invalid bytes become U+FFFD.
std::string sanitize_utf8(const std::string& in) {
    std::string out;
    out.reserve(in.size());
    const size_t n = in.size();
    size_t i = 0;
    while (i < n) {
        const unsigned char c = static_cast<unsigned char>(in[i]);
        size_t len = 0;
        if (c < 0x80) len = 1;
        else if (c >= 0xC2 && c <= 0xDF) len = 2;
        else if (c >= 0xE0 && c <= 0xEF) len = 3;
        else if (c >= 0xF0 && c <= 0xF4) len = 4;
        if (len == 0) {
            out += "\xEF\xBF\xBD";
            ++i;
            continue;
        }
        if (i + len > n) {
            // Incomplete at the end: drop it when what is there so far could still become a valid character.
            bool prefix_ok = true;
            for (size_t k = 1; i + k < n; ++k) {
                if ((static_cast<unsigned char>(in[i + k]) & 0xC0) != 0x80) prefix_ok = false;
            }
            if (prefix_ok) break;
            out += "\xEF\xBF\xBD";
            ++i;
            continue;
        }
        bool ok = true;
        for (size_t k = 1; k < len; ++k) {
            if ((static_cast<unsigned char>(in[i + k]) & 0xC0) != 0x80) ok = false;
        }
        if (ok && len == 3) {
            const unsigned char c1 = static_cast<unsigned char>(in[i + 1]);
            if ((c == 0xE0 && c1 < 0xA0) || (c == 0xED && c1 >= 0xA0)) ok = false;  // overlong, surrogate
        }
        if (ok && len == 4) {
            const unsigned char c1 = static_cast<unsigned char>(in[i + 1]);
            if ((c == 0xF0 && c1 < 0x90) || (c == 0xF4 && c1 >= 0x90)) ok = false;  // overlong, > U+10FFFF
        }
        if (!ok) {
            out += "\xEF\xBF\xBD";
            ++i;
            continue;
        }
        out.append(in, i, len);
        i += len;
    }
    return out;
}

struct SamplerDeleter {
    void operator()(llama_sampler* s) const { if (s) llama_sampler_free(s); }
};

enum class DecodeState { Ok, Cancelled, Failed };

}  // namespace

// ---- Engine internals -----------------------------------------------------------------------------------
struct WriterEngine::Impl {
    llama_model* model = nullptr;
    llama_context* ctx = nullptr;
    const llama_vocab* vocab = nullptr;
    llama_memory_t mem = nullptr;
    int n_ctx = 0;
    int n_batch = 0;

    // Models with recurrent state (Mamba, and hybrids with linear attention such as Qwen3.5) cannot trim their
    // state back to the end of the prefix. For those, a copy of the sequence state taken right after the prefix is
    // kept in memory and restored for the next call. Plain attention models just trim the KV cache.
    bool use_snapshot = false;

    std::vector<llama_token> cached_prefix;
    bool prefix_valid = false;
    std::vector<uint8_t> snapshot;

    ~Impl() {
        if (ctx) llama_free(ctx);
        if (model) llama_model_free(model);
    }

    // Decodes tokens[begin, end) in chunks of n_batch; only the last token's logits are requested.
    DecodeState decode_range(const std::vector<llama_token>& tokens, size_t begin, size_t end,
                             const std::atomic<bool>& cancel) {
        size_t at = begin;
        while (at < end) {
            if (cancel.load()) return DecodeState::Cancelled;
            const size_t count = std::min<size_t>(static_cast<size_t>(n_batch), end - at);
            llama_batch batch = llama_batch_get_one(const_cast<llama_token*>(tokens.data()) + at,
                                                    static_cast<int32_t>(count));
            const int32_t rc = llama_decode(ctx, batch);
            if (rc == 2 || cancel.load()) return DecodeState::Cancelled;
            if (rc != 0) return DecodeState::Failed;
            at += count;
        }
        return DecodeState::Ok;
    }

    void invalidate_prefix() {
        prefix_valid = false;
        cached_prefix.clear();
        snapshot.clear();
    }

    // Brings the memory to "exactly the prefix evaluated". True when the cached prefix could be reused.
    bool reuse_prefix(const std::vector<llama_token>& prefix) {
        if (prefix.empty() || !prefix_valid || cached_prefix != prefix) return false;
        const llama_pos last = static_cast<llama_pos>(prefix.size()) - 1;
        if (use_snapshot) {
            llama_memory_clear(mem, true);
            if (snapshot.empty() || llama_state_seq_set_data(ctx, snapshot.data(), snapshot.size(), 0) == 0) return false;
        } else {
            if (!llama_memory_seq_rm(mem, 0, last + 1, -1)) return false;
        }
        return llama_memory_seq_pos_max(mem, 0) == last;
    }

    void store_snapshot() {
        snapshot.clear();
        const size_t size = llama_state_seq_get_size(ctx, 0);
        if (size == 0) return;
        snapshot.resize(size);
        if (llama_state_seq_get_data(ctx, snapshot.data(), snapshot.size(), 0) != size) snapshot.clear();
    }
};

WriterEngine::WriterEngine(std::unique_ptr<Impl> impl) : impl_(std::move(impl)) {}

WriterEngine::~WriterEngine() = default;

int WriterEngine::context_size() const { return impl_ ? impl_->n_ctx : 0; }

bool WriterEngine::uses_state_snapshot() const { return impl_ && impl_->use_snapshot; }

size_t WriterEngine::state_snapshot_bytes() const { return impl_ ? impl_->snapshot.size() : 0; }

std::unique_ptr<WriterEngine> WriterEngine::load(const std::string& model_path, int threads, int context_size) {
    set_error("");
    try {
        if (context_size <= 0 || context_size > (1 << 20)) {
            set_error("bad_context_size");
            return nullptr;
        }
        {
            std::ifstream probe(model_path, std::ios::binary);
            if (!probe.good()) {
                set_error("model_missing");
                return nullptr;
            }
        }
        init_backend_once();

        auto impl = std::make_unique<Impl>();
        std::unique_ptr<WriterEngine> engine(new WriterEngine(std::move(impl)));
        Impl& in = *engine->impl_;

        llama_model_params mp = llama_model_default_params();
        mp.n_gpu_layers = 0;
        mp.load_mode = LLAMA_LOAD_MODE_MMAP;
        in.model = llama_model_load_from_file(model_path.c_str(), mp);
        if (!in.model) {
            set_error("model_open_failed");
            return nullptr;
        }
        in.vocab = llama_model_get_vocab(in.model);

        llama_context_params cp = llama_context_default_params();
        cp.n_ctx = static_cast<uint32_t>(context_size);
        cp.n_batch = static_cast<uint32_t>(std::min(context_size, 512));
        cp.n_ubatch = cp.n_batch;
        cp.n_seq_max = 1;
        cp.n_threads = std::max(1, threads);
        cp.n_threads_batch = cp.n_threads;
        cp.no_perf = true;
        cp.abort_callback = [](void* data) { return static_cast<std::atomic<bool>*>(data)->load(); };
        cp.abort_callback_data = &engine->cancel_;
        in.ctx = llama_init_from_model(in.model, cp);
        if (!in.ctx) {
            set_error("context_failed");
            return nullptr;
        }
        in.mem = llama_get_memory(in.ctx);
        in.n_ctx = static_cast<int>(llama_n_ctx(in.ctx));
        in.n_batch = static_cast<int>(cp.n_batch);
        in.use_snapshot = llama_model_is_recurrent(in.model) || llama_model_is_hybrid(in.model);
        if (!in.mem) {
            set_error("context_failed");
            return nullptr;
        }
        return engine;
    } catch (const std::exception&) {
        set_error("out_of_memory");
        return nullptr;
    } catch (...) {
        set_error("load_failed");
        return nullptr;
    }
}

WriterResult WriterEngine::generate(const WriterRequest& rq) {
    Impl& in = *impl_;
    cancel_.store(false);
    text_.clear();
    stats_ = WriterStats();
    set_error("");
    try {
        if (rq.max_tokens <= 0) {
            set_error("bad_argument");
            return WriterResult::Error;
        }
        std::vector<llama_token> prefix, prompt;
        if (!tokenize(in.vocab, rq.cache_prefix, prefix) || !tokenize(in.vocab, rq.prompt, prompt)) {
            set_error("tokenize_failed");
            return WriterResult::Error;
        }
        if (prompt.empty()) {
            set_error("empty_prompt");
            return WriterResult::Error;
        }
        if (prefix.size() + prompt.size() + static_cast<size_t>(rq.max_tokens) > static_cast<size_t>(in.n_ctx)) {
            set_error("too_long");
            return WriterResult::Error;
        }
        stats_.prefix_tokens = static_cast<int>(prefix.size());
        stats_.prompt_tokens = static_cast<int>(prompt.size());

        // 1. The prefix: reuse it, or evaluate it (and remember it).
        auto t0 = Clock::now();
        if (in.reuse_prefix(prefix)) {
            stats_.prefix_reused = true;
        } else {
            in.invalidate_prefix();
            llama_memory_clear(in.mem, true);
            if (!prefix.empty()) {
                const DecodeState st = in.decode_range(prefix, 0, prefix.size(), cancel_);
                if (st == DecodeState::Cancelled) return WriterResult::Cancelled;
                if (st == DecodeState::Failed) {
                    set_error("decode_failed");
                    return WriterResult::Error;
                }
                if (in.use_snapshot) in.store_snapshot();
                if (!in.use_snapshot || !in.snapshot.empty()) {
                    in.cached_prefix = prefix;
                    in.prefix_valid = true;
                }
            }
        }
        stats_.prefix_ms = ms_since(t0);

        // 2. The prompt.
        t0 = Clock::now();
        {
            const DecodeState st = in.decode_range(prompt, 0, prompt.size(), cancel_);
            if (st == DecodeState::Cancelled) return WriterResult::Cancelled;
            if (st == DecodeState::Failed) {
                in.invalidate_prefix();
                set_error("decode_failed");
                return WriterResult::Error;
            }
        }
        stats_.prompt_ms = ms_since(t0);

        // 3. Generation.
        std::unique_ptr<llama_sampler, SamplerDeleter> sampler(llama_sampler_chain_init(llama_sampler_chain_default_params()));
        if (!sampler) {
            set_error("sampler_failed");
            return WriterResult::Error;
        }
        if (rq.temperature <= 0.0f) {
            llama_sampler_chain_add(sampler.get(), llama_sampler_init_greedy());
        } else {
            llama_sampler_chain_add(sampler.get(), llama_sampler_init_top_k(20));
            llama_sampler_chain_add(sampler.get(), llama_sampler_init_top_p(0.95f, 1));
            llama_sampler_chain_add(sampler.get(), llama_sampler_init_temp(rq.temperature));
            llama_sampler_chain_add(sampler.get(), llama_sampler_init_dist(static_cast<uint32_t>(rq.seed)));
        }

        t0 = Clock::now();
        WriterResult result = WriterResult::Ok;
        std::string raw;
        char piece[256];
        while (stats_.generated_tokens < rq.max_tokens) {
            if (cancel_.load()) {
                result = WriterResult::Cancelled;
                break;
            }
            const llama_token token = llama_sampler_sample(sampler.get(), in.ctx, -1);
            if (llama_vocab_is_eog(in.vocab, token)) break;
            ++stats_.generated_tokens;

            int32_t n = llama_token_to_piece(in.vocab, token, piece, sizeof(piece), 0, /*special=*/false);
            std::string big;
            const char* text = piece;
            if (n < 0) {
                big.resize(static_cast<size_t>(-n));
                n = llama_token_to_piece(in.vocab, token, &big[0], static_cast<int32_t>(big.size()), 0, false);
                text = big.data();
            }
            if (n < 0) n = 0;
            if (rq.stop_at_newline) {
                const void* nl = n > 0 ? std::memchr(text, '\n', static_cast<size_t>(n)) : nullptr;
                if (nl) {
                    raw.append(text, static_cast<size_t>(static_cast<const char*>(nl) - text));
                    if (!raw.empty() && raw.back() == '\r') raw.pop_back();
                    break;
                }
            }
            raw.append(text, static_cast<size_t>(n));
            if (stats_.generated_tokens >= rq.max_tokens) break;

            llama_token next = token;
            llama_batch batch = llama_batch_get_one(&next, 1);
            const int32_t rc = llama_decode(in.ctx, batch);
            if (rc == 2 || cancel_.load()) {
                result = WriterResult::Cancelled;
                break;
            }
            if (rc != 0) {
                in.invalidate_prefix();
                set_error("decode_failed");
                result = WriterResult::Error;
                break;
            }
        }
        stats_.decode_ms = ms_since(t0);
        text_ = sanitize_utf8(raw);
        return result;
    } catch (const std::exception&) {
        in.invalidate_prefix();
        set_error("out_of_memory");
        return WriterResult::Error;
    } catch (...) {
        in.invalidate_prefix();
        set_error("generate_failed");
        return WriterResult::Error;
    }
}

std::string writer_last_error() {
    std::lock_guard<std::mutex> lock(g_error_mutex);
    return g_last_error;
}

}  // namespace booboard
