// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.security.backup

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PickerStartTest {

    @Test
    fun thePackPickerStartsInDownloads() {
        assertTrue(PickerStart.startsInDownloads(listOf("application/octet-stream", "application/x-boopack")))
    }

    @Test
    fun otherPickersKeepTheSystemsChoice() {
        assertFalse(PickerStart.startsInDownloads(listOf("application/octet-stream", "application/x-boobackup")))
        assertFalse(PickerStart.startsInDownloads(emptyList()))
    }

    @Test
    fun downloadsIsTheExternalStorageDownloadFolder() {
        assertEquals("com.android.externalstorage.documents", PickerStart.DOWNLOADS_AUTHORITY)
        assertEquals("primary:Download", PickerStart.DOWNLOADS_DOCUMENT_ID)
    }
}
