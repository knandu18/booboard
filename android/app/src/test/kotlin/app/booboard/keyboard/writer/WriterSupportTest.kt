// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.writer

import app.booboard.keyboard.bridge.WriterAvailability
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WriterSupportTest {
    private val config = WriterConfig(
        modelPath = "/packs/w/model.gguf",
        template = "chatml_nothink",
        bos = "<s>",
        name = "Qwen3.5 0.8B",
        threads = 4,
        context = 2048,
    )

    private val libs = setOf(
        "lib/arm64-v8a/libflutter.so",
        "lib/arm64-v8a/libbooboard_writer.so",
        "lib/armeabi-v7a/libflutter.so",
        "lib/x86_64/libflutter.so",
    )

    @Test
    fun theEngineMustBeInTheApkForThePhonesAbi() {
        assertTrue(WriterSupport.engineInApk(libs, listOf("arm64-v8a", "armeabi-v7a", "armeabi")))
    }

    @Test
    fun aPhoneWhoseAbiHasNoEngineHasNone() {
        // x86_64 has libraries but not the writer's: the app runs as x86_64 there.
        assertFalse(WriterSupport.engineInApk(libs, listOf("x86_64", "x86")))
        // A 32-bit phone runs the app as armeabi-v7a.
        assertFalse(WriterSupport.engineInApk(libs, listOf("armeabi-v7a", "armeabi")))
    }

    @Test
    fun thePhonesFirstAbiThatHasLibrariesWins() {
        // The phone prefers arm64-v8a, but this APK has no arm64 libraries at all: the app runs as armeabi-v7a.
        val v7Only = setOf("lib/armeabi-v7a/libflutter.so", "lib/armeabi-v7a/libbooboard_writer.so")
        assertTrue(WriterSupport.engineInApk(v7Only, listOf("arm64-v8a", "armeabi-v7a")))
        val v7NoEngine = setOf("lib/armeabi-v7a/libflutter.so")
        assertFalse(WriterSupport.engineInApk(v7NoEngine, listOf("arm64-v8a", "armeabi-v7a")))
    }

    @Test
    fun noLibrariesMeansNoEngine() {
        assertFalse(WriterSupport.engineInApk(emptySet(), listOf("arm64-v8a")))
        assertFalse(WriterSupport.engineInApk(libs, emptyList()))
        assertFalse(WriterSupport.engineInApk(setOf("lib/arm64-v8a/libbooboard_images.so"), listOf("arm64-v8a")))
    }

    @Test
    fun availabilityFollowsEngineThenPack() {
        assertEquals(WriterAvailability.NOT_BUILT, WriterSupport.availability(false, null))
        assertEquals(WriterAvailability.NOT_BUILT, WriterSupport.availability(false, config))
        assertEquals(WriterAvailability.NO_PACK, WriterSupport.availability(true, null))
        assertEquals(WriterAvailability.READY, WriterSupport.availability(true, config))
    }

    @Test
    fun infoCarriesThePacksPromptFormatOnlyWhenReady() {
        val ready = WriterSupport.info(true, config)
        assertEquals(WriterAvailability.READY, ready.availability)
        assertEquals("chatml_nothink", ready.template)
        assertEquals("<s>", ready.bos)
        assertEquals("Qwen3.5 0.8B", ready.modelName)
        for (info in listOf(WriterSupport.info(true, null), WriterSupport.info(false, config))) {
            assertEquals("", info.template)
            assertEquals("", info.bos)
            assertEquals("", info.modelName)
        }
    }

    @Test
    fun helperStatusesMapToTheResultsDartKnows() {
        for (s in listOf("ok", "stopped", "no_pack", "unsupported", "load_failed", "busy", "failed")) {
            assertEquals(s, WriterReplies.toResult(s, "", 5).status)
        }
        assertEquals("failed", WriterReplies.toResult("something_else", "x", 5).status)
        assertEquals("failed", WriterReplies.toResult(null, "x", 5).status)
    }

    @Test
    fun textIsKeptOnlyForOkAndStopped() {
        assertEquals("Hi", WriterReplies.toResult("ok", "Hi", 7).text)
        assertEquals("H", WriterReplies.toResult("stopped", "H", 7).text)
        assertEquals("", WriterReplies.toResult("ok", null, 7).text)
        for (s in listOf("failed", "busy", "no_pack", "unsupported", "load_failed", "nonsense")) {
            assertEquals("", WriterReplies.toResult(s, "leftover", 7).text)
        }
        assertEquals(7L, WriterReplies.toResult("ok", "Hi", 7).millis)
        assertEquals(0L, WriterReplies.toResult("ok", "Hi", -3).millis)
    }

    @Test
    fun emptyResultsCarryOnlyAStatus() {
        val r = WriterReplies.empty(WriterProtocol.ST_BUSY)
        assertEquals("busy", r.status)
        assertEquals("", r.text)
        assertEquals(0L, r.millis)
    }

    @Test
    fun clipNeverSplitsASurrogatePair() {
        assertEquals("abc", WriterReplies.clip("abc", 5))
        assertEquals("ab", WriterReplies.clip("abcd", 2))
        val s = "a😀b" // a, one emoji (two chars), b
        assertEquals("a", WriterReplies.clip(s, 2))
        assertEquals("a😀", WriterReplies.clip(s, 3))
    }

    @Test
    fun theStatusSetMatchesThePigeonContract() {
        assertEquals(
            setOf("ok", "stopped", "no_pack", "unsupported", "load_failed", "busy", "failed"),
            WriterProtocol.STATUSES,
        )
    }
}
