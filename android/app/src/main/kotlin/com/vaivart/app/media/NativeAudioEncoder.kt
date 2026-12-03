package com.vaivart.app.media

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Streaming audio decoder/encoder backed by Android MediaExtractor/MediaCodec,
 * MediaMuxer, and native LGPL LAME (MP3) + BSD libFLAC JNI encoders.
 */
object NativeAudioEncoder {
    init {
        System.loadLibrary("vaivart_audio")
    }

    @JvmStatic
    external fun nativeGetVersions(): String

    @JvmStatic
    private external fun nativeCreateMp3Encoder(
        outPath: String,
        sampleRate: Int,
        channels: Int,
        vbrQuality: Int
    ): Long

    @JvmStatic
    private external fun nativeEncodeMp3Pcm(
        handle: Long,
        pcmBytes: ByteArray,
        byteLength: Int
    ): Int

    @JvmStatic
    private external fun nativeFinishMp3Encoder(
        handle: Long,
        commit: Boolean
    ): Boolean

    @JvmStatic
    private external fun nativeCreateFlacEncoder(
        outPath: String,
        sampleRate: Int,
        channels: Int,
        compressionLevel: Int
    ): Long

    @JvmStatic
    private external fun nativeEncodeFlacPcm(
        handle: Long,
        pcmBytes: ByteArray,
        byteLength: Int
    ): Boolean

    @JvmStatic
    private external fun nativeFinishFlacEncoder(
        handle: Long,
        commit: Boolean
    ): Boolean

    fun getEncoderVersions(): String = try {
        nativeGetVersions()
    } catch (_: Throwable) {
        "Native JNI unavailable"
    }

    fun convertAudio(
        sourcePath: String,
        outPath: String,
        targetFormat: String,
        cancelFlag: AtomicBoolean,
        onProgress: (Double) -> Unit
    ) {
        val target = targetFormat.uppercase()
        if ((target == "OGG" || target == "OPUS") && Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw UnsupportedOperationException(
                "OGG/Opus encoding requires Android 10 (API 29) or newer."
            )
        }

        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        try {
            extractor.setDataSource(sourcePath)
            var audioTrackIndex = -1
            var inputFormat: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    inputFormat = fmt
                    break
                }
            }
            if (audioTrackIndex < 0 || inputFormat == null) {
                throw IllegalStateException("No audio track found in input file.")
            }

            extractor.selectTrack(audioTrackIndex)
            val inputMime = inputFormat.getString(MediaFormat.KEY_MIME)
                ?: throw IllegalStateException("Missing audio MIME type.")
            val durationUs = if (inputFormat.containsKey(MediaFormat.KEY_DURATION)) {
                inputFormat.getLong(MediaFormat.KEY_DURATION).coerceAtLeast(1L)
            } else {
                0L
            }

            decoder = MediaCodec.createDecoderByType(inputMime)
            decoder.configure(inputFormat, null, null, 0)
            decoder.start()

            val initialRate = if (inputFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                inputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } else {
                44100
            }
            val initialChannels = if (inputFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                inputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            } else {
                2
            }

            val sink = createPcmSink(target, outPath)
            var sinkInitialized = false
            var pcmSampleRate = initialRate
            var pcmChannels = initialChannels

            val bufferInfo = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var lastReported = -1.0

            try {
                while (!outputDone) {
                    if (cancelFlag.get()) {
                        throw InterruptedException("Conversion cancelled")
                    }

                    if (!inputDone) {
                        val inIdx = decoder.dequeueInputBuffer(10_000)
                        if (inIdx >= 0) {
                            val inBuf = decoder.getInputBuffer(inIdx)!!
                            val sampleSize = extractor.readSampleData(inBuf, 0)
                            if (sampleSize < 0) {
                                decoder.queueInputBuffer(
                                    inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                inputDone = true
                            } else {
                                val pts = extractor.sampleTime
                                decoder.queueInputBuffer(inIdx, 0, sampleSize, pts, 0)
                                extractor.advance()
                            }
                        }
                    }

                    val outIdx = decoder.dequeueOutputBuffer(bufferInfo, 10_000)
                    when {
                        outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            val outFmt = decoder.outputFormat
                            if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                                pcmSampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                            }
                            if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                                pcmChannels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                            }
                            if (!sinkInitialized) {
                                sink.init(pcmSampleRate, pcmChannels)
                                sinkInitialized = true
                            }
                        }
                        outIdx >= 0 -> {
                            if (!sinkInitialized) {
                                val outFmt = decoder.outputFormat
                                if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                                    pcmSampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                                }
                                if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                                    pcmChannels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                                }
                                sink.init(pcmSampleRate, pcmChannels)
                                sinkInitialized = true
                            }

