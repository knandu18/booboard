// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.writer

import java.util.concurrent.Executor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The helper's logic with a fake engine and an executor the test runs by hand. No Android classes. */
class WriterWorkerTest {
    /** Runs queued work only when the test says so, so "busy" and "queued" states can be checked. */
    private class ManualExecutor : Executor {
        private val queue = ArrayDeque<Runnable>()
        override fun execute(command: Runnable) {
            queue.addLast(command)
        }

        val pending get() = queue.size

        fun runAll() {
            while (queue.isNotEmpty()) queue.removeFirst().run()
        }
    }

    private class FakeEngine : WriterEngine {
        var available = true
        var loadOk = true
        var generateResult = LlamaNative.RESULT_OK
        var text = "Hello there."
        var error = ""
        var throwOnGenerate: Throwable? = null
        var ignoreCancel = false
        var onLoad: () -> Unit = {}
        var onGenerate: (WriterJob) -> Unit = {}
        val calls = mutableListOf<String>()
        val prompts = mutableListOf<String>()
        private var cancelled = false

        override fun isAvailable() = available

        override fun load(modelPath: String, threads: Int, context: Int): Boolean {
            calls += "load:$modelPath:$threads:$context"
            onLoad()
            return loadOk
        }

        override fun generate(job: WriterJob): Int {
            calls += "generate"
            prompts += job.prompt
            cancelled = false
            onGenerate(job)
            throwOnGenerate?.let { throw it }
            return if (cancelled && !ignoreCancel) LlamaNative.RESULT_CANCELLED else generateResult
        }

        override fun cancel() {
            calls += "cancel"
            cancelled = true
        }

        override fun free() {
            calls += "free"
        }

        override fun lastText() = text

        override fun lastError() = error
    }

    private class Results : WriterWorker.Listener {
        val log = mutableListOf<String>()
        var onResultHook: () -> Unit = {}

        override fun onResult(status: String, text: String, millis: Long, detail: String) {
            log += "$status:$text:$millis:$detail"
            onResultHook()
        }
    }

    private val engine = FakeEngine()
    private val executor = ManualExecutor()
    private val results = Results()
    private var clock = 1_000L
    private val worker = WriterWorker(engine, executor, now = { clock }, listener = results)

    private fun job(prompt: String = "secret text", model: String = "m.gguf", threads: Int = 4, context: Int = 2048) =
        WriterJob(
            modelPath = model,
            threads = threads,
            context = context,
            cachePrefix = "prefix",
            prompt = prompt,
            maxTokens = 64,
            temperature = 0f,
            seed = 1,
            stopAtNewline = false,
        )

    @Test
    fun theModelLoadsOnTheFirstRequestAndGivesTheText() {
        engine.onGenerate = { clock += 800 }
        assertTrue(worker.generate(job()))
        assertTrue(worker.isBusy)
        assertFalse(worker.isLoaded)
        executor.runAll()
        assertEquals(listOf("load:m.gguf:4:2048", "generate"), engine.calls)
        assertEquals(listOf("ok:Hello there.:800:"), results.log)
        assertFalse(worker.isBusy)
        assertTrue(worker.isLoaded)
    }

    @Test
    fun theModelIsLoadedOnlyOnce() {
        worker.generate(job("a"))
        executor.runAll()
        worker.generate(job("b"))
        executor.runAll()
        worker.generate(job("c"))
        executor.runAll()
        assertEquals(1, engine.calls.count { it.startsWith("load") })
        assertEquals(3, engine.calls.count { it == "generate" })
        assertEquals(listOf("a", "b", "c"), engine.prompts)
    }

    @Test
    fun aDifferentModelOrSettingFreesTheOldOneThenLoads() {
        worker.generate(job(model = "one.gguf"))
        executor.runAll()
        worker.generate(job(model = "two.gguf"))
        executor.runAll()
        worker.generate(job(model = "two.gguf", threads = 2))
        executor.runAll()
        assertEquals(
            listOf(
                "load:one.gguf:4:2048", "generate",
                "free", "load:two.gguf:4:2048", "generate",
                "free", "load:two.gguf:2:2048", "generate",
            ),
            engine.calls,
        )
    }

