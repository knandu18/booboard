// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.writer

/**
 * The messages between the keyboard process ([WriterClient]) and the `:writer` helper ([WriterService]).
 * Plain `Messenger` messages: `what` is one of the MSG_ numbers and `data` holds the KEY_ values.
 * Constants only, so JVM tests can use it.
 *
 * Keyboard -> helper:
 *  - [MSG_GENERATE] KEY_MODEL, KEY_THREADS, KEY_CONTEXT, KEY_CACHE_PREFIX, KEY_PROMPT, KEY_MAX_TOKENS,
 *    KEY_TEMPERATURE, KEY_SEED, KEY_STOP_AT_NEWLINE, KEY_ID; `replyTo` is where the answer goes. A second GENERATE while
 *    one runs is answered with a result of status [ST_BUSY] (and the new request's KEY_ID).
 *  - [MSG_STOP] nothing; the running generation ends with status [ST_STOPPED] (or its result, if it was done).
 *  - [MSG_RELEASE] nothing; stops a running generation and frees the model.
 *
 * Helper -> keyboard:
 *  - [MSG_RESULT] KEY_ID, KEY_STATUS (ST_*), KEY_TEXT, KEY_MILLIS, KEY_DETAIL (the engine's last error text; never the
 *    user's text).
 *
 * Exactly one RESULT ends every GENERATE.
 *
 * PRIVACY: KEY_CACHE_PREFIX, KEY_PROMPT and KEY_TEXT are the user's text. They exist only in memory and in the
 * Binder transaction; nothing here or in its callers logs them.
 */
object WriterProtocol {
    const val MSG_GENERATE = 1
    const val MSG_STOP = 2
    const val MSG_RELEASE = 3

    const val MSG_RESULT = 10

    /** Numbers a request; the helper echoes it in the result so a late answer to an older request is ignored. */
    const val KEY_ID = "id"
    const val KEY_MODEL = "modelPath"
    const val KEY_THREADS = "threads"
    const val KEY_CONTEXT = "context"
    const val KEY_CACHE_PREFIX = "cachePrefix"
    const val KEY_PROMPT = "prompt"
    const val KEY_MAX_TOKENS = "maxTokens"
    const val KEY_TEMPERATURE = "temperature"
    const val KEY_SEED = "seed"
    const val KEY_STOP_AT_NEWLINE = "stopAtNewline"

    const val KEY_STATUS = "status"
    const val KEY_TEXT = "text"
    const val KEY_MILLIS = "millis"
    const val KEY_DETAIL = "detail"

    // The statuses of WriterResultMessage.status (see pigeons/messages.dart).
    const val ST_OK = "ok"
    const val ST_STOPPED = "stopped"
    const val ST_NO_PACK = "no_pack"
    const val ST_UNSUPPORTED = "unsupported"
    const val ST_LOAD_FAILED = "load_failed"
    const val ST_BUSY = "busy"
    const val ST_FAILED = "failed"

    /** The helper frees the loaded model after this long without a request. */
    const val IDLE_FREE_MS = 120_000L

    /** The keyboard unbinds (so the helper process can end) this long after the last result. */
    const val CLIENT_UNBIND_MS = 135_000L

    /** Longest prompt text (cache prefix or prompt) sent to the helper, in characters; keeps the Binder message small. */
    const val MAX_TEXT_CHARS = 20_000

    const val MAX_NEW_TOKENS = 1024
    const val MIN_CONTEXT = 256
    const val MAX_CONTEXT = 8192
    const val MAX_THREADS = 16

    /** The statuses the helper may report; anything else from a reply is treated as [ST_FAILED]. */
    val STATUSES = setOf(ST_OK, ST_STOPPED, ST_NO_PACK, ST_UNSUPPORTED, ST_LOAD_FAILED, ST_BUSY, ST_FAILED)
}
