// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.ime

/**
 * Decides when to check that the keyboard's drawing surface shows a Flutter frame, and what to do if it does not.
 *
 * Android destroys the surface while the keyboard window is hidden. If no new frame reaches the new surface, the
 * keyboard stays invisible although taps still type. The surface can also be lost later, while the window stays
 * shown. So a check starts whenever the window is shown, a view is replaced, or a frame is lost while shown. Every
 * episode is bounded: forced frame, then a fresh view, then give up until the next show or loss.
 *
 * Pure logic with an injected clock (milliseconds) so it can be tested without Android; the service owns the
 * Handler and the actual repairs.
 */
internal class PaintWatch {
    enum class Action { NONE, FORCE_FRAME, REATTACH, GIVE_UP }

    /** What to do now, and when to run the next check (null: no further check). */
    class Step(val action: Action, val nextDelayMs: Long?, val attempt: Int = 0)

    /** A frame came back after the surface had been blank while the window was shown. */
    class Recovered(val attempts: Int, val blankMs: Long)

    /** Whether the current surface has shown a Flutter frame. */
    var displayed = false
        private set

    /** Whether the keyboard window is shown. */
    var shown = false
        private set

    /** Repaint attempts made in the current episode. */
    var attempts = 0
        private set

    private var blankSinceMs = -1L
    private var verifyLeft = 0
    private var gaveUp = false

    /** The window was shown. Returns the delay of the first check. */
    fun onShown(nowMs: Long): Long {
        shown = true
        startEpisode(nowMs)
        return FIRST_CHECK_MS
    }

    fun onHidden() {
        shown = false
        blankSinceMs = -1L
        verifyLeft = 0
    }

    /**
     * The Flutter view was replaced (new window mode, rebuilt input view) or repaired. A repair keeps the running
     * episode, so the attempt count carries on; anything else starts a new one. Returns the delay of a check to
     * schedule, or null.
     */
    fun onViewReplaced(nowMs: Long, repair: Boolean): Long? {
        displayed = false
        if (repair) return null
        if (!shown) return null
        startEpisode(nowMs)
        return FIRST_CHECK_MS
    }

    /** The current view lost its frame. Returns the delay of a check to schedule, or null. */
    fun onLost(nowMs: Long): Long? {
        if (!displayed) return null
        displayed = false
        if (!shown) return null
        startEpisode(nowMs)
        return FIRST_CHECK_MS
    }

    /** A frame reached the current view. Returns details if it ended a blank period while the window was shown. */
    fun onDisplayed(nowMs: Long): Recovered? {
        val wasBlank = !displayed
        displayed = true
        val since = blankSinceMs
        val made = attempts
        blankSinceMs = -1L
        attempts = 0
        gaveUp = false
        if (!shown || !wasBlank || since < 0) return null
        return Recovered(made, nowMs - since)
    }

    /**
     * The surface was created. After a give-up this starts a fresh episode (the new surface may take a frame).
     * Returns the delay of a check to schedule, or null.
     */
    fun onSurfaceCreated(nowMs: Long): Long? {
        if (!shown || displayed || !gaveUp) return null
        startEpisode(nowMs)
        return FIRST_CHECK_MS
    }

    /**
     * A scheduled check is due. [ready] is false when a check makes no sense (no engine or view, no first frame yet:
     * the start-up watchdogs own that case, or the keyboard is not showing).
     */
    fun onCheck(nowMs: Long, ready: Boolean): Step {
        if (!shown || !ready) return Step(Action.NONE, null)
        if (displayed) {
            // Healthy now. One more look later catches a loss that comes after the first check.
            if (verifyLeft > 0) {
                verifyLeft--
                return Step(Action.NONE, VERIFY_DELAY_MS)
            }
            return Step(Action.NONE, null)
        }
        if (blankSinceMs < 0) blankSinceMs = nowMs
        attempts++
        return when (attempts) {
            1 -> Step(Action.FORCE_FRAME, RECHECK_MS, attempts)
            2 -> Step(Action.REATTACH, RECHECK_MS, attempts)
            else -> {
                gaveUp = true
                Step(Action.GIVE_UP, null, attempts - 1)
            }
        }
    }

    private fun startEpisode(nowMs: Long) {
        attempts = 0
        gaveUp = false
        verifyLeft = 1
        blankSinceMs = if (displayed) -1L else nowMs
    }

    companion object {
        /** How long after a show or a loss a frame must have reached the surface. */
        const val FIRST_CHECK_MS = 700L

        /** Wait after a repair before looking again. */
        const val RECHECK_MS = 700L

        /** Second look, this long after the first healthy check (about 2 s after the show or loss). */
        const val VERIFY_DELAY_MS = 1300L
    }
}
