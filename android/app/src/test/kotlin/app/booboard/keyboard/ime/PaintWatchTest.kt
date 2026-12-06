// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.ime

import app.booboard.keyboard.ime.PaintWatch.Action
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PaintWatchTest {
    private val watch = PaintWatch()

    @Test
    fun showWithoutAFrameForcesAFrameThenANewViewThenGivesUp() {
        assertEquals(700L, watch.onShown(0))
        val first = watch.onCheck(700, ready = true)
        assertEquals(Action.FORCE_FRAME, first.action)
        assertEquals(1, first.attempt)
        assertEquals(700L, first.nextDelayMs)

        val second = watch.onCheck(1400, ready = true)
        assertEquals(Action.REATTACH, second.action)
        assertEquals(2, second.attempt)
        assertNotNull(second.nextDelayMs)

        // The repair replaces the view; the episode carries on.
        assertNull(watch.onViewReplaced(1400, repair = true))
        val third = watch.onCheck(2100, ready = true)
        assertEquals(Action.GIVE_UP, third.action)
        assertEquals(2, third.attempt)
        assertNull(third.nextDelayMs)
    }

    @Test
    fun healthyShowIsCheckedTwiceThenLeftAlone() {
        watch.onShown(0)
        watch.onDisplayed(100)
        val first = watch.onCheck(700, ready = true)
        assertEquals(Action.NONE, first.action)
        assertEquals(1300L, first.nextDelayMs)
        val second = watch.onCheck(2000, ready = true)
        assertEquals(Action.NONE, second.action)
        assertNull(second.nextDelayMs)
    }

    @Test
    fun lossAfterTheFirstCheckIsCaught() {
        watch.onShown(0)
        watch.onDisplayed(100)
        watch.onCheck(700, ready = true)
        // The surface is lost after the first check: a new episode starts.
        assertEquals(700L, watch.onLost(1500))
        assertEquals(Action.FORCE_FRAME, watch.onCheck(2200, ready = true).action)
    }

    @Test
    fun lossWhileHiddenStartsNothingButTheNextShowChecksIt() {
        watch.onShown(0)
        watch.onDisplayed(100)
        watch.onHidden()
        assertNull(watch.onLost(500))
        assertEquals(700L, watch.onShown(1000))
        assertEquals(Action.FORCE_FRAME, watch.onCheck(1700, ready = true).action)
    }

    @Test
    fun aFrameThatArrivesInTimeNeedsNoRepair() {
        watch.onShown(0)
        val recovered = watch.onDisplayed(300)
        assertNotNull(recovered)
        assertEquals(0, recovered!!.attempts)
        assertEquals(300L, recovered.blankMs)
        assertEquals(Action.NONE, watch.onCheck(700, ready = true).action)
    }

    @Test
    fun recoveryReportsAttemptsAndBlankTimeAndResetsThem() {
        watch.onShown(0)
        watch.onCheck(700, ready = true)
        val recovered = watch.onDisplayed(900)!!
        assertEquals(1, recovered.attempts)
        assertEquals(900L, recovered.blankMs)
        assertEquals(0, watch.attempts)
        assertTrue(watch.displayed)
        // A later loss starts again from attempt 1.
        assertEquals(700L, watch.onLost(5000))
        assertEquals(1, watch.onCheck(5700, ready = true).attempt)
    }

    @Test
    fun noRepairWhenHiddenOrNotReady() {
        watch.onShown(0)
        assertEquals(Action.NONE, watch.onCheck(700, ready = false).action)
        assertEquals(0, watch.attempts)
        watch.onHidden()
        val step = watch.onCheck(1400, ready = true)
        assertEquals(Action.NONE, step.action)
        assertNull(step.nextDelayMs)
    }

    @Test
    fun repeatedLossReportsDoNotRestartTheEpisode() {
        watch.onShown(0)
        watch.onDisplayed(100)
        assertEquals(700L, watch.onLost(1000))
        assertEquals(Action.FORCE_FRAME, watch.onCheck(1700, ready = true).action)
        assertNull(watch.onLost(1800))
        assertEquals(1, watch.attempts)
    }

    @Test
    fun replacingTheViewWhileShownStartsANewEpisode() {
        watch.onShown(0)
        watch.onDisplayed(100)
        assertEquals(700L, watch.onViewReplaced(1000, repair = false))
        assertFalse(watch.displayed)
        assertEquals(Action.FORCE_FRAME, watch.onCheck(1700, ready = true).action)
    }

    @Test
    fun newSurfaceAfterGivingUpStartsAnotherEpisode() {
        watch.onShown(0)
        watch.onCheck(700, ready = true)
        watch.onCheck(1400, ready = true)
        assertEquals(Action.GIVE_UP, watch.onCheck(2100, ready = true).action)
        assertEquals(700L, watch.onSurfaceCreated(3000))
        assertEquals(1, watch.onCheck(3700, ready = true).attempt)
        // While a check is already in flight a new surface changes nothing.
        assertNull(watch.onSurfaceCreated(3800))
    }
}
