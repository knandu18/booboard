// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.writer

import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The helper's logic without any Android classes, so JVM tests can drive it with a fake [WriterEngine].
 *
 * One request at a time. The request runs on [executor], which must be a single thread (the service gives it one),
 * together with every load and free of the model, so the engine is never entered twice. The model loads on the
 * first request and stays loaded until [freeIfIdle], [release] or [shutdown] frees it.
 * Each accepted [generate] ends with exactly one [Listener.onResult], called on the worker thread after the worker
 * is free again, so the next [generate] can follow at once.
 * PRIVACY: never logs or keeps the user's text; exceptions are reduced to their type name.
 */
class WriterWorker(
    private val engine: WriterEngine,
    private val executor: Executor,
    private val now: () -> Long,
    private val listener: Listener,
) {
    fun interface Listener {
        /** [status] is one of [WriterProtocol] ST_*; [detail] is the engine's last error text, never the user's text. */
        fun onResult(status: String, text: String, millis: Long, detail: String)
    }

    private val busy = AtomicBoolean(false)

    @Volatile private var cancelRequested = false

    /** When the last request finished (or the worker started); the idle clock. */
    @Volatile private var lastActiveAt = now()

    /** What the engine currently holds (see [WriterJob.loadKey]); written on the worker thread only. */
    @Volatile private var loadedKey: String? = null

    val isBusy: Boolean get() = busy.get()

    /** True while the engine holds a model. */
    val isLoaded: Boolean get() = loadedKey != null

    /** Starts [job]. False (and a [WriterProtocol.ST_BUSY] result) when a request is already running. */
    fun generate(job: WriterJob): Boolean {
        if (!busy.compareAndSet(false, true)) {
            listener.onResult(WriterProtocol.ST_BUSY, "", 0, "")
            return false
        }
        cancelRequested = false
        val clean = job.sanitized()
        executor.execute { run(clean) }
        return true
    }

    /** Asks the running request to stop. Does nothing when idle. */
    fun stop() {
        if (!busy.get()) return
        cancelRequested = true
        engine.cancel()
    }

    /** The strip closed: stop a running request and free the model once the worker is free. */
    fun release() {
        stop()
        executor.execute { freeModel() }
    }

    /**
     * Frees the model when nothing is running. [force] frees it at once (memory is low); otherwise only when the
     * last request was at least [WriterProtocol.IDLE_FREE_MS] ago.
     */
    fun freeIfIdle(force: Boolean) {
        if (busy.get()) return
        executor.execute {
            if (busy.get()) return@execute
            if (!force && now() - lastActiveAt < WriterProtocol.IDLE_FREE_MS) return@execute
            freeModel()
        }
    }

    /** The helper is ending: stop any request and free the model after it. */
    fun shutdown() {
        stop()
        executor.execute { freeModel() }
    }

    private fun freeModel() {
        if (loadedKey == null) return
        loadedKey = null
        try {
            engine.free()
        } catch (e: Throwable) {
            // Nothing to do: the process is about to end or the model is gone already.
        }
    }

    private class Outcome(val status: String, val text: String = "", val detail: String = "")

    private fun run(job: WriterJob) {
        val started = now()
        val outcome = try {
            produce(job)
        } catch (e: Throwable) {
            // Includes OutOfMemoryError. Only the type name: exceptions from native code can carry paths or text.
            freeModel()
            Outcome(WriterProtocol.ST_FAILED, detail = e.javaClass.simpleName)
        }
        val millis = now() - started
        // Report after busy is cleared (see the class comment).
        lastActiveAt = now()
        busy.set(false)
        listener.onResult(outcome.status, outcome.text, millis, outcome.detail)
    }

    private fun produce(job: WriterJob): Outcome {
        if (!engine.isAvailable()) return Outcome(WriterProtocol.ST_UNSUPPORTED)
        val key = job.loadKey
        if (loadedKey != key) {
            freeModel()
            if (!engine.load(job.modelPath, job.threads, job.context)) {
                return Outcome(WriterProtocol.ST_LOAD_FAILED, detail = engine.lastError())
            }
            loadedKey = key
        }
        if (cancelRequested) return Outcome(WriterProtocol.ST_STOPPED)
        return when (engine.generate(job)) {
            LlamaNative.RESULT_OK -> Outcome(WriterProtocol.ST_OK, engine.lastText())
            LlamaNative.RESULT_CANCELLED -> Outcome(WriterProtocol.ST_STOPPED, engine.lastText())
            else -> Outcome(WriterProtocol.ST_FAILED, detail = engine.lastError())
        }
    }
}
