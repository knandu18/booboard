// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.packs

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri

/**
 * Opens a pack's download link in the user's browser. Shared by the settings app and the keyboard, so both
 * check the file name the same way. BooBoard has no internet permission: the browser does the download.
 */
object PackLinks {
    const val BAD_LINK = "bad_link"
    const val NO_BROWSER = "no_browser"

    /**
     * Starts the browser at the published link for [fileName]. Throws [PackException] with [BAD_LINK] when the name
     * is not a plain `.boopack` file name, or [NO_BROWSER] when no app can open the link. From a service or any
     * non-activity context the new screen starts in its own task.
     */
    fun open(context: Context, fileName: String) {
        val url = PackDownloads.urlFor(fileName) ?: throw PackException(BAD_LINK, "not a pack file name")
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE)
        if (context !is android.app.Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
        } catch (e: ActivityNotFoundException) {
            throw PackException(NO_BROWSER, "no app can open the link")
        }
    }
}
