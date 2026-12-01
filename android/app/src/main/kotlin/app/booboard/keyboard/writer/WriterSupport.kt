// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.writer

import android.content.Context
import android.os.Build
import app.booboard.keyboard.bridge.WriterAvailability
import app.booboard.keyboard.bridge.WriterInfoMessage
import app.booboard.keyboard.packs.PackStore
import java.io.File
import java.util.zip.ZipFile

/**
 * Whether writing help can run, decided in the keyboard process without loading the native library
 * (loading it here would put the engine's memory and risk into the keyboard).
 *
 * The engine exists when the APK carries `lib/<abi>/libbooboard_writer.so` for the ABI this phone runs the app in
 * (only builds made with `-P booboardWriter=true`, and only for arm64-v8a and x86_64). The libraries are usually
 * not extracted to disk (AGP keeps them uncompressed inside the APK), so the check reads the APK's file list;
 * a library extracted into the app's native library folder counts too.
 */
object WriterSupport {
    const val LIB_NAME = "libbooboard_writer.so"

    /**
     * True when [entries] (the paths inside the APK files) hold the engine for the ABI the system runs the app in:
     * the first of [supportedAbis] (the phone's preference order) that has any native library in the APK.
     */
    fun engineInApk(entries: Collection<String>, supportedAbis: List<String>): Boolean {
        val abi = supportedAbis.firstOrNull { a -> entries.any { it.startsWith("lib/$a/") && it.endsWith(".so") } }
            ?: return false
        return "lib/$abi/$LIB_NAME" in entries
    }

    /** The availability for an engine that is or is not in this build and the installed pack's config. */
    fun availability(engineBuilt: Boolean, config: WriterConfig?): WriterAvailability = when {
        !engineBuilt -> WriterAvailability.NOT_BUILT
        config == null -> WriterAvailability.NO_PACK
        else -> WriterAvailability.READY
    }

    /** What the keyboard tells Dart. Text fields are empty unless a pack is there to describe. */
    fun info(engineBuilt: Boolean, config: WriterConfig?): WriterInfoMessage {
        val a = availability(engineBuilt, config)
        return if (a == WriterAvailability.READY && config != null) {
            WriterInfoMessage(a, template = config.template, bos = config.bos, modelName = config.name)
        } else {
            WriterInfoMessage(a, template = "", bos = "", modelName = "")
        }
    }

    /** The APK files of this app: the base APK and any splits. */
    private fun apkPaths(context: Context): List<String> {
        val info = context.applicationInfo
        return listOfNotNull(info.sourceDir) + (info.splitSourceDirs?.toList() ?: emptyList())
    }

    /** The `lib/` paths in all of this app's APK files. A file that cannot be read adds nothing. */
    private fun libEntries(context: Context): Set<String> {
        val out = HashSet<String>()
        for (path in apkPaths(context)) {
            try {
                ZipFile(path).use { zip ->
                    val names = zip.entries()
                    while (names.hasMoreElements()) {
                        val n = names.nextElement().name
                        if (n.startsWith("lib/")) out += n
                    }
                }
            } catch (e: java.io.IOException) {
                // Unreadable APK: no engine found there.
            } catch (e: SecurityException) {
                // Same.
            }
        }
        return out
    }

    /** True when this build and this phone have the engine. Reads the APK file list; [WriterAvailabilityCheck] caches it. */
    fun detectEngine(context: Context): Boolean {
        val dir = context.applicationInfo.nativeLibraryDir
        if (dir != null && File(dir, LIB_NAME).isFile) return true
        return engineInApk(libEntries(context), Build.SUPPORTED_ABIS.toList())
    }
}

/** The keyboard side's view of writing help: the engine check (done once) and the installed pack. */
class WriterAvailabilityCheck(private val context: Context, private val packs: PackStore) {
    /** Cached: the APK does not change while the process runs. */
    val engineBuilt: Boolean by lazy { WriterSupport.detectEngine(context) }

    /** The installed writer pack's config, or null. Verifies the pack's signature: call off hot paths. */
    fun config(): WriterConfig? = WriterPack.find(packs)

    fun info(): WriterInfoMessage {
        // Without an engine the pack is not even looked at.
        return WriterSupport.info(engineBuilt, if (engineBuilt) config() else null)
    }
}
