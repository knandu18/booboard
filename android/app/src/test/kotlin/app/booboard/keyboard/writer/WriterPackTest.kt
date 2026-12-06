// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.writer

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class WriterPackTest {
    private val full = """
        {"model":"model.gguf","template":"chatml_nothink","bos":"","name":"Qwen3.5 0.8B","threads":4,"context":2048}
    """.trimIndent()

    private fun packDir(model: String = "model.gguf"): File {
        val dir = Files.createTempDirectory("writerpack").toFile()
        val f = File(dir, model)
        f.parentFile!!.mkdirs()
        f.writeBytes(byteArrayOf(1, 2, 3))
        return dir
    }

    @Test
    fun theMostRecentlyInstalledWriterPackComesFirst() {
        val root = Files.createTempDirectory("writerpacks").toFile()
        val old = File(root, "writer-qwen35-0-8b").apply { mkdirs(); setLastModified(1_000_000_000_000) }
        val new = File(root, "writer-qwen35-2b").apply { mkdirs(); setLastModified(1_000_000_060_000) }
        assertEquals(listOf(new, old), WriterPack.newestFirst(listOf(old, new)))
        // Imported in the other order: the old one is the newest folder and is used.
        old.setLastModified(1_000_000_120_000)
        assertEquals(listOf(old, new), WriterPack.newestFirst(listOf(old, new)))
        // Same time: the name that sorts last.
        old.setLastModified(1_000_000_060_000)
        assertEquals(listOf(new, old), WriterPack.newestFirst(listOf(old, new)))
    }

    @Test
    fun theShippedWriterJsonParses() {
        val dir = packDir()
        val c = WriterPack.parse(full, dir, cores = 8)!!
        assertEquals(File(dir, "model.gguf").path, c.modelPath)
        assertEquals("chatml_nothink", c.template)
        assertEquals("", c.bos)
        assertEquals("Qwen3.5 0.8B", c.name)
        assertEquals(4, c.threads)
        assertEquals(2048, c.context)
    }

    @Test
    fun readTakesTheFileFromThePackFolder() {
        val dir = packDir()
        assertNull(WriterPack.read(dir, cores = 4))
        File(dir, WriterPack.CONFIG).writeText(full)
        assertNotNull(WriterPack.read(dir, cores = 4))
    }

    @Test
    fun threadsAndContextHaveDefaults() {
        val dir = packDir()
        val json = """{"model":"model.gguf","template":"chatml_nothink"}"""
        val c = WriterPack.parse(json, dir, cores = 8)!!
        assertEquals(4, c.threads)
        assertEquals(2048, c.context)
        assertEquals("", c.bos)
        assertEquals("", c.name)
        assertEquals(2, WriterPack.parse(json, dir, cores = 2)!!.threads)
        assertEquals(1, WriterPack.parse(json, dir, cores = 1)!!.threads)
        assertEquals(1, WriterPack.parse(json, dir, cores = 0)!!.threads)
        assertEquals(4, WriterPack.defaultThreads(6))
    }

    @Test
    fun theNameFallsBackToTheGivenOne() {
        val dir = packDir()
        val json = """{"model":"model.gguf","template":"chatml_nothink"}"""
        assertEquals("Pack name", WriterPack.parse(json, dir, 4, fallbackName = "Pack name")!!.name)
    }

    @Test
    fun aBosTokenIsKept() {
        val dir = packDir()
        val json = """{"model":"model.gguf","template":"plain","bos":"<s>"}"""
        assertEquals("<s>", WriterPack.parse(json, dir, 4)!!.bos)
    }

    @Test
    fun aModelInASubfolderIsAllowed() {
        val dir = packDir("model/m.gguf")
        val json = """{"model":"model/m.gguf","template":"chatml_nothink"}"""
        assertEquals(File(dir, "model/m.gguf").path, WriterPack.parse(json, dir, 4)!!.modelPath)
    }

    @Test
    fun aMissingModelFileIsInvalid() {
        val dir = packDir()
        val json = """{"model":"other.gguf","template":"chatml_nothink"}"""
        assertNull(WriterPack.parse(json, dir, 4))
    }

    @Test
    fun aModelOutsideThePackFolderIsInvalid() {
        val dir = packDir()
        File(dir.parentFile, "outside.gguf").writeBytes(byteArrayOf(1))
        for (m in listOf("../outside.gguf", "/etc/passwd", "a/../../outside.gguf", "C:/x.gguf", "./model.gguf", "", "a b.gguf")) {
            val json = JSONString("model", m) + ""","template":"chatml_nothink"}"""
            assertNull("model $m", WriterPack.parse(json, dir, 4))
        }
    }

    @Test
    fun aFolderIsNotAModel() {
        val dir = packDir()
        File(dir, "sub").mkdirs()
        assertNull(WriterPack.parse("""{"model":"sub","template":"chatml_nothink"}""", dir, 4))
    }

    @Test
    fun missingOrWrongTypedFieldsAreInvalid() {
        val dir = packDir()
        val bad = listOf(
            """{"template":"chatml_nothink"}""",
            """{"model":"model.gguf"}""",
            """{"model":1,"template":"chatml_nothink"}""",
            """{"model":"model.gguf","template":""}""",
            """{"model":"model.gguf","template":"Has Space"}""",
            """{"model":"model.gguf","template":7}""",
            """{"model":"model.gguf","template":"chatml_nothink","bos":5}""",
            """{"model":"model.gguf","template":"chatml_nothink","bos":null}""",
            """{"model":"model.gguf","template":"chatml_nothink","name":["x"]}""",
            """{"model":"model.gguf","template":"chatml_nothink","threads":"4"}""",
            """{"model":"model.gguf","template":"chatml_nothink","threads":2.5}""",
            """{"model":"model.gguf","template":"chatml_nothink","context":"2048"}""",
            """not json""",
            """[]""",
            "",
        )
        for (json in bad) assertNull(json, WriterPack.parse(json, dir, 4))
    }

    @Test
    fun threadsAndContextMustBeSane() {
        val dir = packDir()
        fun with(extra: String) = """{"model":"model.gguf","template":"chatml_nothink",$extra}"""
        assertNull(WriterPack.parse(with(""""threads":0"""), dir, 4))
        assertNull(WriterPack.parse(with(""""threads":-1"""), dir, 4))
        assertNull(WriterPack.parse(with(""""threads":17"""), dir, 4))
        assertNotNull(WriterPack.parse(with(""""threads":16"""), dir, 4))
        assertNotNull(WriterPack.parse(with(""""threads":1"""), dir, 4))
        assertNull(WriterPack.parse(with(""""context":255"""), dir, 4))
        assertNull(WriterPack.parse(with(""""context":8193"""), dir, 4))
        assertNull(WriterPack.parse(with(""""context":99999999999"""), dir, 4))
        assertNotNull(WriterPack.parse(with(""""context":256"""), dir, 4))
        assertNotNull(WriterPack.parse(with(""""context":8192"""), dir, 4))
    }

    @Test
    fun anOverlongNameOrBosIsInvalid() {
        val dir = packDir()
        val long = "x".repeat(100)
        assertNull(WriterPack.parse("""{"model":"model.gguf","template":"t","name":"$long"}""", dir, 4))
        assertNull(WriterPack.parse("""{"model":"model.gguf","template":"t","bos":"$long"}""", dir, 4))
    }

    /** A JSON `{"key":"value"` start with the value escaped. */
    @Suppress("FunctionName")
    private fun JSONString(key: String, value: String) = org.json.JSONObject().put(key, value).toString().dropLast(1)
}
