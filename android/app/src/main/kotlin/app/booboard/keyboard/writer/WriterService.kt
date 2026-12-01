// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.writer

import android.app.Service
import android.content.ComponentCallbacks2
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import android.util.Log
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * The writing-help helper. Runs in its own process (`:writer`, see the manifest), bound by the keyboard
 * ([WriterClient]), so running out of memory ends only this process, never the keyboard.
 * Not exported, no foreground service, no permissions. Speaks [WriterProtocol] over a [Messenger].
 * The work is in [WriterWorker]; this class only turns messages into calls and calls into messages.
 * Never logs the user's text.
 */
class WriterService : Service() {
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var replyTo: Messenger? = null
    private lateinit var executor: ExecutorService
    private lateinit var worker: WriterWorker
    private lateinit var messenger: Messenger

    private val freeWhenIdle = Runnable { worker.freeIfIdle(force = false) }

    /** The id of the request the worker is running (or ran last); results from the worker carry it. */
    @Volatile private var activeId = 0

    private val listener = WriterWorker.Listener { status, text, millis, detail ->
        reply(activeId) {
            putString(WriterProtocol.KEY_STATUS, status)
            putString(WriterProtocol.KEY_TEXT, text)
            putLong(WriterProtocol.KEY_MILLIS, millis)
            putString(WriterProtocol.KEY_DETAIL, detail)
        }
        // Posted to the main thread: results come from the worker thread.
        main.post {
            main.removeCallbacks(freeWhenIdle)
            main.postDelayed(freeWhenIdle, WriterProtocol.IDLE_FREE_MS)
        }
    }

    override fun onCreate() {
        super.onCreate()
        // Default priority on purpose: the person is waiting for the text, so this is not background work.
        executor = Executors.newSingleThreadExecutor { r -> Thread(r, "booboard-writer") }
        worker = WriterWorker(
            engine = LlamaWriterEngine(),
            executor = executor,
            now = System::currentTimeMillis,
            listener = listener,
        )
        messenger = Messenger(
            Handler(Looper.getMainLooper()) { msg ->
                handle(msg)
                true
            },
        )
    }

    override fun onBind(intent: Intent?): IBinder = messenger.binder

    private fun handle(msg: Message) {
        when (msg.what) {
            WriterProtocol.MSG_GENERATE -> {
                msg.replyTo?.let { replyTo = it }
                main.removeCallbacks(freeWhenIdle)
                val id = msg.data?.getInt(WriterProtocol.KEY_ID) ?: 0
                val job = jobFrom(msg.data)
                if (job == null) {
                    answer(id, WriterProtocol.ST_FAILED, "bad request")
                } else if (worker.isBusy) {
                    // Answered here with the new request's id; the running one keeps its own.
                    answer(id, WriterProtocol.ST_BUSY, "")
                } else {
                    // The result comes from the worker, carrying this id.
                    activeId = id
                    worker.generate(job)
                }
            }

            WriterProtocol.MSG_STOP -> worker.stop()
            WriterProtocol.MSG_RELEASE -> worker.release()
        }
    }

    private fun jobFrom(b: Bundle?): WriterJob? {
        b ?: return null
        val model = b.getString(WriterProtocol.KEY_MODEL) ?: return null
        val prompt = b.getString(WriterProtocol.KEY_PROMPT) ?: return null
        return WriterJob(
            modelPath = model,
            threads = b.getInt(WriterProtocol.KEY_THREADS, WriterPack.DEFAULT_THREADS),
            context = b.getInt(WriterProtocol.KEY_CONTEXT, WriterPack.DEFAULT_CONTEXT),
            cachePrefix = b.getString(WriterProtocol.KEY_CACHE_PREFIX).orEmpty(),
            prompt = prompt,
            maxTokens = b.getInt(WriterProtocol.KEY_MAX_TOKENS, 1),
            temperature = b.getFloat(WriterProtocol.KEY_TEMPERATURE, 0f),
            seed = b.getInt(WriterProtocol.KEY_SEED, 0),
            stopAtNewline = b.getBoolean(WriterProtocol.KEY_STOP_AT_NEWLINE, false),
        )
    }

    private fun answer(id: Int, status: String, detail: String) = reply(id) {
        putString(WriterProtocol.KEY_STATUS, status)
        putString(WriterProtocol.KEY_TEXT, "")
        putLong(WriterProtocol.KEY_MILLIS, 0)
        putString(WriterProtocol.KEY_DETAIL, detail)
    }

    /** Sends the result of request [id] to the keyboard; a keyboard that is gone is not an error. */
    private fun reply(id: Int, fill: Bundle.() -> Unit) {
        val to = replyTo ?: return
        val m = Message.obtain(null, WriterProtocol.MSG_RESULT)
        m.data = Bundle().apply {
            putInt(WriterProtocol.KEY_ID, id)
            fill()
        }
        try {
            to.send(m)
        } catch (e: RemoteException) {
            Log.w(TAG, "keyboard is gone")
        }
    }

    // TRIM_MEMORY_RUNNING_LOW is deprecated from API 34 but is still what older phones send.
    @Suppress("DEPRECATION")
    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW) worker.freeIfIdle(force = true)
    }

    override fun onDestroy() {
        main.removeCallbacks(freeWhenIdle)
        worker.shutdown()
        executor.shutdown()
        super.onDestroy()
    }

    private companion object {
        const val TAG = "BooBoardWriter"
    }
}
