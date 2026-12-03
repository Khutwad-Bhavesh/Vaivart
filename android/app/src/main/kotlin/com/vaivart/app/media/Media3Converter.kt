package com.vaivart.app.media

import android.content.Context
import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Effect
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.Metadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.MediaFormatUtil
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.muxer.Muxer
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import com.google.common.collect.ImmutableList
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/**
 * Hardware-accelerated Android Media3 Transformer wrapper for video transcoding,
 * resolution scaling, audio extraction, and smart mixed-clip video concatenation.
 */
@OptIn(UnstableApi::class)
object Media3Converter {
    private val mainHandler = Handler(Looper.getMainLooper())

    fun queryCodecCapabilities(): Map<String, Boolean> {
        val list = MediaCodecList(MediaCodecList.REGULAR_CODECS)
        var hasH264Hw = false
        var hasHevcHw = false
        var hasVp9Enc = false
        var hasVp8Enc = false
        var hasAacEnc = false
        var hasOpusEnc = false

        for (info in list.codecInfos) {
            if (!info.isEncoder) continue
            val isHw = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                info.isHardwareAccelerated
            } else {
                !info.name.startsWith("OMX.google.") && !info.name.startsWith("c2.android.")
            }
            for (type in info.supportedTypes) {
                when (type.lowercase()) {
                    MediaFormat.MIMETYPE_VIDEO_AVC -> if (isHw) hasH264Hw = true
                    MediaFormat.MIMETYPE_VIDEO_HEVC -> if (isHw) hasHevcHw = true
                    MediaFormat.MIMETYPE_VIDEO_VP9 -> hasVp9Enc = true
                    MediaFormat.MIMETYPE_VIDEO_VP8 -> hasVp8Enc = true
                    MediaFormat.MIMETYPE_AUDIO_AAC -> hasAacEnc = true
                    MediaFormat.MIMETYPE_AUDIO_OPUS -> hasOpusEnc = true
                }
            }
        }

