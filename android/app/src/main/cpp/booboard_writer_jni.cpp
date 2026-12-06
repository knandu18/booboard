// SPDX-License-Identifier: GPL-3.0-or-later
//
// JNI bridge between app.booboard.keyboard.writer.LlamaNative and the writing-help engine (writer_engine.h). Thin
// on purpose: the logic lives in writer_engine.cpp. No network code. Prompts and output are never logged.
// One INFO line per load and per request with numbers only (token counts, milliseconds), so phone speeds can be
// read with `adb logcat -s BooBoardWriter`. Native logging is not removed by R8, so release builds keep it.

#include <android/log.h>
#include <jni.h>

#include <chrono>
#include <cstdint>
#include <string>

#include "writer_engine.h"

namespace {

using booboard::WriterEngine;
using booboard::WriterRequest;
using booboard::WriterResult;

// JNI's "modified UTF-8" mangles emoji, so strings are converted to and from UTF-16 by hand.
std::string to_utf8(JNIEnv* env, jstring value) {
    std::string out;
    if (!value) return out;
    const jsize length = env->GetStringLength(value);
    const jchar* chars = env->GetStringChars(value, nullptr);
    if (!chars) return out;
    out.reserve(static_cast<size_t>(length) * 3);
    for (jsize i = 0; i < length; ++i) {
        uint32_t cp = chars[i];
        if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < length && chars[i + 1] >= 0xDC00 && chars[i + 1] <= 0xDFFF) {
            cp = 0x10000 + ((cp - 0xD800) << 10) + (chars[i + 1] - 0xDC00);
            ++i;
        } else if (cp >= 0xD800 && cp <= 0xDFFF) {
            cp = 0xFFFD;  // lone surrogate
        }
        if (cp < 0x80) {
            out.push_back(static_cast<char>(cp));
        } else if (cp < 0x800) {
            out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else if (cp < 0x10000) {
            out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else {
            out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
    }
    env->ReleaseStringChars(value, chars);
    return out;
}

// The engine only returns well-formed UTF-8 (whole characters), so this decoder never sees invalid input.
jstring from_utf8(JNIEnv* env, const std::string& text) {
    std::u16string utf16;
    utf16.reserve(text.size());
    const size_t n = text.size();
    size_t i = 0;
    while (i < n) {
        const unsigned char c = static_cast<unsigned char>(text[i]);
        uint32_t cp;
        size_t len;
        if (c < 0x80) { cp = c; len = 1; }
        else if (c < 0xE0) { cp = c & 0x1F; len = 2; }
        else if (c < 0xF0) { cp = c & 0x0F; len = 3; }
        else { cp = c & 0x07; len = 4; }
        if (i + len > n) break;
        for (size_t k = 1; k < len; ++k) cp = (cp << 6) | (static_cast<unsigned char>(text[i + k]) & 0x3F);
        i += len;
        if (cp >= 0x10000) {
            cp -= 0x10000;
            utf16.push_back(static_cast<char16_t>(0xD800 + (cp >> 10)));
            utf16.push_back(static_cast<char16_t>(0xDC00 + (cp & 0x3FF)));
        } else {
            utf16.push_back(static_cast<char16_t>(cp));
        }
    }
    return env->NewString(reinterpret_cast<const jchar*>(utf16.data()), static_cast<jsize>(utf16.size()));
}

WriterEngine* engine_of(jlong handle) { return reinterpret_cast<WriterEngine*>(static_cast<intptr_t>(handle)); }

constexpr const char* kLogTag = "BooBoardWriter";

using Clock = std::chrono::steady_clock;

long ms_since(Clock::time_point t0) {
    return static_cast<long>(std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - t0).count());
}

const char* result_name(WriterResult r) {
    switch (r) {
        case WriterResult::Ok: return "ok";
        case WriterResult::Cancelled: return "stopped";
        default: return "error";
    }
}

// Numbers only: never the prompt, the output or the model path.
void log_request(const WriterEngine& engine, WriterResult result, long total_ms, int max_tokens) {
    const booboard::WriterStats& s = engine.stats();
    const double tps = s.decode_ms > 0 ? s.generated_tokens * 1000.0 / s.decode_ms : 0.0;
    __android_log_print(ANDROID_LOG_INFO, kLogTag,
                        "timing %s total=%ldms prefix=%dtok/%s/%.0fms prompt=%dtok/%.0fms gen=%d/%dtok/%.0fms "
                        "(%.1f tok/s) cache=%zu/%zuMB",
                        result_name(result), total_ms, s.prefix_tokens,
                        s.prefix_tokens == 0 ? "none" : (s.prefix_reused ? "reused" : "built"), s.prefix_ms,
                        s.prompt_tokens, s.prompt_ms, s.generated_tokens, max_tokens, s.decode_ms, tps,
                        engine.cached_prefix_count(), engine.state_snapshot_bytes() >> 20);
}

}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL Java_app_booboard_keyboard_writer_LlamaNative_nativeLoad(
        JNIEnv* env, jclass, jstring model_path, jint threads, jint context_size) {
    const auto t0 = Clock::now();
    std::unique_ptr<WriterEngine> engine = WriterEngine::load(to_utf8(env, model_path), threads, context_size);
    __android_log_print(ANDROID_LOG_INFO, kLogTag, "timing load %s %ldms threads=%d context=%d",
                        engine ? "ok" : "failed", ms_since(t0), static_cast<int>(threads),
                        static_cast<int>(context_size));
    return static_cast<jlong>(reinterpret_cast<intptr_t>(engine.release()));
}

JNIEXPORT jint JNICALL Java_app_booboard_keyboard_writer_LlamaNative_nativeGenerate(
        JNIEnv* env, jclass, jlong handle, jstring cache_prefix, jstring prompt, jint max_tokens,
        jfloat temperature, jint seed, jboolean stop_at_newline) {
    WriterEngine* engine = engine_of(handle);
    if (!engine) return static_cast<jint>(WriterResult::Error);
    WriterRequest request;
    request.cache_prefix = to_utf8(env, cache_prefix);
    request.prompt = to_utf8(env, prompt);
    request.max_tokens = max_tokens;
    request.temperature = temperature;
    request.seed = seed;
    request.stop_at_newline = stop_at_newline == JNI_TRUE;
    const auto t0 = Clock::now();
    const WriterResult result = engine->generate(request);
    log_request(*engine, result, ms_since(t0), request.max_tokens);
    return static_cast<jint>(result);
}

JNIEXPORT jstring JNICALL Java_app_booboard_keyboard_writer_LlamaNative_nativeLastText(
        JNIEnv* env, jclass, jlong handle) {
    WriterEngine* engine = engine_of(handle);
    return from_utf8(env, engine ? engine->last_text() : std::string());
}

JNIEXPORT void JNICALL Java_app_booboard_keyboard_writer_LlamaNative_nativeCancel(JNIEnv*, jclass, jlong handle) {
    if (WriterEngine* engine = engine_of(handle)) engine->cancel();
}

JNIEXPORT void JNICALL Java_app_booboard_keyboard_writer_LlamaNative_nativeFree(JNIEnv*, jclass, jlong handle) {
    delete engine_of(handle);
}

JNIEXPORT jstring JNICALL Java_app_booboard_keyboard_writer_LlamaNative_nativeLastError(JNIEnv* env, jclass) {
    return from_utf8(env, booboard::writer_last_error());
}

}  // extern "C"
