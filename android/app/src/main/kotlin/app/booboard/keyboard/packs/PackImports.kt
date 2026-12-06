// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.packs

import android.content.ContentResolver
import android.net.Uri
import android.provider.OpenableColumns

/**
 * Installs a pack the user picked with the system file picker. Shared by the settings app (importPack) and the
 * keyboard's import screen, so both run the same checks (signature, hashes, size, space) through [PackStore].
 */
object PackImports {
    /**
     * Opens [uri] (only a `content://` document from the picker) and installs it. Blocks while the file is checked
     * and copied: call off the main thread. Throws [PackException] with the codes of [PackStore.install], or
     * `bad_format` when the document cannot be opened.
     */
    fun install(resolver: ContentResolver, store: PackStore, uri: Uri): InstalledPack {
        if (uri.scheme != "content") throw PackException("bad_format", "not a content document")
        val input = try {
            resolver.openInputStream(uri)
        } catch (e: java.io.IOException) {
            null
        } catch (e: SecurityException) {
            null
        } ?: throw PackException("bad_format", "cannot open document")
        return input.use { store.install(it) }
    }

    /** The picked file's display name for the progress line, or null. Only plain text, cut short. */
    fun displayName(resolver: ContentResolver, uri: Uri): String? = try {
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) cleanName(c.getString(0)) else null
        }
    } catch (e: Exception) {
        null
    }

    /** [raw] with control characters removed and at most 80 characters; null when nothing is left. */
    fun cleanName(raw: String?): String? {
        val s = raw?.filter { !it.isISOControl() }?.trim().orEmpty().take(MAX_NAME)
        return s.ifEmpty { null }
    }

    private const val MAX_NAME = 80
}

/** What the import screen tells the user when an install fails. Each maps to one plain-English message. */
enum class ImportProblem { NOT_A_PACK, CHANGED, TOO_LARGE, NEEDS_NEWER_APP, NO_SPACE, OTHER;

    companion object {
        /** The problem for a [PackException.code]; anything unknown is [OTHER]. */
        fun forCode(code: String?): ImportProblem = when (code) {
            "bad_format" -> NOT_A_PACK
            "bad_signature" -> CHANGED
            "too_large" -> TOO_LARGE
            "unsupported_version" -> NEEDS_NEWER_APP
            "no_space" -> NO_SPACE
            else -> OTHER
        }
    }
}
