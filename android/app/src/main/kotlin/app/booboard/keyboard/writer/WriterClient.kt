// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.writer

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import android.util.Log
import app.booboard.keyboard.bridge.WriterRequestMessage
import app.booboard.keyboard.bridge.WriterResultMessage
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume

/** Turns a helper reply into the result Dart gets. */
object WriterReplies {
    /**
     * [status] must be one of the known statuses, otherwise the result is `failed`. The text is kept only for `ok`
     * and `stopped` (what was generated so far); every other status carries none.
     */
    fun toResult(status: String?, text: String?, millis: Long): WriterResultMessage {
        val s = if (status != null && status in WriterProtocol.STATUSES) status else WriterProtocol.ST_FAILED
        val keep = s == WriterProtocol.ST_OK || s == WriterProtocol.ST_STOPPED
        return WriterResultMessage(status = s, text = if (keep) text.orEmpty() else "", millis = millis.coerceAtLeast(0))
    }

    fun empty(status: String) = WriterResultMessage(status = status, text = "", millis = 0)

    /** [s] cut to [max] characters, without leaving half of a surrogate pair at the end. */
    fun clip(s: String, max: Int): String {
        if (s.length <= max) return s
        val end = if (Character.isHighSurrogate(s[max - 1])) max - 1 else max
        return s.substring(0, end)
    }
}

/**
 * The keyboard's side of writing help: binds [WriterService] (the `:writer` process) when the first request comes,
 * sends it the request, and returns its answer. Everything here runs on the main thread. One request at a time:
 * a second one is answered with `busy`. The helper is unbound a while after the last result so its process can end
 * and its memory is returned; if it dies mid-request (most likely closed for memory) the request ends with
 * `failed` and the next request binds a fresh helper. Never logs the user's text.
 */