    @Test
    fun aSecondRequestWhileBusyIsRefusedAndTheFirstStillFinishes() {
        assertTrue(worker.generate(job("a")))
        assertFalse(worker.generate(job("b")))
        assertEquals("busy::0:", results.log.single())
        assertEquals(1, executor.pending)
        executor.runAll()
        assertEquals(listOf("a"), engine.prompts)
        assertEquals("ok:Hello there.:0:", results.log.last())
    }

    @Test
    fun theWorkerIsFreeWhenTheResultIsReported() {
        var second: Boolean? = null
        results.onResultHook = {
            results.onResultHook = {}
            second = worker.generate(job("b"))
        }
        worker.generate(job("a"))
        executor.runAll()
        assertEquals(true, second)
        assertEquals(listOf("a", "b"), engine.prompts)
    }

    @Test
    fun stoppingDuringTheGenerationReturnsStoppedWithTheTextSoFar() {
        engine.text = "Hel"
        engine.onGenerate = { worker.stop() }
        worker.generate(job())
        executor.runAll()
        assertTrue(engine.calls.contains("cancel"))
        assertEquals("stopped:Hel:0:", results.log.last())
        assertFalse(worker.isBusy)
        // The model stays loaded for the next request.
        assertTrue(worker.isLoaded)
    }

    @Test
    fun stoppingDuringTheLoadSkipsTheGeneration() {
        engine.onLoad = { worker.stop() }
        worker.generate(job())
        executor.runAll()
        assertEquals(listOf("load:m.gguf:4:2048", "cancel"), engine.calls)
        assertEquals("stopped::0:", results.log.last())
        assertTrue(worker.isLoaded)
    }

    @Test
    fun stoppingWhileIdleDoesNothing() {
        worker.stop()
        assertTrue(engine.calls.isEmpty())
        assertTrue(results.log.isEmpty())
    }

    @Test
    fun aStopAfterTheEngineFinishedStillReportsTheText() {
        engine.ignoreCancel = true
        engine.onGenerate = { worker.stop() }
        worker.generate(job())
        executor.runAll()
        assertEquals("ok:Hello there.:0:", results.log.last())
    }

    @Test
    fun aStopDoesNotLeakIntoTheNextRequest() {
        engine.onGenerate = { worker.stop() }
        worker.generate(job("a"))
        executor.runAll()
        engine.onGenerate = {}
        worker.generate(job("b"))
        executor.runAll()
        assertEquals("ok:Hello there.:0:", results.log.last())
    }

    @Test
    fun noEngineOnThisPhoneIsUnsupported() {
        engine.available = false
        worker.generate(job())
        executor.runAll()
        assertEquals(listOf("unsupported::0:"), results.log)
        assertTrue(engine.calls.isEmpty())
        assertFalse(worker.isBusy)
    }

    @Test
    fun aModelThatWillNotLoadReportsTheEnginesText() {
        engine.loadOk = false
        engine.error = "bad gguf"
        worker.generate(job())
        executor.runAll()
        assertEquals("load_failed::0:bad gguf", results.log.last())
        assertFalse(worker.isLoaded)
        assertFalse(worker.isBusy)
    }

    @Test
    fun anEngineErrorIsFailedWithoutText() {
        engine.generateResult = LlamaNative.RESULT_ERROR
        engine.error = "out of room"
        worker.generate(job())
        executor.runAll()
        assertEquals("failed::0:out of room", results.log.last())
        assertTrue(worker.isLoaded)
    }

    @Test
    fun anExceptionBecomesFailedWithOnlyItsTypeAndFreesTheModel() {
        engine.throwOnGenerate = IllegalStateException("secret text in /data/user/0/secret/path")
        worker.generate(job())
        executor.runAll()
        assertEquals("failed::0:IllegalStateException", results.log.last())
        assertFalse(results.log.last().contains("secret"))
        assertTrue(engine.calls.contains("free"))
        assertFalse(worker.isLoaded)
        assertFalse(worker.isBusy)
    }

    @Test
    fun theJobAndItsToStringNeverShowTheText() {
        assertFalse(job("very private words").toString().contains("private"))
    }

