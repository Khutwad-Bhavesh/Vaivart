package com.vaivart.app.storage

import org.junit.Assert.assertEquals
import org.junit.Test

class OutputStorageManagerTest {

    @Test
    fun sanitizeFileNameReplacesIllegalCharacters() {
        assertEquals("my_video_v1_.mp4", OutputStorageManager.sanitizeFileName("my:video*v1?.mp4"))
        assertEquals("clip.mov", OutputStorageManager.sanitizeFileName("/tmp/path/clip.mov"))
    }

    @Test
    fun splitNamePreservesCompoundNameAndExtension() {
        assertEquals("archive.tar" to ".gz", OutputStorageManager.splitName("archive.tar.gz"))
        assertEquals("README" to "", OutputStorageManager.splitName("README"))
        assertEquals(".hidden" to "", OutputStorageManager.splitName(".hidden"))
    }

    @Test
    fun buildIndexedFileNameFormatsCollisionSuffix() {
        val (base, ext) = OutputStorageManager.splitName("photo.webp")
        assertEquals("photo (1).webp", OutputStorageManager.buildIndexedFileName(base, ext, 1))
        assertEquals("photo (12).webp", OutputStorageManager.buildIndexedFileName(base, ext, 12))
    }
}
