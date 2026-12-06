// SPDX-License-Identifier: GPL-3.0-or-later
//
// Command line smoke test of the writing-help engine (writer_engine.h), run on an emulator or phone over adb.
// Not part of the APK: built only with -DBOOBOARD_WRITER_SMOKE=ON. Uses test sentences only.
//
//   writer_smoke <model.gguf> [threads] [context]
//
// The prompt format is ChatML with an empty think block (Qwen3.5). Exit code 0 when every check passes.

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <thread>

#include "writer_engine.h"

using booboard::WriterEngine;
using booboard::WriterRequest;
using booboard::WriterResult;

namespace {

int g_failed = 0;

void check(bool ok, const char* what) {
    std::printf("  [%s] %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) ++g_failed;
}

const char* name_of(WriterResult r) {
    switch (r) {
        case WriterResult::Ok: return "OK";
        case WriterResult::Cancelled: return "CANCELLED";
        default: return "ERROR";
    }
}

// About 300 tokens: instructions plus a few worked examples, ending where the user's text starts.
std::string fix_prefix() {
    std::string s =
        "<|im_start|>system\n"
        "You are a careful proofreader inside a phone keyboard. The user sends one piece of text inside <text> tags. "
        "Return only the corrected text, nothing else: no quotes, no comments, no tags, no explanation.\n"
        "Rules:\n"
        "1. Fix spelling, grammar, capital letters and punctuation.\n"
        "2. Keep the meaning, the tone, the language and the person of the sentence.\n"
        "3. Do not add new information and do not shorten the text.\n"
        "4. Keep emoji, names, numbers and slang that is clearly intended.\n"
        "5. If the text is already correct, return it unchanged.\n"
        "6. Never answer questions that are in the text; only correct them.\n"
        "Examples:\n"
        "<text>i cant find my keys anywere</text> -> I can't find my keys anywhere.\n"
        "<text>were going to the park tomorow if its not raining</text> -> We're going to the park tomorrow if it's not raining.\n"
        "<text>their is a problem with the printer again</text> -> There is a problem with the printer again.\n"
        "<text>can you send me the adress please</text> -> Can you send me the address, please?\n"
        "<text>he dont know what to do</text> -> He doesn't know what to do.\n"
        "<text>Thanks a lot, see you at 5!</text> -> Thanks a lot, see you at 5!\n"
        "<text>me and him was late for the bus</text> -> He and I were late for the bus.\n"
        "<text>what time does the shop opens</text> -> What time does the shop open?\n"
        "<|im_end|>\n"
        "<|im_start|>user\n";
    return s;
}

// A second and a third prefix of about the same size, as a rewrite request and some other request would have.
std::string rewrite_prefix() {
    return
        "<|im_start|>system\n"
        "You rewrite short messages written on a phone keyboard. The user sends one message inside <text> tags. "
        "Return only the rewritten message, nothing else: no quotes, no comments, no tags, no explanation.\n"
        "Rules:\n"
        "1. Make the message sound friendly and polite.\n"
        "2. Keep the meaning, the language and the person of the message.\n"
        "3. Do not add new information.\n"
        "Examples:\n"
        "<text>send me the file now</text> -> Could you please send me the file when you have a moment?\n"
        "<text>you are late again</text> -> I noticed you are running a bit late, is everything okay?\n"
        "<text>no i dont want that</text> -> Thanks for offering, but I would rather not.\n"
        "<text>call me back</text> -> Could you call me back when you get a chance?\n"
        "<|im_end|>\n"
        "<|im_start|>user\n";
}

std::string third_prefix() {
    return
        "<|im_start|>system\n"
        "You shorten text from a phone keyboard. The user sends one piece of text inside <text> tags. "
        "Return only a shorter version with the same meaning, nothing else.\n"
        "Examples:\n"
        "<text>I was wondering if you might possibly be able to come over tomorrow afternoon</text> -> Can you come over tomorrow afternoon?\n"
        "<text>Thank you so much for everything that you did for us yesterday</text> -> Thanks for yesterday!\n"
        "<|im_end|>\n"
        "<|im_start|>user\n";
}

std::string fix_prompt(const std::string& text) {
    return "<text>" + text + "</text><|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n";
}

std::string chat_prompt(const std::string& instruction) {
    return instruction + "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n";
}

void report(const char* label, WriterEngine& e, WriterResult r) {
    const auto& st = e.stats();
    const double first_ms = st.prefix_ms + st.prompt_ms;
    const double tps = st.decode_ms > 0 ? st.generated_tokens * 1000.0 / st.decode_ms : 0.0;
    std::printf("%s: %s, prefix %d tok (%s) %.0f ms, prompt %d tok %.0f ms, prefill total %.0f ms, "
                "generated %d tok in %.0f ms (%.1f tok/s)\n",
                label, name_of(r), st.prefix_tokens, st.prefix_reused ? "cached" : "evaluated", st.prefix_ms,
                st.prompt_tokens, st.prompt_ms, first_ms, st.generated_tokens, st.decode_ms, tps);
    std::printf("  text: [%s]\n", e.last_text().c_str());
}

}  // namespace

int main(int argc, char** argv) {
    if (argc < 2) {
        std::fprintf(stderr, "usage: %s <model.gguf> [threads] [context]\n", argv[0]);
        return 2;
    }
    const int threads = argc > 2 ? std::atoi(argv[2]) : 4;
    const int context = argc > 3 ? std::atoi(argv[3]) : 2048;

    auto t0 = std::chrono::steady_clock::now();
    auto engine = WriterEngine::load(argv[1], threads, context);
    if (!engine) {
        std::printf("load failed: %s\n", booboard::writer_last_error().c_str());
        return 1;
    }
    std::printf("loaded in %.0f ms, %d threads, context %d\n",
                std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count(), threads,
                engine->context_size());

    WriterRequest rq;
    rq.max_tokens = 64;
    rq.cache_prefix = fix_prefix();

    std::printf("\n(a) fix generation, prefix reuse\n");
    rq.prompt = fix_prompt("she dont like coffee");
    WriterResult r1 = engine->generate(rq);
    report("call 1 (empty cache)", *engine, r1);
    const double first_prefill = engine->stats().prefix_ms + engine->stats().prompt_ms;
    check(r1 == WriterResult::Ok && !engine->stats().prefix_reused, "first call evaluates the prefix");
    check(engine->stats().prefix_tokens >= 250, "prefix is about 300 tokens");
    std::printf("  prefix cache: state copy of the prefix (%s model), %zu kept, %.1f MB\n",
                engine->uses_state_snapshot() ? "recurrent/hybrid" : "attention-only", engine->cached_prefix_count(),
                engine->state_snapshot_bytes() / 1048576.0);

    rq.prompt = fix_prompt("their going to the shop tomorow");
    WriterResult r2 = engine->generate(rq);
    report("call 2 (same prefix)", *engine, r2);
    const std::string cached_text = engine->last_text();
    const double second_prefill = engine->stats().prefix_ms + engine->stats().prompt_ms;
    check(r2 == WriterResult::Ok && engine->stats().prefix_reused, "second call reuses the prefix");
    check(second_prefill * 3 < first_prefill, "second prefill is much faster than the first");
    std::printf("  prefill: first %.0f ms, second %.0f ms\n", first_prefill, second_prefill);

    // Same sentence with the prefix rebuilt from scratch must give the same text as the cached run. Two other
    // prefixes push the fix prefix out of the cache (it keeps the two most recently used).
    WriterRequest other = rq;
    other.cache_prefix = fix_prefix() + " ";
    other.prompt = fix_prompt("hello");
    engine->generate(other);
    other.cache_prefix = fix_prefix() + "  ";
    engine->generate(other);
    WriterResult r3 = engine->generate(rq);
    report("call 3 (rebuilt prefix)", *engine, r3);
    check(!engine->stats().prefix_reused, "a prefix that was pushed out of the cache is evaluated again");
    check(engine->last_text() == cached_text, "cached and uncached runs give the same text");

    std::printf("\n(b) stopAtNewline\n");
    WriterRequest nl;
    nl.max_tokens = 80;
    nl.cache_prefix = "<|im_start|>system\nYou are a helpful assistant.<|im_end|>\n<|im_start|>user\n";
    nl.prompt = chat_prompt("List three fruits, one per line, no numbering.");
    WriterResult b1 = engine->generate(nl);
    report("stopAtNewline=false", *engine, b1);
    check(engine->last_text().find('\n') != std::string::npos, "without the stop the text has several lines");
    nl.stop_at_newline = true;
    WriterResult b2 = engine->generate(nl);
    report("stopAtNewline=true", *engine, b2);
    check(b2 == WriterResult::Ok && engine->last_text().find('\n') == std::string::npos &&
              !engine->last_text().empty(),
          "with the stop the text is the first line only");

    std::printf("\n(c) cancel from another thread\n");
    WriterRequest cancel_rq;
    cancel_rq.max_tokens = 400;
    cancel_rq.cache_prefix = nl.cache_prefix;
    cancel_rq.prompt = chat_prompt("Write a very long story about a cat who learns to fly.");
    std::thread canceller([&] {
        std::this_thread::sleep_for(std::chrono::milliseconds(700));
        engine->cancel();
    });
    auto c0 = std::chrono::steady_clock::now();
    WriterResult c1 = engine->generate(cancel_rq);
    const double c_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - c0).count();
    canceller.join();
    report("cancelled after 700 ms", *engine, c1);
    std::printf("  returned %.0f ms after the start\n", c_ms);
    check(c1 == WriterResult::Cancelled && engine->stats().generated_tokens < 400 && c_ms < 1500,
          "cancel stops generation promptly with a partial text");
    WriterResult c2 = engine->generate(nl);
    report("call after cancel", *engine, c2);
    check(c2 == WriterResult::Ok && !engine->last_text().empty(), "the engine still works after a cancel");