        return mapOf(
            "h264Hw" to hasH264Hw,
            "hevcHw" to hasHevcHw,
            "vp9Enc" to hasVp9Enc,
            "vp8Enc" to hasVp8Enc,
            "aacEnc" to hasAacEnc,
            "opusEnc" to hasOpusEnc,
            "opusOggMux" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
        )
    }

    fun convertVideo(
        context: Context,
        sourcePath: String,
        outPath: String,
        targetFormat: String,
        resolution: String?,
        cancelFlag: AtomicBoolean,
        onActiveTransformer: (Transformer?) -> Unit,
        onProgress: (Double) -> Unit
    ) {
        val target = targetFormat.uppercase()
        if (target == "GIF") {
            GifExporter.exportVideoToGif(
                sourcePath = sourcePath,
                outPath = outPath,
                resolution = resolution,
                cancelFlag = cancelFlag,
                onProgress = onProgress
            )
            return
        }

        val audioTargets = setOf("MP3", "WAV", "M4A", "AAC", "FLAC", "OGG", "OPUS", "AMR")
        if (audioTargets.contains(target)) {
            NativeAudioEncoder.convertAudio(
                sourcePath = sourcePath,
                outPath = outPath,
                targetFormat = target,
                cancelFlag = cancelFlag,
                onProgress = onProgress
            )
            return
        }

        val videoEffects = buildResolutionEffects(resolution)
        val mediaItem = MediaItem.fromUri(Uri.fromFile(File(sourcePath)))
        val editedItem = EditedMediaItem.Builder(mediaItem)
            .setEffects(Effects(emptyList(), videoEffects))
            .build()

        val videoMime: String
        val audioMime: String
        val muxerFactory: Muxer.Factory?

        when (target) {
            "WEBM" -> {
                val caps = queryCodecCapabilities()
                videoMime = when {
                    caps["vp9Enc"] == true -> MimeTypes.VIDEO_VP9
                    caps["vp8Enc"] == true -> MimeTypes.VIDEO_VP8
                    else -> throw UnsupportedOperationException(
                        "This device has no VP8/VP9 encoder for WebM output."
                    )
                }
                audioMime = MimeTypes.AUDIO_OPUS
                muxerFactory = PlatformMuxerFactory(
                    outputFormat = MediaMuxer.OutputFormat.MUXER_OUTPUT_WEBM,
                    videoMimes = listOf(MimeTypes.VIDEO_VP9, MimeTypes.VIDEO_VP8),
                    audioMimes = listOf(MimeTypes.AUDIO_OPUS, MimeTypes.AUDIO_VORBIS)
                )
            }
            "3GP" -> {
                videoMime = MimeTypes.VIDEO_H264
                audioMime = MimeTypes.AUDIO_AAC
                muxerFactory = PlatformMuxerFactory(
                    outputFormat = MediaMuxer.OutputFormat.MUXER_OUTPUT_3GPP,
                    videoMimes = listOf(MimeTypes.VIDEO_H264, MimeTypes.VIDEO_H263),
                    audioMimes = listOf(MimeTypes.AUDIO_AAC, MimeTypes.AUDIO_AMR_NB)
                )
            }
            "MOV", "MP4" -> {
                videoMime = MimeTypes.VIDEO_H264
                audioMime = MimeTypes.AUDIO_AAC
                muxerFactory = null // Default Media3 MP4 muxer
            }
            else -> throw UnsupportedOperationException(
                "Unsupported Android native video target: $target"
            )
        }

        runTransformer(
            context = context,
            outPath = outPath,
            videoMime = videoMime,
            audioMime = audioMime,
            customMuxerFactory = muxerFactory,
            cancelFlag = cancelFlag,
            onActiveTransformer = onActiveTransformer,
            onProgress = onProgress
        ) { transformer ->
            transformer.start(editedItem, outPath)
        }
    }

    fun mergeVideos(
        context: Context,
        sourcePaths: List<String>,
        outPath: String,
        cancelFlag: AtomicBoolean,
        onActiveTransformer: (Transformer?) -> Unit,
        onProgress: (Double) -> Unit
    ) {
        if (sourcePaths.size < 2) {
            throw IllegalArgumentException("At least 2 videos are required to merge.")
        }

        val editedItems = sourcePaths.map { path ->
            EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(File(path)))).build()
        }
        val sequence = EditedMediaItemSequence(editedItems)
        val composition = Composition.Builder(listOf(sequence)).build()

        runTransformer(
            context = context,
            outPath = outPath,
            videoMime = MimeTypes.VIDEO_H264,
            audioMime = MimeTypes.AUDIO_AAC,
            customMuxerFactory = null,
            cancelFlag = cancelFlag,
            onActiveTransformer = onActiveTransformer,
            onProgress = onProgress
        ) { transformer ->
            transformer.start(composition, outPath)
        }
    }

    private fun runTransformer(
        context: Context,
        outPath: String,
        videoMime: String,
        audioMime: String,
        customMuxerFactory: Muxer.Factory?,
        cancelFlag: AtomicBoolean,
        onActiveTransformer: (Transformer?) -> Unit,
        onProgress: (Double) -> Unit,
        starter: (Transformer) -> Unit
    ) {
        if (cancelFlag.get()) {
            throw InterruptedException("Conversion cancelled")
        }

        File(outPath).parentFile?.mkdirs()
        val latch = CountDownLatch(1)
        val errorRef = AtomicReference<Throwable?>(null)
        val transformerRef = AtomicReference<Transformer?>(null)
        val progressHolder = ProgressHolder()

        val progressTicker = object : Runnable {
            override fun run() {
                val t = transformerRef.get() ?: return
                if (cancelFlag.get()) {
                    try {
                        t.cancel()
                    } catch (_: Throwable) {
                    }
                    errorRef.compareAndSet(null, InterruptedException("Conversion cancelled"))
                    latch.countDown()
                    return
                }
                val state = t.getProgress(progressHolder)
                if (state == Transformer.PROGRESS_STATE_AVAILABLE) {
                    onProgress((progressHolder.progress / 100.0).coerceIn(0.0, 0.99))
                }
                if (latch.count > 0) {
                    mainHandler.postDelayed(this, 200L)
                }
            }
        }

        mainHandler.post {
            try {
                if (cancelFlag.get()) {
                    errorRef.set(InterruptedException("Conversion cancelled"))
                    latch.countDown()
                    return@post
                }

                val builder = Transformer.Builder(context.applicationContext)
                    .setVideoMimeType(videoMime)
                    .setAudioMimeType(audioMime)
                    .addListener(object : Transformer.Listener {
                        override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                            onProgress(1.0)
                            latch.countDown()
                        }

                        override fun onError(
                            composition: Composition,
                            exportResult: ExportResult,
                            exportException: ExportException
                        ) {
                            errorRef.compareAndSet(null, exportException)
                            latch.countDown()
                        }
                    })

                if (customMuxerFactory != null) {
                    builder.setMuxerFactory(customMuxerFactory)
                }

                val transformer = builder.build()
                transformerRef.set(transformer)
                onActiveTransformer(transformer)
                starter(transformer)
                mainHandler.postDelayed(progressTicker, 200L)
            } catch (t: Throwable) {
                errorRef.set(t)
                latch.countDown()
            }
        }

        latch.await()

        mainHandler.post {
            mainHandler.removeCallbacks(progressTicker)
            onActiveTransformer(null)
        }

        val err = errorRef.get()
        if (err != null) {
            File(outPath).delete()
            throw err
        }
    }

    private fun buildResolutionEffects(resolution: String?): List<Effect> {
        if (resolution.isNullOrBlank() || resolution.equals("original", ignoreCase = true)) {
            return emptyList()
        }
        val height = when (resolution.lowercase()) {
            "4k", "2160p" -> 2160
            "1080p" -> 1080
            "720p" -> 720
            "480p" -> 480
            "360p" -> 360
            "240p" -> 240
            else -> null
        }
        if (height != null) {
            return listOf(Presentation.createForHeight(height))
        }
        if (resolution.contains('x')) {
            val parts = resolution.split('x')
            if (parts.size == 2) {
                val w = parts[0].toIntOrNull()
                val h = parts[1].toIntOrNull()
                if (w != null && h != null && w > 0 && h > 0) {
                    return listOf(
                        Presentation.createForWidthAndHeight(
                            w,
                            h,
                            Presentation.LAYOUT_SCALE_TO_FIT
                        )
                    )
                }
            }
        }
        return emptyList()
    }

    private class PlatformMuxerFactory(
        private val outputFormat: Int,
        private val videoMimes: List<String>,
        private val audioMimes: List<String>
    ) : Muxer.Factory {
        override fun create(path: String): Muxer {
            return try {
                PlatformMuxer(MediaMuxer(path, outputFormat))
            } catch (t: Throwable) {
                throw Muxer.MuxerException("Failed to create MediaMuxer for format $outputFormat", t)
            }
        }

        override fun getSupportedSampleMimeTypes(trackType: Int): ImmutableList<String> {
            return when (trackType) {
                C.TRACK_TYPE_VIDEO -> ImmutableList.copyOf(videoMimes)
                C.TRACK_TYPE_AUDIO -> ImmutableList.copyOf(audioMimes)
                else -> ImmutableList.of()
            }
        }
    }

    private class PlatformMuxer(private val muxer: MediaMuxer) : Muxer {
        private var started = false
        private var released = false

        private class Token(val index: Int) : Muxer.TrackToken

        override fun addTrack(format: Format): Muxer.TrackToken {
            return try {
                val mediaFormat = MediaFormatUtil.createMediaFormatFromFormat(format)
                if (format.rotationDegrees != 0 && MimeTypes.isVideo(format.sampleMimeType)) {
                    muxer.setOrientationHint(format.rotationDegrees)
                }
                Token(muxer.addTrack(mediaFormat))
            } catch (t: Throwable) {
                throw Muxer.MuxerException("Failed to add track ${format.sampleMimeType}", t)
            }
        }

        override fun writeSampleData(
            trackToken: Muxer.TrackToken,
            byteBuffer: ByteBuffer,
            bufferInfo: MediaCodec.BufferInfo
        ) {
            try {
                if (!started) {
                    muxer.start()
                    started = true
                }
                val token = trackToken as Token
                muxer.writeSampleData(token.index, byteBuffer, bufferInfo)
            } catch (t: Throwable) {
                throw Muxer.MuxerException("Failed to write sample data", t)
            }
        }

        override fun addMetadataEntry(metadataEntry: Metadata.Entry) {
            // Optional metadata not required for WebM / 3GP
        }

        override fun close() {
            if (released) return
            released = true
            try {
                if (started) {
                    muxer.stop()
                }
            } catch (t: Throwable) {
                throw Muxer.MuxerException("Failed to stop MediaMuxer", t)
            } finally {
                try {
                    muxer.release()
                } catch (_: Throwable) {
                }
            }
        }
    }
}
