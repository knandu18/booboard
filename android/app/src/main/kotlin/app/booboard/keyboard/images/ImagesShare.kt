// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.images

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipDescription
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.Log
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import androidx.core.content.FileProvider
import androidx.core.view.inputmethod.EditorInfoCompat
import androidx.core.view.inputmethod.InputConnectionCompat
import androidx.core.view.inputmethod.InputContentInfoCompat
import app.booboard.keyboard.bridge.ImageInsertStatus
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * Which files the picture calls (insert, save, share) may touch: PNG files directly inside the keyboard's
 * `cacheDir/images/`, nothing else. Pure file logic so the JVM tests can run it.
 */
object ImagesPaths {
    /**
     * The existing PNG at [path] when it lies directly in [imagesDir] after resolving `..` and symlinks;
     * null for anything else (missing, a directory, another extension, outside the folder, a symlink out of it).
     */
    fun validate(imagesDir: File, path: String): File? {
        if (path.isEmpty() || path.indexOf('\u0000') >= 0) return null
        val root = try {
            imagesDir.canonicalFile
        } catch (e: java.io.IOException) {
            return null
        }
        val file = try {
            File(path).canonicalFile
        } catch (e: java.io.IOException) {
            return null
        }
        if (file.parentFile != root) return null
        if (!file.name.endsWith(".png")) return null
        return if (file.isFile) file else null
    }
}

/** Whether the focused app takes a PNG through the keyboard (the content MIME types of its EditorInfo). */
object ImageMime {
    private const val PNG = "image/png"

    fun acceptsPng(supported: Array<String>?): Boolean = supported?.any { matches(it) } == true

    private fun matches(type: String): Boolean {
        val t = type.trim().lowercase(Locale.ROOT)
        return t == PNG || t == "image/*" || t == "*/*"
    }
}

/** Names of the files BooBoard makes for the user. */
object ImageNames {
    /** The MediaStore display name `BooBoard_yyyyMMdd_HHmmss.png` for a picture saved at [nowMillis]. */
    fun displayName(nowMillis: Long, zone: TimeZone = TimeZone.getDefault()): String {
        val format = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.ROOT)
        format.timeZone = zone
        return "BooBoard_${format.format(Date(nowMillis))}.png"
    }
}

/**
 * The copy of a picture that other apps read. The worker keeps only the last few pictures in `images/` and deletes
 * older ones, which could pull a file away from an app that is still reading it, so apps get a copy in
 * `images/shared/` instead (only the newest [KEEP] copies stay).
 */
object ImageSharedCopies {
    const val DIR = "shared"
    const val KEEP = 10

    fun copy(imagesDir: File, source: File, nowMillis: Long): File {
        val dir = File(imagesDir, DIR)
        dir.mkdirs()
        var target = File(dir, "booboard-$nowMillis.png")
        var n = 1
        while (target.exists()) target = File(dir, "booboard-$nowMillis-${n++}.png")
        source.copyTo(target)
        prune(dir, KEEP)
        return target
    }

    /** Keeps the [keep] newest copies in [dir] (the one just made always among them). */
    fun prune(dir: File, keep: Int) {
        val files = dir.listFiles { f -> f.isFile } ?: return
        files
            .sortedWith(compareByDescending<File> { it.lastModified() }.thenByDescending { it.name })
            .drop(keep.coerceAtLeast(1))
            .forEach { it.delete() }
    }
}

/**
 * Insert, save, share and report for a finished picture. Android side of the Pigeon calls on ImeHostApi; no
 * prompt text is ever seen here, and warnings carry only the reason (paths and exception types are fine).
 */
class ImagesShare(private val context: Context, private val clock: () -> Long = System::currentTimeMillis) {

    private val imagesDir: File get() = File(context.cacheDir, "images")
    private val authority: String get() = "${context.packageName}.images"

    private fun valid(path: String): File? =
        ImagesPaths.validate(imagesDir, path).also { if (it == null) Log.w(TAG, "refused a path outside the pictures") }

    /** A content URI for a copy of [file] that stays put long enough for another app to read it. */
    private fun sharedUri(file: File): Uri {
        val copy = ImageSharedCopies.copy(imagesDir, file, clock())
        return FileProvider.getUriForFile(context, authority, copy)
    }

    /** Commits the picture at [path] into the focused field. [ic] and [info] are the keyboard's current ones. */
    fun insert(ic: InputConnection?, info: EditorInfo?, path: String): ImageInsertStatus {
        val file = valid(path) ?: return ImageInsertStatus.FAILED
        if (ic == null || info == null) return ImageInsertStatus.NOT_ACCEPTED
        if (!ImageMime.acceptsPng(EditorInfoCompat.getContentMimeTypes(info))) return ImageInsertStatus.NOT_ACCEPTED
        return try {
            val content = InputContentInfoCompat(
                sharedUri(file),
                ClipDescription("BooBoard picture", arrayOf("image/png")),
                null,
            )
            val flags = InputConnectionCompat.INPUT_CONTENT_GRANT_READ_URI_PERMISSION
            if (InputConnectionCompat.commitContent(ic, info, content, flags, null)) {
                ImageInsertStatus.INSERTED
            } else {
                ImageInsertStatus.NOT_ACCEPTED
            }
        } catch (e: Exception) {
            Log.w(TAG, "insert failed: ${e.javaClass.simpleName}")
            ImageInsertStatus.FAILED
        }
    }

    /** Copies the picture into Pictures/BooBoard. False on failure and on Android 9 and older (see below). */
    fun save(path: String): Boolean {
        val file = valid(path) ?: return false
        // Before Android 10 saving to shared storage needs WRITE_EXTERNAL_STORAGE, which BooBoard never asks for.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, ImageNames.displayName(clock()))
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/BooBoard")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        var uri: Uri? = null
        return try {
            uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: return false
            val out = resolver.openOutputStream(uri) ?: throw java.io.IOException("no output stream")
            out.use { o -> file.inputStream().use { it.copyTo(o) } }
            val done = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
            resolver.update(uri, done, null, null)
            true
        } catch (e: Exception) {
            Log.w(TAG, "save failed: ${e.javaClass.simpleName}")
            uri?.let { runCatching { resolver.delete(it, null, null) } }
            false
        }
    }

    /** Opens the system share sheet for the picture. True when it was started. */
    fun share(path: String): Boolean {
        val file = valid(path) ?: return false
        return try {
            val uri = sharedUri(file)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "image/png"
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newRawUri("BooBoard picture", uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(send, null).apply {
                clipData = send.clipData
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(chooser)
            true
        } catch (e: Exception) {
            Log.w(TAG, "share failed: ${e.javaClass.simpleName}")
            false
        }
    }

    /** Opens the report page in the browser. Nothing is attached; BooBoard itself stays offline. */
    fun openReportPage(): Boolean {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(REPORT_URL))
            .addCategory(Intent.CATEGORY_BROWSABLE)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            context.startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            Log.w(TAG, "no app can open the report page")
            false
        }
    }

    companion object {
        const val REPORT_URL = "https://booboard.com/report"
        private const val TAG = "BooBoardImages"
    }
}
