// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.update

import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import org.junit.Assert.*
import org.junit.Test

class AppReleaseTest {
    private val sum = "ab".repeat(32)
    private fun release(tag: String, file: String = "Tribune-Android-${tag.removePrefix("android-")}.apk", digest: String? = "sha256:$sum", isDraft: Boolean = false, host: String = "https://github.com", body: String = "") =
        """{"tag_name":"$tag","draft":$isDraft,"prerelease":false,"body":"$body","assets":[{"name":"$file","size":20,"digest":${digest?.let { "\"$it\"" }},"browser_download_url":"$host/ari1008/Tribune/releases/download/$tag/$file"}]}"""
    private fun newest(vararg releases: String, current: String = "2.6") = AppReleases.newest(releases.joinToString(",", "[", "]"), Version.of(current)!!)?.version?.toString()

    @Test fun `versions compare by their numbers`() {
        assertTrue(Version.of("2.10")!! > Version.of("2.9")!!)
        assertTrue(Version.of("2.4.1")!! > Version.of("2.4")!!)
        assertEquals(0, Version.of("3")!!.compareTo(Version.of("3.0")!!))
        assertNull(Version.of("2.7-beta")); assertNull(Version.of(""))
    }

    @Test fun `the newest version wins, whatever the order`() {
        assertEquals("2.10", newest(release("android-2.9"), release("android-2.10"), release("android-2.7")))
        assertNull(newest(release("android-2.6"), release("android-2.5")))
        assertNull(newest())
    }

    @Test fun `the files for iPhone and Apple TV are passed over`() {
        assertNull(newest(release("essai-9", "Tribune-iPhone-iPad.ipa"), release("android-2.7", "Tribune-iPhone-iPad.ipa"), release("essai-10", "Tribune-Android-10.apk")))
        assertEquals("2.7", newest(release("essai-9", "Tribune-AppleTV.ipa"), release("android-2.7")))
    }

    @Test fun `a version that cannot be checked is passed over`() {
        assertNull(newest(release("android-2.7", digest = null), release("android-2.8", digest = "md5:12"), release("android-2.9", isDraft = true), release("android-3.0", host = "http://github.com"), release("android-3.1", host = "https://example.com")))
    }

    @Test fun `notes stop at the line`() {
        val found = AppReleases.newest("[${release("android-2.7", body = """- Un\r\n- Deux\r\n\r\n---\r\nLicence""")}]", Version.of("2.6")!!)!!
        assertEquals("• Un\n• Deux", found.notes)
    }

    private fun file(bytes: ByteArray, size: Long = bytes.size.toLong()) = AppRelease(Version.of("2.7")!!, "", "", size, MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) })
    private fun copy(bytes: ByteArray, release: AppRelease): ByteArray = ByteArrayOutputStream().also { copyChecked(bytes.inputStream(), it, release) {} }.toByteArray()

    @Test fun `only the published file goes through`() {
        val bytes = ByteArray(200_000) { it.toByte() }
        assertArrayEquals(bytes, copy(bytes, file(bytes)))
        assertThrows(WrongFile::class.java) { copy(bytes.copyOf(100_000), file(bytes)) }
        assertThrows(WrongFile::class.java) { copy(bytes + 1, file(bytes)) }
        assertThrows(WrongFile::class.java) { copy(bytes.clone().also { it[5] = 99 }, file(bytes)) }
    }
}
