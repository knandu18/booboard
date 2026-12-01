// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.writer

/**
 * One generation to run. [toString] leaves the text out so it can never reach a log by accident.
 */
data class WriterJob(
    val modelPath: String,
    val threads: Int,
    val context: Int,
    val cachePrefix: String,
    val prompt: String,
    val maxTokens: Int,
    val temperature: Float,
    val seed: Int,
    val stopAtNewline: Boolean,
) {
    /** The same job with numbers the engine can take. */
    fun sanitized(): WriterJob = copy(
        threads = threads.coerceIn(1, WriterProtocol.MAX_THREADS),
        context = context.coerceIn(WriterProtocol.MIN_CONTEXT, WriterProtocol.MAX_CONTEXT),
        maxTokens = maxTokens.coerceIn(1, WriterProtocol.MAX_NEW_TOKENS),
        temperature = if (temperature.isNaN()) 0f else temperature.coerceIn(0f, 2f),
    )

    /** What the loaded model depends on; a different key means a reload. */
    val loadKey: String get() = "$modelPath|$threads|$context"

    override fun toString() = "WriterJob(maxTokens=$maxTokens, context=$context)"
}

/**
 * The language-model engine as the helper sees it. The real one is [LlamaWriterEngine] (llama.cpp over JNI);
 * JVM tests use a fake. All calls except [cancel] come from the single worker thread.
 */
interface WriterEngine {
    /** False when this phone has no engine (the native library did not load). */
    fun isAvailable(): Boolean

    /** Loads the model, replacing nothing: the caller frees first. False on failure (see [lastError]). */
    fun load(modelPath: String, threads: Int, context: Int): Boolean

    /** Runs the job. Returns [LlamaNative.RESULT_OK], RESULT_CANCELLED or RESULT_ERROR; text is in [lastText]. */
    fun generate(job: WriterJob): Int

    /** Thread-safe: asks the running [generate] to stop after the current token. */
    fun cancel()

    /** Frees the loaded model. Safe to call when nothing is loaded. */
    fun free()

    /** The text the last [generate] produced (also after a cancel), or "". */
    fun lastText(): String

    /** The engine's last error text (never the user's text), or "". */
    fun lastError(): String
}

/** The real engine: llama.cpp through [LlamaNative]. Only ever used inside the `:writer` process. */
class LlamaWriterEngine : WriterEngine {
    @Volatile private var handle = 0L
    private val available by lazy { LlamaNative.loadLibrary() }

    override fun isAvailable() = available

    override fun load(modelPath: String, threads: Int, context: Int): Boolean {
        handle = LlamaNative.nativeLoad(modelPath, threads, context)
        return handle != 0L
    }

    override fun generate(job: WriterJob): Int {
        val h = handle
        if (h == 0L) return LlamaNative.RESULT_ERROR
        return LlamaNative.nativeGenerate(
            h,
            job.cachePrefix,
            job.prompt,
            job.maxTokens,
            job.temperature,
            job.seed,
            job.stopAtNewline,
        )
    }

    override fun cancel() {
        val h = handle
        if (h != 0L) LlamaNative.nativeCancel(h)
    }

    override fun free() {
        val h = handle
        handle = 0L
        if (h != 0L) LlamaNative.nativeFree(h)
    }

    override fun lastText(): String {
        val h = handle
        return if (h == 0L) "" else LlamaNative.nativeLastText(h)
    }

    override fun lastError(): String = if (available) LlamaNative.nativeLastError() else ""
}