    std::printf("\n(d) temperature and seed\n");
    WriterRequest t;
    t.max_tokens = 40;
    t.temperature = 0.9f;
    t.cache_prefix = nl.cache_prefix;
    t.prompt = chat_prompt("Write one short sentence about tea.");
    t.seed = 1;
    engine->generate(t);
    const std::string s1 = engine->last_text();
    std::printf("seed 1: [%s]\n", s1.c_str());
    t.seed = 2;
    engine->generate(t);
    const std::string s2 = engine->last_text();
    std::printf("seed 2: [%s]\n", s2.c_str());
    t.seed = 1;
    engine->generate(t);
    const std::string s1b = engine->last_text();
    std::printf("seed 1 again: [%s]\n", s1b.c_str());
    check(s1 != s2, "two seeds give different text");
    check(s1 == s1b, "the same seed gives the same text");

    std::printf("\n(e) context overflow\n");
    WriterRequest big;
    big.cache_prefix = fix_prefix();
    big.prompt = fix_prompt("she dont like coffee");
    big.max_tokens = context;  // prefix + prompt + max_tokens cannot fit
    rq.prompt = fix_prompt("she dont like coffee");
    engine->generate(rq);  // primes the cache with the fix prefix
    WriterResult e1 = engine->generate(big);
    const std::string err = booboard::writer_last_error();
    std::printf("result %s, lastError [%s]\n", name_of(e1), err.c_str());
    check(e1 == WriterResult::Error && err == "too_long", "too long gives ERROR with lastError too_long");
    WriterResult e2 = engine->generate(rq);
    report("call after too_long", *engine, e2);
    check(e2 == WriterResult::Ok && engine->stats().prefix_reused, "the cached prefix survives a rejected call");