                            val outBuf = decoder.getOutputBuffer(outIdx)
                            if (outBuf != null && bufferInfo.size > 0 &&
                                (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0
                            ) {
                                outBuf.position(bufferInfo.offset)
                                outBuf.limit(bufferInfo.offset + bufferInfo.size)
                                val chunk = ByteArray(bufferInfo.size)
                                outBuf.get(chunk)
                                sink.writePcm(chunk, bufferInfo.presentationTimeUs)
                            }

                            decoder.releaseOutputBuffer(outIdx, false)

                            if (durationUs > 0 && bufferInfo.presentationTimeUs > 0) {
                                val progress = (bufferInfo.presentationTimeUs.toDouble() / durationUs)
                                    .coerceIn(0.0, 0.99)
                                if (progress - lastReported >= 0.01) {
                                    lastReported = progress
                                    onProgress(progress)
                                }
                            }

                            if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                                outputDone = true
                            }
                        }
                    }
                }

                if (!sinkInitialized) {
                    sink.init(pcmSampleRate, pcmChannels)
                }
                sink.finish(commit = true)
                onProgress(1.0)
            } catch (t: Throwable) {
                try {
                    sink.finish(commit = false)
                } catch (_: Throwable) {
                }
                File(outPath).delete()
                throw t
            }
        } finally {
            try {
                decoder?.stop()
            } catch (_: Throwable) {
            }
            try {
                decoder?.release()
            } catch (_: Throwable) {
            }
            try {
                extractor.release()
            } catch (_: Throwable) {
            }
        }
    }

    private interface PcmSink {
        fun init(sampleRate: Int, channels: Int)
        fun writePcm(pcm16Le: ByteArray, ptsUs: Long)
        fun finish(commit: Boolean)
    }

    private fun createPcmSink(target: String, outPath: String): PcmSink {
        File(outPath).parentFile?.mkdirs()
        return when (target) {
            "WAV" -> WavPcmSink(outPath)
            "MP3" -> Mp3PcmSink(outPath)
            "FLAC" -> FlacPcmSink(outPath)
            "M4A" -> CodecMuxerPcmSink(
                outPath = outPath,
                mimeType = MediaFormat.MIMETYPE_AUDIO_AAC,
                bitRate = 192_000,
                muxerFormat = MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            )
            "OGG", "OPUS" -> CodecMuxerPcmSink(
                outPath = outPath,
                mimeType = MediaFormat.MIMETYPE_AUDIO_OPUS,
                bitRate = 128_000,
                muxerFormat = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    MediaMuxer.OutputFormat.MUXER_OUTPUT_OGG
                } else {
                    throw UnsupportedOperationException("OGG requires Android 10+")
                },
                forceSampleRate = 48_000
            )
            "AAC" -> AdtsAacPcmSink(outPath)
            "AMR" -> AmrNbPcmSink(outPath)
            else -> throw UnsupportedOperationException("Unsupported Android audio target: $target")
        }
    }

    private class WavPcmSink(private val outPath: String) : PcmSink {
        private var fos: FileOutputStream? = null
        private var sampleRate = 44100
        private var channels = 2
        private var dataBytes = 0L

        override fun init(sampleRate: Int, channels: Int) {
            this.sampleRate = sampleRate
            this.channels = channels
            val stream = FileOutputStream(outPath)
            stream.write(ByteArray(44)) // Placeholder RIFF header
            fos = stream
        }

        override fun writePcm(pcm16Le: ByteArray, ptsUs: Long) {
            fos?.write(pcm16Le)
            dataBytes += pcm16Le.size
        }

        override fun finish(commit: Boolean) {
            try {
                fos?.flush()
                fos?.close()
            } finally {
                fos = null
            }
            if (!commit) {
                File(outPath).delete()
                return
            }
            RandomAccessFile(outPath, "rw").use { raf ->
                val byteRate = sampleRate * channels * 2
                val blockAlign = channels * 2
                val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
                header.put("RIFF".toByteArray(Charsets.US_ASCII))
                header.putInt((36L + dataBytes).coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
                header.put("WAVE".toByteArray(Charsets.US_ASCII))
                header.put("fmt ".toByteArray(Charsets.US_ASCII))
                header.putInt(16) // PCM fmt chunk size
                header.putShort(1) // AudioFormat = 1 (PCM)
                header.putShort(channels.toShort())
                header.putInt(sampleRate)
                header.putInt(byteRate)
                header.putShort(blockAlign.toShort())
                header.putShort(16) // Bits per sample
                header.put("data".toByteArray(Charsets.US_ASCII))
                header.putInt(dataBytes.coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
                raf.seek(0)
                raf.write(header.array())
            }
        }
    }

    private class Mp3PcmSink(private val outPath: String) : PcmSink {
        private var handle: Long = 0L
        private var inputChannels: Int = 2
        private var encoderChannels: Int = 2

        override fun init(sampleRate: Int, channels: Int) {
            inputChannels = channels.coerceAtLeast(1)
            encoderChannels = inputChannels.coerceIn(1, 2)
            handle = nativeCreateMp3Encoder(outPath, sampleRate, encoderChannels, 2)
            if (handle == 0L) {
                throw IllegalStateException("Failed to initialize native LAME MP3 encoder.")
            }
        }

        override fun writePcm(pcm16Le: ByteArray, ptsUs: Long) {
            if (handle == 0L) return
            val payload = if (inputChannels > 2) {
                downmixToStereo(pcm16Le, inputChannels)
            } else {
                pcm16Le
            }
            val rc = nativeEncodeMp3Pcm(handle, payload, payload.size)
            if (rc < 0) {
                throw IllegalStateException("LAME MP3 encoding failed.")
            }
        }

        override fun finish(commit: Boolean) {
            val h = handle
            handle = 0L
            if (h != 0L) {
                val ok = nativeFinishMp3Encoder(h, commit)
                if (commit && !ok) {
                    throw IllegalStateException("Failed to finalize MP3 output.")
                }
            }
        }
    }

    private class FlacPcmSink(private val outPath: String) : PcmSink {
        private var handle: Long = 0L

        override fun init(sampleRate: Int, channels: Int) {
            handle = nativeCreateFlacEncoder(outPath, sampleRate, channels.coerceIn(1, 8), 5)
            if (handle == 0L) {
                throw IllegalStateException("Failed to initialize native libFLAC encoder.")
            }
        }

        override fun writePcm(pcm16Le: ByteArray, ptsUs: Long) {
            if (handle == 0L) return
            if (!nativeEncodeFlacPcm(handle, pcm16Le, pcm16Le.size)) {
                throw IllegalStateException("libFLAC encoding failed.")
            }
        }

        override fun finish(commit: Boolean) {
            val h = handle
            handle = 0L
            if (h != 0L) {
                val ok = nativeFinishFlacEncoder(h, commit)
                if (commit && !ok) {
                    throw IllegalStateException("Failed to finalize FLAC output.")
                }
            }
        }
    }

    private open class CodecMuxerPcmSink(
        private val outPath: String,
        private val mimeType: String,
        private val bitRate: Int,
        private val muxerFormat: Int,
        private val forceSampleRate: Int? = null,
        private val forceChannels: Int? = null
    ) : PcmSink {
        protected var encoder: MediaCodec? = null
        private var muxer: MediaMuxer? = null
        private var muxerTrackIndex = -1
        private var muxerStarted = false
        private var srcSampleRate = 44100
        private var srcChannels = 2
        private var dstSampleRate = 44100
        private var dstChannels = 2
        private var samplesFed = 0L

        override fun init(sampleRate: Int, channels: Int) {
            srcSampleRate = sampleRate
            srcChannels = channels.coerceAtLeast(1)
            dstSampleRate = forceSampleRate ?: sampleRate
            dstChannels = (forceChannels ?: channels).coerceIn(1, 2)

            val format = MediaFormat.createAudioFormat(mimeType, dstSampleRate, dstChannels).apply {
                setInteger(MediaFormat.KEY_BIT_RATE, bitRate)
                if (mimeType == MediaFormat.MIMETYPE_AUDIO_AAC) {
                    setInteger(
                        MediaFormat.KEY_AAC_PROFILE,
                        MediaCodecInfo.CodecProfileLevel.AACObjectLC
                    )
                }
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 65536)
            }
            val codec = MediaCodec.createEncoderByType(mimeType)
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            encoder = codec
            openContainer()
        }

        protected open fun openContainer() {
            muxer = MediaMuxer(outPath, muxerFormat)
        }

        protected open fun onOutputFormat(format: MediaFormat) {
            val m = muxer ?: return
            if (!muxerStarted) {
                muxerTrackIndex = m.addTrack(format)
                m.start()
                muxerStarted = true
            }
        }

        protected open fun writeEncodedSample(buffer: ByteBuffer, info: MediaCodec.BufferInfo) {
            val m = muxer ?: return
            if (muxerStarted && info.size > 0) {
                m.writeSampleData(muxerTrackIndex, buffer, info)
            }
        }

        protected open fun closeContainer(commit: Boolean) {
            try {
                if (muxerStarted) {
                    muxer?.stop()
                }
            } catch (_: Throwable) {
            }
            try {
                muxer?.release()
            } catch (_: Throwable) {
            }
            muxer = null
            if (!commit) {
                File(outPath).delete()
            }
        }

        override fun writePcm(pcm16Le: ByteArray, ptsUs: Long) {
            val payload = resampleAndMixIfNeeded(
                pcm16Le, srcSampleRate, srcChannels, dstSampleRate, dstChannels
            )
            feedEncoder(payload, endOfStream = false)
        }

        override fun finish(commit: Boolean) {
            try {
                if (commit && encoder != null) {
                    feedEncoder(ByteArray(0), endOfStream = true)
                }
            } finally {
                try {
                    encoder?.stop()
                } catch (_: Throwable) {
                }
                try {
                    encoder?.release()
                } catch (_: Throwable) {
                }
                encoder = null
                closeContainer(commit)
            }
        }

        private fun feedEncoder(data: ByteArray, endOfStream: Boolean) {
            val codec = encoder ?: return
            var offset = 0
            val info = MediaCodec.BufferInfo()
            var eosSent = false

            while (offset < data.size || (endOfStream && !eosSent)) {
                val inIdx = codec.dequeueInputBuffer(10_000)
                if (inIdx >= 0) {
                    val inBuf = codec.getInputBuffer(inIdx)!!
                    inBuf.clear()
                    if (offset < data.size) {
                        val toWrite = minOf(inBuf.remaining(), data.size - offset)
                        inBuf.put(data, offset, toWrite)
                        val pts = samplesFed * 1_000_000L / dstSampleRate
                        val frameSamples = toWrite / (2 * dstChannels)
                        samplesFed += frameSamples
                        offset += toWrite
                        codec.queueInputBuffer(inIdx, 0, toWrite, pts, 0)
                    } else if (endOfStream) {
                        val pts = samplesFed * 1_000_000L / dstSampleRate
                        codec.queueInputBuffer(
                            inIdx, 0, 0, pts, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                        )
                        eosSent = true
                    }
                }

                drainEncoder(codec, info, waitForEos = endOfStream && eosSent)
            }
        }

        private fun drainEncoder(
            codec: MediaCodec,
            info: MediaCodec.BufferInfo,
            waitForEos: Boolean
        ) {
            while (true) {
                val outIdx = codec.dequeueOutputBuffer(info, if (waitForEos) 10_000 else 0)
                when {
                    outIdx == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                        if (!waitForEos) break
                    }
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        onOutputFormat(codec.outputFormat)
                    }
                    outIdx >= 0 -> {
                        val outBuf = codec.getOutputBuffer(outIdx)
                        if (outBuf != null && info.size > 0 &&
                            (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0
                        ) {
                            outBuf.position(info.offset)
                            outBuf.limit(info.offset + info.size)
                            writeEncodedSample(outBuf, info)
                        }
                        codec.releaseOutputBuffer(outIdx, false)
                        if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            break
                        }
                    }
                }
            }
        }
    }

    private class AdtsAacPcmSink(private val outPath: String) : CodecMuxerPcmSink(
        outPath = outPath,
        mimeType = MediaFormat.MIMETYPE_AUDIO_AAC,
        bitRate = 192_000,
        muxerFormat = MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
    ) {
        private var fos: FileOutputStream? = null
        private var sampleRateHz = 44100
        private var channelCount = 2

        override fun init(sampleRate: Int, channels: Int) {
            sampleRateHz = sampleRate
            channelCount = channels.coerceIn(1, 2)
            super.init(sampleRate, channels)
        }

        override fun openContainer() {
            fos = FileOutputStream(outPath)
        }

        override fun onOutputFormat(format: MediaFormat) {
            if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                sampleRateHz = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            }
            if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                channelCount = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            }
        }

        override fun writeEncodedSample(buffer: ByteBuffer, info: MediaCodec.BufferInfo) {
            val stream = fos ?: return
            val packetLen = info.size + 7
            val adts = ByteArray(7)
            val freqIdx = adtsFreqIndex(sampleRateHz)
            val profile = 2 // AAC LC
            adts[0] = 0xFF.toByte()
            adts[1] = 0xF9.toByte()
            adts[2] = (((profile - 1) shl 6) or (freqIdx shl 2) or (channelCount shr 2)).toByte()
            adts[3] = (((channelCount and 3) shl 6) or (packetLen shr 11)).toByte()
            adts[4] = ((packetLen and 0x7FF) shr 3).toByte()
            adts[5] = (((packetLen and 7) shl 5) or 0x1F).toByte()
            adts[6] = 0xFC.toByte()
            stream.write(adts)
            val payload = ByteArray(info.size)
            buffer.get(payload)
            stream.write(payload)
        }

        override fun closeContainer(commit: Boolean) {
            try {
                fos?.flush()
                fos?.close()
            } finally {
                fos = null
            }
            if (!commit) {
                File(outPath).delete()
            }
        }

        private fun adtsFreqIndex(rate: Int): Int = when (rate) {
            96000 -> 0
            88200 -> 1
            64000 -> 2
            48000 -> 3
            44100 -> 4
            32000 -> 5
            24000 -> 6
            22050 -> 7
            16000 -> 8
            12000 -> 9
            11025 -> 10
            8000 -> 11
            else -> 4
        }
    }

    private class AmrNbPcmSink(private val outPath: String) : CodecMuxerPcmSink(
        outPath = outPath,
        mimeType = MediaFormat.MIMETYPE_AUDIO_AMR_NB,
        bitRate = 12_200,
        muxerFormat = MediaMuxer.OutputFormat.MUXER_OUTPUT_3GPP,
        forceSampleRate = 8_000,
        forceChannels = 1
    ) {
        private var fos: FileOutputStream? = null

        override fun openContainer() {
            fos = FileOutputStream(outPath).apply {
                write("#!AMR\n".toByteArray(Charsets.US_ASCII))
            }
        }

        override fun onOutputFormat(format: MediaFormat) {}

        override fun writeEncodedSample(buffer: ByteBuffer, info: MediaCodec.BufferInfo) {
            val stream = fos ?: return
            val payload = ByteArray(info.size)
            buffer.get(payload)
            stream.write(payload)
        }

        override fun closeContainer(commit: Boolean) {
            try {
                fos?.flush()
                fos?.close()
            } finally {
                fos = null
            }
            if (!commit) {
                File(outPath).delete()
            }
        }
    }

    private fun downmixToStereo(pcm16Le: ByteArray, srcChannels: Int): ByteArray {
        val frames = pcm16Le.size / (2 * srcChannels)
        val out = ByteArray(frames * 4)
        val inBuf = ByteBuffer.wrap(pcm16Le).order(ByteOrder.LITTLE_ENDIAN)
        val outBuf = ByteBuffer.wrap(out).order(ByteOrder.LITTLE_ENDIAN)
        for (f in 0 until frames) {
            val base = f * srcChannels
            val left = inBuf.getShort(base * 2)
            val right = inBuf.getShort((base + 1) * 2)
            outBuf.putShort(left)
            outBuf.putShort(right)
        }
        return out
    }

    private fun resampleAndMixIfNeeded(
        pcm16Le: ByteArray,
        srcRate: Int,
        srcChannels: Int,
        dstRate: Int,
        dstChannels: Int
    ): ByteArray {
        if (srcRate == dstRate && srcChannels == dstChannels) return pcm16Le
        val srcFrames = pcm16Le.size / (2 * srcChannels)
        if (srcFrames <= 0) return ByteArray(0)
        val dstFrames = ((srcFrames.toLong() * dstRate) / srcRate).toInt().coerceAtLeast(1)
        val inBuf = ByteBuffer.wrap(pcm16Le).order(ByteOrder.LITTLE_ENDIAN)
        val out = ByteArray(dstFrames * 2 * dstChannels)
        val outBuf = ByteBuffer.wrap(out).order(ByteOrder.LITTLE_ENDIAN)

        for (i in 0 until dstFrames) {
            val srcPos = (i.toDouble() * srcRate / dstRate).toInt().coerceIn(0, srcFrames - 1)
            val baseIdx = srcPos * srcChannels
            if (dstChannels == 1) {
                var sum = 0
                for (c in 0 until srcChannels) {
                    sum += inBuf.getShort((baseIdx + c) * 2).toInt()
                }
                outBuf.putShort((sum / srcChannels).coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort())
            } else {
                val l = inBuf.getShort(baseIdx * 2)
                val r = if (srcChannels > 1) inBuf.getShort((baseIdx + 1) * 2) else l
                outBuf.putShort(l)
                outBuf.putShort(r)
            }
        }
        return out
    }
}
