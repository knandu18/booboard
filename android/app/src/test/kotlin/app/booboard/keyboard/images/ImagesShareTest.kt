// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.images

import java.io.File
import java.nio.file.Files
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ImagesShareTest {
    private fun tempDir() = Files.createTempDirectory("share").toFile()

    private fun imagesDir(root: File) = File(root, "images").also { it.mkdirs() }

    @Test
    fun aPictureDirectlyInTheImagesFolderIsValid() {
        val dir = imagesDir(tempDir())
        val png = File(dir, "123.png").also { it.writeBytes(byteArrayOf(1)) }
        assertEquals(png.canonicalFile, ImagesPaths.validate(dir, png.path))
    }

    @Test
    fun missingFilesDirectoriesAndOtherExtensionsAreRefused() {
        val dir = imagesDir(tempDir())
        assertNull(ImagesPaths.validate(dir, File(dir, "missing.png").path))
        File(dir, "folder.png").mkdirs()
        assertNull(ImagesPaths.validate(dir, File(dir, "folder.png").path))
        File(dir, "a.jpg").writeBytes(byteArrayOf(1))
        assertNull(ImagesPaths.validate(dir, File(dir, "a.jpg").path))
        File(dir, "a.png.txt").writeBytes(byteArrayOf(1))
        assertNull(ImagesPaths.validate(dir, File(dir, "a.png.txt").path))
        assertNull(ImagesPaths.validate(dir, ""))
        assertNull(ImagesPaths.validate(dir, "x\u0000.png"))
    }

    @Test
    fun filesOutsideTheImagesFolderAreRefused() {
        val root = tempDir()
        val dir = imagesDir(root)
        val outside = File(root, "secret.png").also { it.writeBytes(byteArrayOf(1)) }
        assertNull(ImagesPaths.validate(dir, outside.path))
        // A sibling folder whose name starts like the images folder.
        val sibling = File(root, "images2").also { it.mkdirs() }
        val other = File(sibling, "a.png").also { it.writeBytes(byteArrayOf(1)) }
        assertNull(ImagesPaths.validate(dir, other.path))
        // Sub folders are not pictures made by the worker either.
        val nested = File(dir, "shared").also { it.mkdirs() }
        val inNested = File(nested, "a.png").also { it.writeBytes(byteArrayOf(1)) }
        assertNull(ImagesPaths.validate(dir, inNested.path))
    }

    @Test
    fun dotDotSegmentsCannotEscapeTheFolder() {
        val root = tempDir()
        val dir = imagesDir(root)
        File(root, "secret.png").writeBytes(byteArrayOf(1))
        assertNull(ImagesPaths.validate(dir, dir.path + File.separator + ".." + File.separator + "secret.png"))
        // ".." that comes back to the folder is the same file, and fine.
        val png = File(dir, "a.png").also { it.writeBytes(byteArrayOf(1)) }
        val roundTrip = dir.path + File.separator + ".." + File.separator + "images" + File.separator + "a.png"
        assertEquals(png.canonicalFile, ImagesPaths.validate(dir, roundTrip))
    }

    @Test
    fun aSymlinkLeadingOutIsRefused() {
        val root = tempDir()
        val dir = imagesDir(root)
        val secret = File(root, "secret.png").also { it.writeBytes(byteArrayOf(1)) }
        val link = File(dir, "link.png")
        try {
            Files.createSymbolicLink(link.toPath(), secret.toPath())
        } catch (e: Exception) {
            return // symlinks are not available on this machine (Windows without the privilege)
        }
        assertNull(ImagesPaths.validate(dir, link.path))
    }

    @Test
    fun onlyPngOrWildcardImageTypesAcceptThePicture() {
        assertTrue(ImageMime.acceptsPng(arrayOf("image/png")))
        assertTrue(ImageMime.acceptsPng(arrayOf("image/gif", "image/png")))
        assertTrue(ImageMime.acceptsPng(arrayOf("image/*")))
        assertTrue(ImageMime.acceptsPng(arrayOf("*/*")))
        assertTrue(ImageMime.acceptsPng(arrayOf(" Image/PNG ")))
        assertFalse(ImageMime.acceptsPng(arrayOf("image/gif", "image/jpeg")))
        assertFalse(ImageMime.acceptsPng(arrayOf("text/plain", "video/*")))
        assertFalse(ImageMime.acceptsPng(arrayOf()))
        assertFalse(ImageMime.acceptsPng(null))
    }

    @Test
    fun theMediaStoreNameHasTheDocumentedFormat() {
        val utc = TimeZone.getTimeZone("UTC")
        assertEquals("BooBoard_19700101_000000.png", ImageNames.displayName(0, utc))
        // 2026-12-01 13:05:09 UTC
        assertEquals("BooBoard_20261201_130509.png", ImageNames.displayName(1_796_130_309_000L, utc))
        assertTrue(Regex("BooBoard_\\d{8}_\\d{6}\\.png").matches(ImageNames.displayName(1_796_130_309_000L)))
    }

    @Test
    fun sharedCopiesAreStableAndOnlyTheNewestStay() {
        val dir = imagesDir(tempDir())
        val source = File(dir, "1.png").also { it.writeBytes(byteArrayOf(7, 8, 9)) }
        val first = ImageSharedCopies.copy(dir, source, 1000)
        assertEquals(File(dir, "shared"), first.parentFile)
        assertTrue(first.name.endsWith(".png"))
        assertEquals(listOf<Byte>(7, 8, 9), first.readBytes().toList())
        // The worker deleting the original does not touch the copy.
        source.delete()
        assertTrue(first.isFile)
        // Same millisecond: a different file, not an overwrite.
        val again = ImageSharedCopies.copy(dir, File(dir, "2.png").also { it.writeBytes(byteArrayOf(1)) }, 1000)
        assertFalse(first == again)
        // Many copies: the newest KEEP stay, the just-made one among them.
        var last: File = again
        for (i in 1..(ImageSharedCopies.KEEP + 5)) {
            val src = File(dir, "n$i.png").also { it.writeBytes(byteArrayOf(i.toByte())) }
            last = ImageSharedCopies.copy(dir, src, 2000L + i).also { it.setLastModified(10_000L + i) }
        }
        val kept = File(dir, "shared").listFiles()!!
        assertEquals(ImageSharedCopies.KEEP, kept.size)
        assertNotNull(kept.firstOrNull { it == last })
    }
}
