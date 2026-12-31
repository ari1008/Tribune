// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.update

import com.ari1008.tribune.services.SnakeJson
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** A version by its numbers, so that 2.10 comes after 2.9. */
data class Version(private val parts: List<Int>) : Comparable<Version> {
    override fun compareTo(other: Version): Int =
        (0 until maxOf(parts.size, other.parts.size)).firstNotNullOfOrNull { i -> parts.getOrElse(i) { 0 }.compareTo(other.parts.getOrElse(i) { 0 }).takeIf { it != 0 } } ?: 0
    override fun toString() = parts.joinToString(".")

    companion object {
        private val SHAPE = Regex("""\d{1,6}(\.\d{1,6}){0,3}""")
        fun of(text: String): Version? = text.takeIf(SHAPE::matches)?.let { Version(it.split('.').map(String::toInt)) }
    }
}

/** A version of the app that can be downloaded. */
data class AppRelease(val version: Version, val notes: String, val url: String, val bytes: Long, val sha256: String)

/** Reads the releases page of the project, which holds the iPhone and Apple TV files too. */
object AppReleases {
    /** By number: it stays the same if the repository is renamed. */
    const val ADDRESS = "https://api.github.com/repositories/1506335012/releases?per_page=100"
    private const val TAG = "android-"
    private const val DIGEST = "sha256:"
    /** What follows this line in the notes is not for the people who use the app. */
    private const val END_OF_NOTES = "---"

    @Serializable private data class Release(val tagName: String = "", val draft: Boolean = false, val body: String = "", val assets: List<Asset> = emptyList())
    @Serializable private data class Asset(val name: String = "", val size: Long = 0, val digest: String = "", val browserDownloadUrl: String = "")

    /** The newest version after [current], or null when there is none. Anything not named and described as an Android version is passed over. */
    fun newest(json: String, current: Version): AppRelease? =
        SnakeJson.decodeFromString<List<Release>>(json).mapNotNull(::read).filter { it.version > current }.maxByOrNull { it.version }

    private fun read(release: Release): AppRelease? {
        if (release.draft || !release.tagName.startsWith(TAG)) return null
        val version = Version.of(release.tagName.removePrefix(TAG)) ?: return null
        val file = release.assets.firstOrNull { it.name == "Tribune-Android-$version.apk" } ?: return null
        val isSafe = file.browserDownloadUrl.toHttpUrlOrNull()?.let { it.isHttps && it.host == "github.com" } == true
        val sum = file.digest.takeIf { it.startsWith(DIGEST) }?.removePrefix(DIGEST)?.lowercase() ?: return null
        if (!isSafe || file.size <= 0) return null
        return AppRelease(version, notes(release.body), file.browserDownloadUrl, file.size, sum)
    }

    private fun notes(body: String) = body.lineSequence().takeWhile { it.trim() != END_OF_NOTES }.joinToString("\n") { it.trimEnd().replace(Regex("^[-*] "), "• ") }.trim()
}

/** The file received is not the one that was published. */
class WrongFile : IOException()

/** Copies the file as it arrives, and throws [WrongFile] unless it is exactly the one of [release]. */
fun copyChecked(from: InputStream, to: OutputStream, release: AppRelease, onProgress: (Float) -> Unit) {
    val sum = MessageDigest.getInstance("SHA-256")
    val buffer = ByteArray(64 * 1024)
    var done = 0L
    while (true) {
        val read = from.read(buffer)
        if (read < 0) break
        done += read
        if (done > release.bytes) throw WrongFile()
        sum.update(buffer, 0, read)
        to.write(buffer, 0, read)
        onProgress(done.toFloat() / release.bytes)
    }
    if (done != release.bytes || sum.digest().joinToString("") { "%02x".format(it) } != release.sha256) throw WrongFile()
}
