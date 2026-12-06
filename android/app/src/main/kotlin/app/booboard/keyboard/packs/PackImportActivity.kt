// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.packs

import android.app.AlertDialog
import android.content.DialogInterface
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import androidx.activity.ComponentActivity
import app.booboard.keyboard.R
import app.booboard.keyboard.bridge.EngineRole
import app.booboard.keyboard.bridge.SettingsBus
import app.booboard.keyboard.security.backup.OpenDocumentContract
import app.booboard.keyboard.security.backup.PickerStart

/**
 * The keyboard's small import screen. It opens over the app being typed in (translucent, own task, not in recents),
 * lets the user pick the downloaded pack once with the system file picker (starting in Downloads), installs it
 * through [PackImports] (the same signature and hash checks as the settings app), shows the result in a dialog and
 * closes. Plain views, no Flutter. Not exported: only the keyboard starts it. Never logs file contents or names.
 */
class PackImportActivity : ComponentActivity() {
    private val main = Handler(Looper.getMainLooper())
    private var dialog: AlertDialog? = null

    /** The file the keyboard expects, shown in the error dialog as a hint. Any valid pack installs. */
    private var expectedFile: String? = null

    /** True while a file is being installed; the install thread outlives a recreated screen. */
    private var installing = false

    private val picker = registerForActivityResult(OpenDocumentContract) { uri ->
        if (uri == null) finish() else install(uri)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        expectedFile = intent?.getStringExtra(EXTRA_FILE_NAME)?.takeIf { PackDownloads.urlFor(it) != null }
        // A recreated screen gets its picker result from the registry; only a fresh start opens the picker.
        if (savedInstanceState == null) pick()
    }

    private fun pick() {
        try {
            // Browsers save .boopack files as octet-stream (Android has no type for the extension): offer both,
            // like the app's Import, or the downloaded file shows greyed out.
            picker.launch(listOf("application/octet-stream", PickerStart.BOOPACK_MIME))
        } catch (e: Exception) {
            // No file picker on this phone.
            showProblem(ImportProblem.OTHER, canPickAgain = false)
        }
    }

    private fun install(uri: Uri) {
        if (installing) return
        installing = true
        val name = PackImports.displayName(contentResolver, uri)
        showProgress(name)
        val app = applicationContext
        Thread({
            val result: Result<InstalledPack> = try {
                Result.success(PackImports.install(app.contentResolver, PackStore.get(app), uri))
            } catch (e: PackException) {
                Result.failure(e)
            } catch (e: Exception) {
                // Anything else (a read error, a full disk): only the type is kept, never a message with a path.
                Result.failure(PackException(e.javaClass.simpleName, "install failed"))
            }
            // Announce even when this screen is gone, so the keyboard's lists and panels refresh.
            result.onSuccess { SettingsBus.publish(EngineRole.SCREEN, listOf(PACKS_SECTION)) }
            main.post {
                installing = false
                if (isFinishing || isDestroyed) return@post
                result.fold(
                    onSuccess = { showReady(it.manifest.name) },
                    onFailure = { showProblem(ImportProblem.forCode((it as? PackException)?.code), canPickAgain = true) },
                )
            }
        }, "booboard-pack-import").start()
    }

    // ---- Dialogs ---------------------------------------------------------------------------------------

    private fun show(builder: AlertDialog.Builder) {
        dialog?.dismiss()
        dialog = builder.setCancelable(false).create().also { it.show() }
    }

    private fun showProgress(fileName: String?) {
        val pad = (resources.displayMetrics.density * 20).toInt()
        val spinner = ProgressBar(this).apply { isIndeterminate = true }
        val note = TextView(this).apply {
            setText(R.string.pack_import_checking)
            setPadding(pad / 2, 0, 0, 0)
        }
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(pad, pad / 2, pad, 0)
            addView(spinner, ViewGroup.LayoutParams(pad * 2, pad * 2))
            addView(note, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        }
        show(
            AlertDialog.Builder(this)
                .setTitle(installingTitle(fileName))
                .setView(row),
        )
    }

    private fun installingTitle(fileName: String?): String =
        if (fileName != null) getString(R.string.pack_import_installing, fileName) else getString(R.string.pack_import_installing_generic)

    private fun showReady(packName: String) {
        show(
            AlertDialog.Builder(this)
                .setTitle(getString(R.string.pack_import_ready, PackImports.cleanName(packName) ?: ""))
                .setMessage(R.string.pack_import_ready_body)
                .setPositiveButton(R.string.pack_import_ok) { _, _ -> finish() },
        )
    }

    private fun showProblem(problem: ImportProblem, canPickAgain: Boolean) {
        val message = StringBuilder(getString(problemMessage(problem)))
        expectedFile?.let { message.append("\n\n").append(getString(R.string.pack_import_look_for, it)) }
        val builder = AlertDialog.Builder(this)
            .setTitle(R.string.pack_import_failed_title)
            .setMessage(message.toString())
            .setNegativeButton(R.string.pack_import_close) { _, _ -> finish() }
        if (canPickAgain) {
            builder.setPositiveButton(R.string.pack_import_pick_again) { d: DialogInterface, _ ->
                d.dismiss()
                pick()
            }
        }
        show(builder)
    }

    private fun problemMessage(problem: ImportProblem): Int = when (problem) {
        ImportProblem.NOT_A_PACK -> R.string.pack_import_err_bad_format
        ImportProblem.CHANGED -> R.string.pack_import_err_bad_signature
        ImportProblem.TOO_LARGE -> R.string.pack_import_err_too_large
        ImportProblem.NEEDS_NEWER_APP -> R.string.pack_import_err_unsupported_version
        ImportProblem.NO_SPACE -> R.string.pack_import_err_no_space
        ImportProblem.OTHER -> R.string.pack_import_err_other
    }

    override fun onDestroy() {
        dialog?.dismiss()
        dialog = null
        super.onDestroy()
    }

    companion object {
        /** Extra: the pack file name the keyboard panel expects (a hint only). */
        const val EXTRA_FILE_NAME = "app.booboard.keyboard.PACK_FILE_NAME"

        /** `DataSections.packs` in Dart: tells both engines the installed packs changed. */
        const val PACKS_SECTION = "data.packs"
    }
}
