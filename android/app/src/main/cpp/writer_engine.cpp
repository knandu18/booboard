// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing-help engine: llama.cpp (see third_party/README.md) with one model, one context and a few reusable prefixes.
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

// How many evaluated prefixes are remembered (least recently used goes first). One writing-help press uses two
// different prefixes (fix, rewrite) and the finish requests use none, so two keeps every press fast after the first.
constexpr size_t kMaxPrefixSnapshots = 2;
// A copy of the state is the attention KV of the prefix plus the recurrent state (hybrid models), roughly 10 to 60 MB
// for a 2B model and a prefix of about 550 tokens. When one copy is bigger than this, only one prefix is kept.
constexpr size_t kBigSnapshotBytes = static_cast<size_t>(64) << 20;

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
    // state back to the end of a prefix, so every remembered prefix is a copy of the sequence state taken right after
    // the prefix was evaluated (llama_state_seq_get_data; it works the same for attention-only models). Restoring a
    // copy puts the memory in exactly "prefix evaluated". Every request starts by clearing the memory, so what the
    // previous request left behind (prompt, generated text, a cancel or an error half way) never matters; the copies
    // are independent bytes and stay valid.
    bool recurrent = false;

    struct PrefixCopy {
        std::vector<llama_token> tokens;
        std::vector<uint8_t> state;
    };
    // Most recently used first, at most kMaxPrefixSnapshots (one when a copy is big).
    std::vector<PrefixCopy> prefixes;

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

    // Forgets every remembered prefix (frees their memory). Used after an exception, when nothing can be trusted.
    void drop_prefixes() {
        prefixes.clear();
        prefixes.shrink_to_fit();
    }

    size_t snapshot_bytes() const {
        size_t total = 0;
        for (const PrefixCopy& p : prefixes) total += p.state.size();
        return total;
    }

    // Leaves the memory at "exactly the prefix evaluated" from a remembered copy. False when the prefix is not
    // remembered, or its copy would not load (then it is forgotten); the caller clears the memory before evaluating.
    bool reuse_prefix(const std::vector<llama_token>& prefix) {
        if (prefix.empty()) return false;
        auto it = std::find_if(prefixes.begin(), prefixes.end(),
                               [&](const PrefixCopy& p) { return p.tokens == prefix; });
        if (it == prefixes.end()) return false;
        const llama_pos last = static_cast<llama_pos>(prefix.size()) - 1;
        llama_memory_clear(mem, true);
        const bool ok = !it->state.empty() &&
                        llama_state_seq_set_data(ctx, it->state.data(), it->state.size(), 0) != 0 &&
                        llama_memory_seq_pos_max(mem, 0) == last;
        if (!ok) {
            prefixes.erase(it);
            return false;
        }
        std::rotate(prefixes.begin(), it, it + 1);  // now the most recently used
        return true;
    }

    // Remembers the prefix that was just evaluated (the memory holds exactly that). Older copies are dropped first,
    // so there are never more than the limit in memory, also while this one is being copied. Failing to copy only
    // means the prefix is evaluated again next time.
    void remember_prefix(const std::vector<llama_token>& prefix) {
        const size_t size = llama_state_seq_get_size(ctx, 0);
        if (size == 0) return;
        const size_t limit = size > kBigSnapshotBytes ? 1 : kMaxPrefixSnapshots;
        while (!prefixes.empty() && prefixes.size() >= limit) prefixes.pop_back();
        PrefixCopy copy;
        copy.state.resize(size);
        if (llama_state_seq_get_data(ctx, copy.state.data(), copy.state.size(), 0) != size) return;
        copy.tokens = prefix;
        prefixes.insert(prefixes.begin(), std::move(copy));
        // An older copy that is big: keep only the newest.
        const bool any_big = std::any_of(prefixes.begin(), prefixes.end(),
                                         [](const PrefixCopy& p) { return p.state.size() > kBigSnapshotBytes; });
        if (any_big) prefixes.resize(1);
    }
};

WriterEngine::WriterEngine(std::unique_ptr<Impl> impl) : impl_(std::move(impl)) {}

WriterEngine::~WriterEngine() = default;

int WriterEngine::context_size() const { return impl_ ? impl_->n_ctx : 0; }

bool WriterEngine::uses_state_snapshot() const { return impl_ && impl_->recurrent; }

size_t WriterEngine::state_snapshot_bytes() const { return impl_ ? impl_->snapshot_bytes() : 0; }

size_t WriterEngine::cached_prefix_count() const { return impl_ ? impl_->prefixes.size() : 0; }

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
        in.recurrent = llama_model_is_recurrent(in.model) || llama_model_is_hybrid(in.model);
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

        // 1. The prefix: restore a remembered copy, or evaluate it (and remember it). The memory is cleared in
        //    every case, so nothing from the previous request is left. An empty prefix (raw continuation) just
        //    starts at position 0 and leaves the remembered prefixes alone. A prefix that is cancelled or fails
        //    half way is never remembered.
        auto t0 = Clock::now();
        if (in.reuse_prefix(prefix)) {
            stats_.prefix_reused = true;
        } else {
            llama_memory_clear(in.mem, true);
            if (!prefix.empty()) {
                const DecodeState st = in.decode_range(prefix, 0, prefix.size(), cancel_);
                if (st == DecodeState::Cancelled) return WriterResult::Cancelled;
                if (st == DecodeState::Failed) {
                    set_error("decode_failed");
                    return WriterResult::Error;
                }
                in.remember_prefix(prefix);
            }
        }
        stats_.prefix_ms = ms_since(t0);

        // 2. The prompt.
        t0 = Clock::now();
        {
            const DecodeState st = in.decode_range(prompt, 0, prompt.size(), cancel_);
            if (st == DecodeState::Cancelled) return WriterResult::Cancelled;
            if (st == DecodeState::Failed) {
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
                set_error("decode_failed");
                result = WriterResult::Error;
                break;
            }
        }
        stats_.decode_ms = ms_since(t0);
        text_ = sanitize_utf8(raw);
        return result;
    } catch (const std::exception&) {
        in.drop_prefixes();
        set_error("out_of_memory");
        return WriterResult::Error;
    } catch (...) {
        in.drop_prefixes();
        set_error("generate_failed");
        return WriterResult::Error;
    }
}

std::string writer_last_error() {
    std::lock_guard<std::mutex> lock(g_error_mutex);
    return g_last_error;
}

}  // namespace booboard
