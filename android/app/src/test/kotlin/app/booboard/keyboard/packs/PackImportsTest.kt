// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.packs

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PackImportsTest {
    @Test
    fun everyInstallErrorCodeHasItsOwnMessage() {
        assertEquals(ImportProblem.NOT_A_PACK, ImportProblem.forCode("bad_format"))
        assertEquals(ImportProblem.CHANGED, ImportProblem.forCode("bad_signature"))
        assertEquals(ImportProblem.TOO_LARGE, ImportProblem.forCode("too_large"))
        assertEquals(ImportProblem.NEEDS_NEWER_APP, ImportProblem.forCode("unsupported_version"))
        assertEquals(ImportProblem.NO_SPACE, ImportProblem.forCode("no_space"))
    }

    @Test
    fun anyOtherCodeIsTheGenericMessage() {
        assertEquals(ImportProblem.OTHER, ImportProblem.forCode("IOException"))
        assertEquals(ImportProblem.OTHER, ImportProblem.forCode(""))
        assertEquals(ImportProblem.OTHER, ImportProblem.forCode(null))
    }

    @Test
    fun theFileNameShownIsPlainAndShort() {
        assertEquals("voice-en.boopack", PackImports.cleanName("  voice-en.boopack\n"))
        assertEquals("ab", PackImports.cleanName("a\u0000\u001Fb"))
        assertEquals(80, PackImports.cleanName("x".repeat(500))?.length)
        assertNull(PackImports.cleanName(""))
        assertNull(PackImports.cleanName("  \n "))
        assertNull(PackImports.cleanName(null))
    }

    @Test
    fun anImportOnlyBuildHasNoStorePacks() {
        assertTrue(StoreCatalog.idsFor(FilePackSource()).isEmpty())
    }

    @Test
    fun aStoreBuildListsTheWholeCatalogue() {
        val store = object : PackSource by FilePackSource() {
            override val storeDelivered: Boolean get() = true
        }
        assertEquals(StoreCatalog.entries.map { it.id }, StoreCatalog.idsFor(store))
    }
}