    @Test
    fun theModelIsFreedOnlyAfterTwoIdleMinutes() {
        assertEquals(120_000L, WriterProtocol.IDLE_FREE_MS)
        worker.generate(job())
        executor.runAll()
        clock += WriterProtocol.IDLE_FREE_MS - 1
        worker.freeIfIdle(force = false)
        executor.runAll()
        assertTrue(worker.isLoaded)
        clock += 1
        worker.freeIfIdle(force = false)
        executor.runAll()
        assertFalse(worker.isLoaded)
        assertEquals(1, engine.calls.count { it == "free" })
        // A free with nothing loaded does not call the engine again.
        worker.freeIfIdle(force = true)
        executor.runAll()
        assertEquals(1, engine.calls.count { it == "free" })
    }

    @Test
    fun theIdleClockRestartsAfterEachRequest() {
        worker.generate(job("a"))
        executor.runAll()
        clock += WriterProtocol.IDLE_FREE_MS - 10
        worker.generate(job("b"))
        executor.runAll()
        clock += WriterProtocol.IDLE_FREE_MS - 10
        worker.freeIfIdle(force = false)
        executor.runAll()
        assertTrue(worker.isLoaded)
    }

    @Test
    fun theNextRequestAfterAnIdleFreeLoadsAgain() {
        worker.generate(job("a"))
        executor.runAll()
        clock += WriterProtocol.IDLE_FREE_MS
        worker.freeIfIdle(force = false)
        executor.runAll()
        worker.generate(job("b"))
        executor.runAll()
        assertEquals(2, engine.calls.count { it.startsWith("load") })
    }

    @Test
    fun releaseFreesTheModelAtOnce() {
        worker.generate(job())
        executor.runAll()
        worker.release()
        executor.runAll()
        assertFalse(worker.isLoaded)
        assertEquals(1, engine.calls.count { it == "free" })
    }

    @Test
    fun releaseDuringARequestStopsItThenFrees() {
        engine.onGenerate = { worker.release() }
        worker.generate(job())
        executor.runAll()
        assertEquals("stopped:Hello there.:0:", results.log.last())
        assertFalse(worker.isLoaded)
        assertEquals(listOf("load:m.gguf:4:2048", "generate", "cancel", "free"), engine.calls)
    }

    @Test
    fun releaseWhileIdleAndEmptyDoesNothing() {
        worker.release()
        executor.runAll()
        assertTrue(engine.calls.isEmpty())
    }

    @Test
    fun lowMemoryNeverFreesTheModelUnderARunningRequest() {
        engine.onGenerate = { worker.freeIfIdle(force = true) }
        worker.generate(job())
        executor.runAll()
        assertEquals(listOf("load:m.gguf:4:2048", "generate"), engine.calls)
        assertTrue(worker.isLoaded)
    }

    @Test
    fun lowMemoryFreesAnIdleModelAtOnce() {
        worker.generate(job())
        executor.runAll()
        worker.freeIfIdle(force = true)
        executor.runAll()
        assertFalse(worker.isLoaded)
    }

    @Test
    fun shutdownStopsARunningRequestAndFreesTheModel() {
        engine.onGenerate = { worker.shutdown() }
        worker.generate(job())
        executor.runAll()
        assertEquals("stopped:Hello there.:0:", results.log.last())
        assertFalse(worker.isLoaded)
        assertTrue(engine.calls.contains("free"))
    }

    @Test
    fun sanitizedKeepsNumbersInRange() {
        val j = job().copy(threads = 99, context = 10, maxTokens = 100000, temperature = Float.NaN).sanitized()
        assertEquals(WriterProtocol.MAX_THREADS, j.threads)
        assertEquals(WriterProtocol.MIN_CONTEXT, j.context)
        assertEquals(WriterProtocol.MAX_NEW_TOKENS, j.maxTokens)
        assertEquals(0f, j.temperature, 0f)
        assertEquals(2f, job().copy(temperature = 9f).sanitized().temperature, 0f)
        assertEquals(1, job().copy(maxTokens = -5, threads = 0).sanitized().maxTokens)
        assertEquals(1, job().copy(threads = 0).sanitized().threads)
    }
}