class WriterClient(
    private val context: Context,
    private val check: WriterAvailabilityCheck,
) {
    private val main = Handler(Looper.getMainLooper())

    private var bound = false
    private var service: Messenger? = null

    /** Id of the latest request sent; a result with another id is a late answer and is dropped. */
    private var lastId = 0

    /** The request waiting for the helper to connect. */
    private var pending: Bundle? = null

    /** Who gets the result of the request that was accepted and has not ended yet; null when idle. */
    private var waiting: ((WriterResultMessage) -> Unit)? = null

    private val replies = Messenger(
        Handler(Looper.getMainLooper()) { msg ->
            onReply(msg)
            true
        },
    )

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            service = Messenger(binder)
            pending?.let {
                pending = null
                send(WriterProtocol.MSG_GENERATE, it)
            }
        }

        override fun onServiceDisconnected(name: ComponentName) = helperGone()

        override fun onBindingDied(name: ComponentName) = helperGone()

        override fun onNullBinding(name: ComponentName) = helperGone()
    }

    private val unbindWhenIdle = Runnable { if (waiting == null) unbind() }

    /** Runs one generation and returns its result. Cancelling the caller stops the helper's work. */
    suspend fun generate(request: WriterRequestMessage): WriterResultMessage =
        suspendCancellableCoroutine { cont ->
            val begin = {
                val done: (WriterResultMessage) -> Unit = { if (cont.isActive) cont.resume(it) }
                start(request, done)
                cont.invokeOnCancellation {
                    main.post { if (waiting === done) stop() }
                }
            }
            if (Looper.myLooper() === Looper.getMainLooper()) begin() else main.post(begin)
        }

    private fun start(request: WriterRequestMessage, done: (WriterResultMessage) -> Unit) {
        if (!check.engineBuilt) return done(WriterReplies.empty(WriterProtocol.ST_UNSUPPORTED))
        if (waiting != null) return done(WriterReplies.empty(WriterProtocol.ST_BUSY))
        val config = check.config() ?: return done(WriterReplies.empty(WriterProtocol.ST_NO_PACK))
        val id = ++lastId
        val job = Bundle().apply {
            putInt(WriterProtocol.KEY_ID, id)
            putString(WriterProtocol.KEY_MODEL, config.modelPath)
            putInt(WriterProtocol.KEY_THREADS, config.threads)
            putInt(WriterProtocol.KEY_CONTEXT, config.context)
            putString(WriterProtocol.KEY_CACHE_PREFIX, WriterReplies.clip(request.cachePrefix, WriterProtocol.MAX_TEXT_CHARS))
            putString(WriterProtocol.KEY_PROMPT, WriterReplies.clip(request.prompt, WriterProtocol.MAX_TEXT_CHARS))
            putInt(WriterProtocol.KEY_MAX_TOKENS, request.maxTokens.coerceIn(1, WriterProtocol.MAX_NEW_TOKENS.toLong()).toInt())
            putFloat(WriterProtocol.KEY_TEMPERATURE, request.temperature.toFloat())
            putInt(WriterProtocol.KEY_SEED, request.seed.toInt())
            putBoolean(WriterProtocol.KEY_STOP_AT_NEWLINE, request.stopAtNewline)
        }
        main.removeCallbacks(unbindWhenIdle)
        if (!bound) {
            val intent = Intent(context, WriterService::class.java)
            bound = try {
                context.bindService(intent, connection, Context.BIND_AUTO_CREATE)
            } catch (e: SecurityException) {
                false
            }
            if (!bound) {
                // The system gave no connection; the connection object must still be released.
                bound = true
                unbind()
                return done(WriterReplies.empty(WriterProtocol.ST_UNSUPPORTED))
            }
        }
        waiting = done
        if (service != null) send(WriterProtocol.MSG_GENERATE, job) else pending = job
    }

    /** Asks the helper to stop; the running request returns `stopped`. Does nothing when idle. */
    fun stop() {
        if (waiting == null) return
        if (service == null) {
            // Still connecting: nothing started yet.
            pending = null
            finish(WriterReplies.empty(WriterProtocol.ST_STOPPED))
            unbind()
        } else {
            send(WriterProtocol.MSG_STOP, null)
        }
    }

    /** Memory is low in the keyboard: let the helper go when no request is running. */
    fun releaseIfIdle() {
        if (waiting == null) unbind()
    }

    /** The strip closed or the keyboard is closing: end any request, free the helper's model and drop the helper. */
    fun release() {
        pending = null
        finish(WriterReplies.empty(WriterProtocol.ST_STOPPED))
        if (service != null) send(WriterProtocol.MSG_RELEASE, null)
        unbind()
    }

    private fun finish(result: WriterResultMessage) {
        val done = waiting ?: return
        waiting = null
        done(result)
    }

    private fun send(what: Int, data: Bundle?) {
        val to = service ?: return
        val msg = Message.obtain(null, what)
        msg.replyTo = replies
        if (data != null) msg.data = data
        try {
            to.send(msg)
        } catch (e: RemoteException) {
            helperGone()
        }
    }

    private fun onReply(msg: Message) {
        if (waiting == null || msg.what != WriterProtocol.MSG_RESULT) return
        val d = msg.data
        if (d.getInt(WriterProtocol.KEY_ID) != lastId) return
        val status = d.getString(WriterProtocol.KEY_STATUS)
        val result = WriterReplies.toResult(status, d.getString(WriterProtocol.KEY_TEXT), d.getLong(WriterProtocol.KEY_MILLIS))
        if (result.status == WriterProtocol.ST_FAILED || result.status == WriterProtocol.ST_LOAD_FAILED) {
            // The engine's text carries nothing of the user's text (contract with the native side); it stays out of Dart.
            Log.w(TAG, "writing help ${result.status}: ${d.getString(WriterProtocol.KEY_DETAIL).orEmpty().take(200)}")
        }
        main.removeCallbacks(unbindWhenIdle)
        main.postDelayed(unbindWhenIdle, WriterProtocol.CLIENT_UNBIND_MS)
        finish(result)
    }

    /** The helper process is gone (closed for memory, crashed or killed). The keyboard goes on. */
    private fun helperGone() {
        val wasActive = waiting != null
        pending = null
        unbind()
        if (wasActive) {
            Log.w(TAG, "helper ended during a request")
            finish(WriterReplies.empty(WriterProtocol.ST_FAILED))
        }
    }

    private fun unbind() {
        main.removeCallbacks(unbindWhenIdle)
        service = null
        if (!bound) return
        bound = false
        try {
            context.unbindService(connection)
        } catch (e: IllegalArgumentException) {
            // Already unbound.
        }
    }

    private companion object {
        const val TAG = "BooBoardWriter"
    }
}
