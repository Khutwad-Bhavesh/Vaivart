package com.vaivart.app.media

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.OutputStream
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt

/**
 * Memory-bounded Video-to-GIF exporter using MediaMetadataRetriever hardware-scaled
 * frame extraction and streaming GIF89a LZW encoding (one frame in RAM at a time).
 */
object GifExporter {
    private const val MAX_FRAMES = 250
    private const val TARGET_FPS = 10

    fun exportVideoToGif(
        sourcePath: String,
        outPath: String,
        resolution: String?,
        cancelFlag: AtomicBoolean,
        onProgress: (Double) -> Unit
    ) {
        val targetWidth = when (resolution?.lowercase()) {
            "1080p" -> 720
            "720p" -> 640
            "360p" -> 360
            "240p" -> 240
            else -> 480
        }

        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(sourcePath)
            val durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull()
                ?.coerceAtLeast(100L)
                ?: 1000L
            val rawW = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                ?.toIntOrNull()
                ?: targetWidth
            val rawH = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                ?.toIntOrNull()
                ?: targetWidth
            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                ?.toIntOrNull()
                ?: 0

            val orientedW = if (rotation == 90 || rotation == 270) rawH else rawW
            val orientedH = if (rotation == 90 || rotation == 270) rawW else rawH

            val scale = targetWidth.toFloat() / orientedW.coerceAtLeast(1)
            val dstW = targetWidth.coerceIn(64, 960)
            val dstH = (orientedH * scale).roundToInt().coerceIn(64, 960)

            val idealFrames = ((durationMs / 1000.0) * TARGET_FPS).roundToInt().coerceIn(1, MAX_FRAMES)
            val stepMs = (durationMs.toDouble() / idealFrames).coerceAtLeast(50.0)
            val delayCs = ((stepMs / 10.0).roundToInt()).coerceIn(3, 50)

            val palette = buildUniformPalette()

            File(outPath).parentFile?.mkdirs()
            val tmpFile = File("$outPath.part")
            try {
                BufferedOutputStream(FileOutputStream(tmpFile), 65536).use { out ->
                    writeGifHeader(out, dstW, dstH, palette)
                    writeNetscapeLoopExtension(out)

                    val pixels = IntArray(dstW * dstH)
                    val indices = ByteArray(dstW * dstH)

                    for (i in 0 until idealFrames) {
                        if (cancelFlag.get()) {
                            throw InterruptedException("GIF export cancelled")
                        }
                        val timeUs = (i * stepMs * 1000.0).toLong()
                        val frame = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                            retriever.getScaledFrameAtTime(
                                timeUs,
                                MediaMetadataRetriever.OPTION_CLOSEST,
                                dstW,
                                dstH
                            )
                        } else {
                            retriever.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST)
                        } ?: continue

                        val normalized = if (frame.width != dstW || frame.height != dstH) {
                            val scaled = Bitmap.createScaledBitmap(frame, dstW, dstH, true)
                            frame.recycle()
                            scaled
                        } else {
                            frame
                        }

                        try {
                            normalized.getPixels(pixels, 0, dstW, 0, 0, dstW, dstH)
                            mapPixelsToPalette(pixels, indices, dstW, dstH)
                            writeGraphicControlExtension(out, delayCs)
                            writeImageDescriptor(out, dstW, dstH)
                            writeLzwImageData(out, indices)
                        } finally {
                            normalized.recycle()
                        }

                        onProgress(((i + 1).toDouble() / idealFrames).coerceIn(0.0, 0.99))
                    }

                    out.write(0x3B) // GIF Trailer
                    out.flush()
                }
                val finalFile = File(outPath)
                if (finalFile.exists()) finalFile.delete()
                if (!tmpFile.renameTo(finalFile)) {
                    tmpFile.copyTo(finalFile, overwrite = true)
                    tmpFile.delete()
                }
                onProgress(1.0)
            } catch (t: Throwable) {
                tmpFile.delete()
                throw t
            }
        } finally {
            try {
                retriever.release()
            } catch (_: Throwable) {
            }
        }
    }

    /**
     * Builds a 256-color global palette: 6x6x6 RGB color cube (216 colors) + 40 gray shades.
     */
    private fun buildUniformPalette(): ByteArray {
        val pal = ByteArray(256 * 3)
        var idx = 0
        for (r in 0 until 6) {
            for (g in 0 until 6) {
                for (b in 0 until 6) {
                    pal[idx++] = (r * 51).toByte()
                    pal[idx++] = (g * 51).toByte()
                    pal[idx++] = (b * 51).toByte()
                }
            }
        }
        for (i in 0 until 40) {
            val v = (i * 255 / 39).toByte()
            pal[idx++] = v
            pal[idx++] = v
            pal[idx++] = v
        }
        return pal
    }

    /**
     * Maps ARGB pixels to the 216-color cube + 40-step grayscale using simple 2x2 ordered dithering
     * for noticeably smoother video gradients in O(1) per pixel.
     */
    private fun mapPixelsToPalette(pixels: IntArray, outIndices: ByteArray, w: Int, h: Int) {
        val bayer = intArrayOf(-12, 4, 12, -4)
        for (y in 0 until h) {
            val rowOff = y * w
            val yParity = (y and 1) shl 1
            for (x in 0 until w) {
                val p = pixels[rowOff + x]
                val d = bayer[yParity or (x and 1)]
                val r = (((p shr 16) and 0xFF) + d).coerceIn(0, 255)
                val g = (((p shr 8) and 0xFF) + d).coerceIn(0, 255)
                val b = ((p and 0xFF) + d).coerceIn(0, 255)

                val maxC = maxOf(r, g, b)
                val minC = minOf(r, g, b)
                val colorIdx = if (maxC - minC < 10) {
                    216 + ((((r + g + b) / 3) * 39 + 127) / 255)
                } else {
                    val ri = (r * 5 + 127) / 255
                    val gi = (g * 5 + 127) / 255
                    val bi = (b * 5 + 127) / 255
                    ri * 36 + gi * 6 + bi
                }
                outIndices[rowOff + x] = colorIdx.toByte()
            }
        }
    }

    private fun writeGifHeader(out: OutputStream, w: Int, h: Int, palette: ByteArray) {
        out.write("GIF89a".toByteArray(Charsets.US_ASCII))
        writeShortLe(out, w)
        writeShortLe(out, h)
        out.write(0xF7) // Global Color Table Flag=1, ColorRes=7, Sort=0, Size=7 (256 colors)
        out.write(0)    // Background Color Index
        out.write(0)    // Pixel Aspect Ratio
        out.write(palette)
    }

    private fun writeNetscapeLoopExtension(out: OutputStream) {
        out.write(0x21)
        out.write(0xFF)
        out.write(11)
        out.write("NETSCAPE2.0".toByteArray(Charsets.US_ASCII))
        out.write(3)
        out.write(1)
        writeShortLe(out, 0) // Loop infinitely
        out.write(0)
    }

    private fun writeGraphicControlExtension(out: OutputStream, delayCs: Int) {
        out.write(0x21)
        out.write(0xF9)
        out.write(4)
        out.write(0) // No transparency, disposal = 0
        writeShortLe(out, delayCs)
        out.write(0)
        out.write(0)
    }

    private fun writeImageDescriptor(out: OutputStream, w: Int, h: Int) {
        out.write(0x2C)
        writeShortLe(out, 0)
        writeShortLe(out, 0)
        writeShortLe(out, w)
        writeShortLe(out, h)
        out.write(0) // No local color table
    }

    private fun writeLzwImageData(out: OutputStream, indices: ByteArray) {
        val minCodeSize = 8
        out.write(minCodeSize)

        val clearCode = 256
        val eoiCode = 257
        val tableSize = 4096

        val prefix = IntArray(tableSize)
        val suffix = IntArray(tableSize)
        val next = IntArray(tableSize)
        val head = IntArray(tableSize)

        var codeSize = minCodeSize + 1
        var nextCode = eoiCode + 1
        var maxCode = 1 shl codeSize

        val block = ByteArray(256)
        var blockLen = 0
        var bitAccum = 0
        var bitCount = 0

        fun flushBlock() {
            if (blockLen > 0) {
                out.write(blockLen)
                out.write(block, 0, blockLen)
                blockLen = 0
            }
        }

        fun emitCode(code: Int) {
            bitAccum = bitAccum or (code shl bitCount)
            bitCount += codeSize
            while (bitCount >= 8) {
                block[blockLen++] = (bitAccum and 0xFF).toByte()
                if (blockLen == 255) {
                    flushBlock()
                }
                bitAccum = bitAccum ushr 8
                bitCount -= 8
            }
        }

        fun resetDictionary() {
            head.fill(-1)
            codeSize = minCodeSize + 1
            nextCode = eoiCode + 1
            maxCode = 1 shl codeSize
        }

        resetDictionary()
        emitCode(clearCode)

        if (indices.isNotEmpty()) {
            var current = indices[0].toInt() and 0xFF
            for (i in 1 until indices.size) {
                val k = indices[i].toInt() and 0xFF
                val hashIdx = ((current shl 4) xor k) and 0xFFF
                var entry = head[hashIdx]
                var found = -1
                while (entry != -1) {
                    if (prefix[entry] == current && suffix[entry] == k) {
                        found = entry
                        break
                    }
                    entry = next[entry]
                }

                if (found != -1) {
                    current = found
                } else {
                    emitCode(current)
                    if (nextCode < tableSize) {
                        prefix[nextCode] = current
                        suffix[nextCode] = k
                        next[nextCode] = head[hashIdx]
                        head[hashIdx] = nextCode
                        if (nextCode == maxCode && codeSize < 12) {
                            codeSize++
                            maxCode = 1 shl codeSize
                        }
                        nextCode++
                    } else {
                        emitCode(clearCode)
                        resetDictionary()
                    }
                    current = k
                }
            }
            emitCode(current)
        }

        emitCode(eoiCode)
        if (bitCount > 0) {
            block[blockLen++] = (bitAccum and 0xFF).toByte()
        }
        flushBlock()
        out.write(0) // Block terminator
    }

    private fun writeShortLe(out: OutputStream, v: Int) {
        out.write(v and 0xFF)
        out.write((v ushr 8) and 0xFF)
    }
}