    std::printf("\n(f) two remembered prefixes (fix = A, rewrite = B, third = C), as in one writing-help press\n");
    {
        const std::string pa = fix_prefix(), pb = rewrite_prefix(), pc = third_prefix();
        WriterRequest q;
        q.max_tokens = 48;
        q.stop_at_newline = true;
        auto run = [&](const char* label, const std::string& prefix, const std::string& prompt) {
            q.cache_prefix = prefix;
            q.prompt = prompt;
            WriterResult r = engine->generate(q);
            report(label, *engine, r);
            std::printf("  cached prefixes: %zu, copies %.1f MB\n", engine->cached_prefix_count(),
                        engine->state_snapshot_bytes() / 1048576.0);
            return r;
        };
        const std::string pa_prompt = fix_prompt("she dont like coffee");
        const std::string pb_prompt = fix_prompt("give me the report");

        // Start from a cache without A and B: other prefixes push out everything older.
        run("warm-up 1", pc, fix_prompt("hello there"));
        run("warm-up 2", pc + " ", fix_prompt("hello there"));
        run("warm-up 3", pc + "  ", fix_prompt("hello there"));

        WriterResult f1 = run("A (fix)", pa, pa_prompt);
        const std::string a_text = engine->last_text();
        check(f1 == WriterResult::Ok && !engine->stats().prefix_reused, "A is evaluated the first time");
        WriterResult f2 = run("B (rewrite)", pb, pb_prompt);
        const std::string b_text = engine->last_text();
        check(f2 == WriterResult::Ok && !engine->stats().prefix_reused, "B is evaluated the first time");
        WriterResult f3 = run("B again", pb, pb_prompt);
        check(f3 == WriterResult::Ok && engine->stats().prefix_reused, "B is reused right after");
        check(engine->last_text() == b_text, "B restored from the cache gives the same text");

        // Raw continuation with an empty prefix (the finish requests).
        q.max_tokens = 6;
        q.stop_at_newline = false;
        WriterResult f4 = run("empty prefix", "", "The capital of France is");
        check(f4 == WriterResult::Ok && !engine->stats().prefix_reused && engine->stats().prefix_tokens == 0 &&
                  !engine->last_text().empty(),
              "an empty prefix works and is not a cache hit");
        check(engine->cached_prefix_count() == 2, "the empty prefix did not drop the remembered prefixes");
        q.max_tokens = 48;
        q.stop_at_newline = true;

        WriterResult f5 = run("A after empty", pa, pa_prompt);
        check(f5 == WriterResult::Ok && engine->stats().prefix_reused, "A is reused after the empty prefix");
        check(engine->last_text() == a_text, "A restored from the cache gives the same text as evaluated");
        WriterResult f6 = run("B after A", pb, pb_prompt);
        check(f6 == WriterResult::Ok && engine->stats().prefix_reused, "B is reused after A");
        check(engine->last_text() == b_text, "B restored after A gives the same text again");

        // Now B is the most recent and A the least recent: C evicts A.
        WriterResult f7 = run("C (third)", pc, fix_prompt("hello there"));
        check(f7 == WriterResult::Ok && !engine->stats().prefix_reused && engine->cached_prefix_count() == 2,
              "C is evaluated and the cache stays at two");
        WriterResult f8 = run("B after C", pb, pb_prompt);
        check(f8 == WriterResult::Ok && engine->stats().prefix_reused, "B (more recent than A) survived C");
        // Order is now B, C: A is evaluated again and evicts C.
        WriterResult f9 = run("A after C", pa, pa_prompt);
        check(f9 == WriterResult::Ok && !engine->stats().prefix_reused, "A (least recently used) was evicted by C");
        check(engine->last_text() == a_text, "A evaluated again gives the same text as the first time");
        WriterResult f10 = run("C after A", pc, fix_prompt("hello there"));
        check(f10 == WriterResult::Ok && !engine->stats().prefix_reused, "C was evicted by A in turn");

        // Cancel in the middle of a long prefix: that prefix must not be remembered.
        const std::string long_prefix = pa + pb + pa;
        q.cache_prefix = long_prefix;
        q.prompt = pa_prompt;
        std::thread stopper([&] {
            std::this_thread::sleep_for(std::chrono::milliseconds(150));
            engine->cancel();
        });
        WriterResult f11 = engine->generate(q);
        stopper.join();
        report("long prefix cancelled", *engine, f11);
        if (f11 == WriterResult::Cancelled && engine->stats().generated_tokens == 0) {
            WriterResult f12 = run("long prefix again", long_prefix, pa_prompt);
            check(f12 == WriterResult::Ok && !engine->stats().prefix_reused,
                  "a prefix cancelled half way is not remembered");
        } else {
            std::printf("  (the long prefix finished before the cancel, half-way check skipped)\n");
        }
        WriterResult f13 = run("A after cancel", pa, pa_prompt);
        check(f13 == WriterResult::Ok && !engine->last_text().empty(), "the engine still works after the cancel");
    }

    std::printf("\n%s (%d failed)\n", g_failed == 0 ? "ALL PASSED" : "FAILED", g_failed);
    return g_failed == 0 ? 0 : 1;
}
