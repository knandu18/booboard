// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.writer

import app.booboard.keyboard.packs.PackManifest
import app.booboard.keyboard.packs.PackStore
import java.io.File
import org.json.JSONException
import org.json.JSONObject

/** What the installed writer pack says about itself (its `writer.json`), with the model's full path. */
data class WriterConfig(
    val modelPath: String,
    /** Prompt format name, e.g. `chatml_nothink`. The Dart side builds the prompt from it. */
    val template: String,
    /** Text every prompt must start with (e.g. `<s>`); usually empty. */
    val bos: String,
    /** Shown in settings. */
    val name: String,
    val threads: Int,
    val context: Int,
)

/**
 * The installed pack of kind `writer`: a folder with `writer.json` and the GGUF model.
 *
 * ```json
 * {"model":"model.gguf","template":"chatml_nothink","bos":"","name":"Qwen3.5 0.8B","threads":4,"context":2048}
 * ```
 * `model` is a file inside the pack folder (letters, digits, `.`, `_`, `-`, `/`; never `..`). `threads` is 1..16
 * (default: 4, or fewer on a phone with fewer cores) and `context` 256..8192 tokens (default 2048). `bos` and
 * `name` are optional. Anything else wrong makes the file invalid (no writer pack as far as the app is concerned).
 */
object WriterPack {
    const val CONFIG = "writer.json"
    const val DEFAULT_CONTEXT = 2048
    const val DEFAULT_THREADS = 4
    private const val MAX_TEMPLATE = 64
    private const val MAX_BOS = 64
    private const val MAX_NAME = 80
    private val MODEL_RE = Regex("[A-Za-z0-9_-][A-Za-z0-9._-]*(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*")
    private val TEMPLATE_RE = Regex("[a-z0-9_]{1,$MAX_TEMPLATE}")

    /**
     * The installed pack of kind `writer` with a valid `writer.json` and its model file; else null. With more than
     * one (an older pack kept after a newer one was imported, e.g. writer-qwen35-0-8b next to writer-qwen35-2b),
     * the most recently installed one is used: the list order is by folder name, which would favour the old one.
     */
    fun find(packs: PackStore, cores: Int = Runtime.getRuntime().availableProcessors()): WriterConfig? {
        val writers = packs.list().filter { it.manifest.kind == PackManifest.KIND_WRITER }
        for (pack in newestFirst(writers.map { it.dir })) {
            val owner = writers.first { it.dir == pack }
            read(pack, cores, fallbackName = owner.manifest.name)?.let { return it }
        }
        return null
    }

    /** Pack folders, the most recently installed first (ties: the name that sorts last first). */
    fun newestFirst(dirs: List<File>): List<File> =
        dirs.sortedWith(compareByDescending<File> { it.lastModified() }.thenByDescending { it.name })

    /** Reads `writer.json` from the pack folder [dir]; null when it is missing, malformed or points to no model. */
    fun read(dir: File, cores: Int, fallbackName: String = ""): WriterConfig? {
        val json = File(dir, CONFIG).takeIf { it.isFile && it.length() <= 64 * 1024 }?.readText(Charsets.UTF_8)
            ?: return null
        return parse(json, dir, cores, fallbackName)
    }

    /** [json] is the text of `writer.json`; [dir] the pack folder; [cores] the phone's CPU count. */
    fun parse(json: String, dir: File, cores: Int, fallbackName: String = ""): WriterConfig? {
        val j = try {
            JSONObject(json)
        } catch (e: JSONException) {
            return null
        }
        val model = j.optionalString("model") ?: return null
        val template = j.optionalString("template") ?: return null
        val bos = if (j.has("bos")) (j.optionalString("bos") ?: return null) else ""
        val name = if (j.has("name")) (j.optionalString("name") ?: return null) else ""
        val threads = if (j.has("threads")) (j.optionalInt("threads") ?: return null) else defaultThreads(cores)
        val context = if (j.has("context")) (j.optionalInt("context") ?: return null) else DEFAULT_CONTEXT
        if (!MODEL_RE.matches(model) || model.split('/').any { it == ".." || it == "." }) return null
        if (!TEMPLATE_RE.matches(template)) return null
        if (bos.length > MAX_BOS || name.length > MAX_NAME) return null
        if (threads !in 1..WriterProtocol.MAX_THREADS) return null
        if (context !in WriterProtocol.MIN_CONTEXT..WriterProtocol.MAX_CONTEXT) return null
        val file = File(dir, model)
        if (!file.isFile) return null
        // The model must really sit inside the pack folder (no link leading out of it).
        val root = try {
            dir.canonicalFile
        } catch (e: java.io.IOException) {
            return null
        }
        val real = try {
            file.canonicalFile
        } catch (e: java.io.IOException) {
            return null
        }
        if (real.parentFile == null || !real.path.startsWith(root.path + File.separator)) return null
        return WriterConfig(
            modelPath = file.path,
            template = template,
            bos = bos,
            name = name.ifEmpty { fallbackName.take(MAX_NAME) },
            threads = threads,
            context = context,
        )
    }

    /** Four threads, or fewer on a phone with fewer cores. */
    fun defaultThreads(cores: Int): Int = minOf(DEFAULT_THREADS, cores).coerceAtLeast(1)

    /** The string under [key], or null when it is not a string. */
    private fun JSONObject.optionalString(key: String): String? {
        val v = opt(key)
        return v as? String
    }

    /** The whole number under [key], or null when it is not one (a string, a fraction, a huge value). */
    private fun JSONObject.optionalInt(key: String): Int? {
        val v = opt(key) as? Number ?: return null
        val d = v.toDouble()
        if (d != Math.floor(d) || d < Int.MIN_VALUE || d > Int.MAX_VALUE) return null
        return v.toInt()
    }
}
