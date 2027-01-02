// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

/** Small pictures a server cut out of a film ahead of time, shown while someone looks for a moment of it. */
interface Previews {
    suspend fun at(ms: Long): Bitmap?
    fun close() {}
}

/** Where the pictures of a Roku "BIF" file are: what Plex and Emby make. */
class BifIndex(private val intervalMs: Long, private val moments: IntArray, private val offsets: IntArray) {
    val size get() = moments.size
    /** The start and the length of the last picture at or before [ms]. */
    fun find(ms: Long): Pair<Int, Int>? {
        if (moments.isEmpty()) return null
        val wanted = ms / intervalMs
        val i = moments.indexOfLast { it <= wanted }.coerceAtLeast(0)
        return (offsets[i] to offsets[i + 1] - offsets[i]).takeIf { it.second > 0 }
    }

    companion object {
        private val MAGIC = byteArrayOf(0x89.toByte(), 0x42, 0x49, 0x46, 0x0D, 0x0A, 0x1A, 0x0A)
        const val HEAD = 64
        /** How many bytes the index takes after [head]; null for another kind of file. */
        fun length(head: ByteArray): Int? {
            if (head.size < HEAD || !head.copyOf(8).contentEquals(MAGIC)) return null
            return ByteBuffer.wrap(head).order(ByteOrder.LITTLE_ENDIAN).getInt(12).takeIf { it in 1..200_000 }?.let { (it + 1) * 8 }
        }
        fun read(head: ByteArray, index: ByteArray): BifIndex? {
            val length = length(head) ?: return null
            if (index.size < length) return null
            val interval = ByteBuffer.wrap(head).order(ByteOrder.LITTLE_ENDIAN).getInt(16).toLong().takeIf { it > 0 } ?: 1_000
            val numbers = ByteBuffer.wrap(index).order(ByteOrder.LITTLE_ENDIAN)
            val count = length / 8 - 1
            return BifIndex(interval, IntArray(count) { numbers.getInt(it * 8) }, IntArray(count + 1) { numbers.getInt(it * 8 + 4) })
        }
    }
}

/** Left on the disk: a long film has thousands of pictures. */
class BifPreviews private constructor(private val kept: File, private val file: RandomAccessFile, private val index: BifIndex) : Previews {
    private val turn = Mutex()
    override suspend fun at(ms: Long): Bitmap? = withContext(Dispatchers.IO) {
        val (start, length) = index.find(ms) ?: return@withContext null
        turn.withLock {
            try { ByteArray(length).also { file.seek(start.toLong()); file.readFully(it) }.let { BitmapFactory.decodeByteArray(it, 0, it.size) } } catch (_: IOException) { null }
        }
    }
    override fun close() { runCatching { file.close() }; kept.delete() }

    companion object {
        fun open(kept: File): BifPreviews? {
            val file = RandomAccessFile(kept, "r")
            try {
                val head = ByteArray(BifIndex.HEAD).also(file::readFully)
                val length = BifIndex.length(head)
                val index = length?.takeIf { it < file.length() }?.let { BifIndex.read(head, ByteArray(it).also(file::readFully)) }
                if (index != null) return BifPreviews(kept, file, index)
            } catch (_: IOException) {}
            file.close(); kept.delete()
            return null
        }
    }
}

/** One size of Jellyfin's pictures: sheets of [tileWidth] by [tileHeight] of them, one every [interval] milliseconds. */
@Serializable
data class Trickplay(val width: Int = 0, val height: Int = 0, val tileWidth: Int = 0, val tileHeight: Int = 0, val thumbnailCount: Int = 0, val interval: Int = 0) {
    val isUsable get() = width > 0 && height > 0 && tileWidth > 0 && tileHeight > 0 && thumbnailCount > 0 && interval > 0
    data class Place(val sheet: Int, val x: Int, val y: Int)
    fun find(ms: Long): Place {
        val n = (ms.coerceAtLeast(0) / interval).toInt().coerceAtMost(thumbnailCount - 1)
        val slot = n % (tileWidth * tileHeight)
        return Place(n / (tileWidth * tileHeight), slot % tileWidth * width, slot / tileWidth * height)
    }
    companion object {
        /** [all] by the version of the title, then by width. */
        fun of(all: Map<String, Map<String, Trickplay>>?, version: String?): Trickplay? =
            (all?.get(version) ?: all?.values?.singleOrNull())?.values?.filter { it.isUsable }?.minByOrNull { kotlin.math.abs(it.width - 320) }
    }
}

class SheetPreviews(private val info: Trickplay, private val ask: suspend (sheet: Int) -> ByteArray) : Previews {
    private val turn = Mutex()
    private val sheets = LinkedHashMap<Int, Bitmap>()
    override suspend fun at(ms: Long): Bitmap? {
        val place = info.find(ms)
        val sheet = turn.withLock {
            sheets[place.sheet] ?: try { ask(place.sheet).let { bytes -> withContext(Dispatchers.Default) { BitmapFactory.decodeByteArray(bytes, 0, bytes.size) } } } catch (_: ServerError) { null }
                ?.also { sheets[place.sheet] = it; if (sheets.size > 3) sheets.remove(sheets.keys.first()) }
        } ?: return null
        if (place.x + info.width > sheet.width || place.y + info.height > sheet.height) return null
        return Bitmap.createBitmap(sheet, place.x, place.y, info.width, info.height)
    }
}
