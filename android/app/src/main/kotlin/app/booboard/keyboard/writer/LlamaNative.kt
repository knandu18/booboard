// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.writer

/**
 * JNI bridge to llama.cpp (libbooboard_writer.so, built only for arm64-v8a and x86_64, and only with
 * `-P booboardWriter=true`). Runs only inside the `:writer` helper process.
 *
 * PRIVACY: prompts and outputs are the user's text. Never log them, never write them to disk.
 *
 * Contract (shared by the native code and the Kotlin service; do not change the signatures):
 *  - One handle = one loaded model plus one context (KV cache). Not thread-safe except [nativeCancel].
 *  - [nativeGenerate] evaluates `cachePrefix + prompt`. The engine remembers the last two prefixes it
 *    evaluated on this handle (a copy of the model state right after each one); when `cachePrefix` equals one of
 *    them, that copy is restored, so only `prompt` costs time. An empty prefix keeps the remembered ones. Special tokens in the text (e.g. `<|im_start|>`, `<s>`) are parsed as
 *    special tokens. No BOS is added by the engine: callers put it in the text when the model needs one.
 *  - Generation stops at an end-of-generation token, after `maxTokens`, at the first newline when
 *    `stopAtNewline` is true (the newline is not returned), or when [nativeCancel] is called.
 *  - `temperature <= 0` means greedy. Otherwise top-k 20, top-p 0.95, then temperature, seeded with `seed`.
 */
object LlamaNative {
    const val RESULT_OK = 0
    const val RESULT_CANCELLED = 1
    const val RESULT_ERROR = 2

    /** Loads libbooboard_writer.so; false when this build or this phone's ABI has no engine. */
    fun loadLibrary(): Boolean = try {
        System.loadLibrary("booboard_writer")
        true
    } catch (e: UnsatisfiedLinkError) {
        false
    }

    /** Loads the GGUF model and creates a context of [contextSize] tokens. Returns a handle, or 0 on failure. */
    @JvmStatic external fun nativeLoad(modelPath: String, threads: Int, contextSize: Int): Long

    /**
     * Generates text. Returns RESULT_OK, RESULT_CANCELLED or RESULT_ERROR; the generated text (UTF-8, whole
     * characters only, without end-of-generation tokens) is in [nativeLastText] afterwards, also when cancelled.
     */
    @JvmStatic external fun nativeGenerate(
        handle: Long,
        cachePrefix: String,
        prompt: String,
        maxTokens: Int,
        temperature: Float,
        seed: Int,
        stopAtNewline: Boolean,
    ): Int

    /** Text produced by the last [nativeGenerate] on [handle]. */
    @JvmStatic external fun nativeLastText(handle: Long): String

    /** Thread-safe: asks the running [nativeGenerate] on [handle] to stop after the current token. */
    @JvmStatic external fun nativeCancel(handle: Long)

    /** Frees the model, the context and all native memory for [handle]. */
    @JvmStatic external fun nativeFree(handle: Long)

    /** Last error text (never contains prompt or output text), or "" if none. */
    @JvmStatic external fun nativeLastError(): String
}
