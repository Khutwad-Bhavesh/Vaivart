package com.vaivart.app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.system.Os
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.media3.transformer.Transformer
import com.vaivart.app.docs.AndroidImagePdfBridge
import com.vaivart.app.intent.ShareIntentHandler
import com.vaivart.app.media.Media3Converter
import com.vaivart.app.media.NativeAudioEncoder
import com.vaivart.app.service.ConversionForegroundService
import com.vaivart.app.storage.OutputStorageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "vaivart/android"
        private const val EVENT_CHANNEL = "vaivart/android_events"
        private const val REQ_SAF_FOLDER = 9101
        private const val REQ_LEGACY_WRITE = 9102
        private const val REQ_MEDIA_LIBRARY = 9103
        private const val REQ_POST_NOTIFICATIONS = 9104
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var eventSink: EventChannel.EventSink? = null
    private var pendingSafResult: MethodChannel.Result? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private val pendingInitialShares = mutableListOf<String>()

    private val activeCancelFlags = ConcurrentHashMap<String, AtomicBoolean>()
    private val activeTransformers = ConcurrentHashMap<String, AtomicReference<Transformer?>>()

    override fun onCreate(savedInstanceState: Bundle?) {
        try {
            Os.setenv("HOME", filesDir.absolutePath, true)
            Os.setenv("TMPDIR", cacheDir.absolutePath, true)
            val stagingDir = OutputStorageManager.getStagingDir(this)
            Os.setenv("VAIVART_STAGING_DIR", stagingDir.absolutePath, true)
        } catch (_: Throwable) {
        }
        super.onCreate(savedInstanceState)

        // Purge any orphaned staging/incoming files left behind by prior crashes,
        // then inspect cold-start share/open intent.
        worker.execute {
            OutputStorageManager.clearTempCache(applicationContext)
            val shared = ShareIntentHandler.extractStagedPaths(applicationContext, intent)
            if (shared.isNotEmpty()) {
                synchronized(pendingInitialShares) {
                    pendingInitialShares.addAll(shared)
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        worker.execute {
            val shared = ShareIntentHandler.extractStagedPaths(applicationContext, intent)
            if (shared.isNotEmpty()) {
                val sink = eventSink
                if (sink != null) {
                    emitEvent(mapOf("type" to "sharedFiles", "paths" to shared))
                } else {
                    synchronized(pendingInitialShares) {
                        pendingInitialShares.addAll(shared)
                    }
                }
            }
        }
    }

    override fun onDestroy() {
        cancelAllActiveJobs()
        ConversionForegroundService.registerCancelHandler(null)
        ConversionForegroundService.stop(applicationContext)
        worker.shutdownNow()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        ConversionForegroundService.registerCancelHandler {
            cancelAllActiveJobs()
            emitEvent(mapOf("type" to "cancelRequested"))
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                handleMethodCall(call, result)
            }
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getPaths" -> {
                val stagingDir = OutputStorageManager.getStagingDir(this)
                val safInfo = OutputStorageManager.getSafFolderInfo(this)
                result.success(
                    mapOf(
                        "filesDir" to filesDir.absolutePath,
                        "cacheDir" to cacheDir.absolutePath,
                        "stagingDir" to stagingDir.absolutePath,
                        "sdkInt" to Build.VERSION.SDK_INT,
                        "safUri" to safInfo["uri"],
                        "safLabel" to safInfo["label"]
                    )
                )
            }

            "getDeviceCapabilities" -> {
                worker.execute {
                    val caps = HashMap<String, Any?>(Media3Converter.queryCodecCapabilities())
                    caps["sdkInt"] = Build.VERSION.SDK_INT
                    caps["allowMediaLibraryScan"] = BuildConfig.ALLOW_MEDIA_LIBRARY_SCAN
                    caps["audioEncoders"] = NativeAudioEncoder.getEncoderVersions()
                    caps["hasLegacyWritePermission"] =
                        OutputStorageManager.hasLegacyWritePermission(applicationContext)
                    caps["hasMediaLibraryPermission"] = hasMediaLibraryPermission()
                    caps["hasNotificationPermission"] = hasNotificationPermission()
                    val safInfo = OutputStorageManager.getSafFolderInfo(applicationContext)
                    caps["safUri"] = safInfo["uri"]
                    caps["safLabel"] = safInfo["label"]
                    mainHandler.post { result.success(caps) }
                }
            }

            "consumeInitialSharedFiles" -> {
                val items = synchronized(pendingInitialShares) {
                    val copy = pendingInitialShares.toList()
                    pendingInitialShares.clear()
                    copy
                }
                result.success(items)
            }

            "pickSafOutputFolder" -> {
                if (pendingSafResult != null) {
                    result.error("BUSY", "Folder picker already active", null)
                    return
                }
                pendingSafResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
                    )
                }
                @Suppress("DEPRECATION")
                startActivityForResult(intent, REQ_SAF_FOLDER)
            }

            "clearCustomOutputFolder" -> {
                OutputStorageManager.clearSafFolder(this)
                result.success(true)
            }

            "ensureLegacyWritePermission" -> {
                if (OutputStorageManager.hasLegacyWritePermission(this)) {
                    result.success(true)
                    return
                }
                if (pendingPermissionResult != null) {
                    result.success(false)
                    return
                }
                pendingPermissionResult = result
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                    REQ_LEGACY_WRITE
                )
            }

            "requestMediaLibraryPermission" -> {
                if (!BuildConfig.ALLOW_MEDIA_LIBRARY_SCAN) {
                    result.success(false)
                    return
                }
                if (hasMediaLibraryPermission()) {
                    result.success(true)
                    return
                }
                if (pendingPermissionResult != null) {
                    result.success(false)
                    return
                }
                val perms = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    arrayOf(
                        Manifest.permission.READ_MEDIA_IMAGES,
                        Manifest.permission.READ_MEDIA_VIDEO,
                        Manifest.permission.READ_MEDIA_AUDIO,
                        Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED
                    )
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    arrayOf(
                        Manifest.permission.READ_MEDIA_IMAGES,
                        Manifest.permission.READ_MEDIA_VIDEO,
                        Manifest.permission.READ_MEDIA_AUDIO
                    )
                } else {
                    arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
                }
                pendingPermissionResult = result
                ActivityCompat.requestPermissions(this, perms, REQ_MEDIA_LIBRARY)
            }

            "requestNotificationPermissionIfNeeded" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    !hasNotificationPermission() &&
                    pendingPermissionResult == null
                ) {
                    pendingPermissionResult = result
                    ActivityCompat.requestPermissions(
                        this,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        REQ_POST_NOTIFICATIONS
                    )
                } else {
                    result.success(hasNotificationPermission())
                }
            }

            "startForegroundBatch" -> {
                val title = call.argument<String>("title") ?: "Converting files"
                val subtitle = call.argument<String>("subtitle") ?: "Working offline..."
                val percent = call.argument<Int>("percent") ?: -1
                ConversionForegroundService.startOrUpdate(applicationContext, title, subtitle, percent)
                result.success(true)
            }

            "stopForegroundBatch" -> {
                ConversionForegroundService.stop(applicationContext)
                result.success(true)
            }

            "exportToOutput" -> {
                val stagingPath = call.argument<String>("stagingPath")
                val preferredName = call.argument<String>("preferredName")
                if (stagingPath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "stagingPath is required", null)
                    return
                }
                worker.execute {
                    try {
                        val exported = OutputStorageManager.exportStagingFile(
                            applicationContext,
                            File(stagingPath),
                            preferredName
                        )
                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "displayPath" to exported.displayPath,
                                    "contentUri" to exported.contentUri,
                                    "fileName" to exported.fileName
                                )
                            )
                        }
                    } catch (e: Throwable) {
                        mainHandler.post {
                            result.error("EXPORT_FAILED", e.message, null)
                        }
                    }
                }
            }

            "openOutput" -> {
                val target = call.argument<String>("uriOrPath")
                val hint = call.argument<String>("fileNameHint")
                if (target.isNullOrBlank()) {
                    result.success(false)
                    return
                }
                result.success(OutputStorageManager.openOutput(this, target, hint))
            }

            "shareOutput" -> {
                val target = call.argument<String>("uriOrPath")
                val hint = call.argument<String>("fileNameHint")
                if (target.isNullOrBlank()) {
                    result.success(false)
                    return
                }
                result.success(OutputStorageManager.shareOutput(this, target, hint))
            }

            "outputExists" -> {
                val target = call.argument<String>("uriOrPath")
                if (target.isNullOrBlank()) {
                    result.success(false)
                    return
                }
                worker.execute {
                    val exists = OutputStorageManager.outputExists(applicationContext, target)
                    mainHandler.post { result.success(exists) }
                }
            }

            "openUrl" -> {
                val url = call.argument<String>("url")
                if (url.isNullOrBlank()) {
                    result.success(false)
                    return
                }
                val ok = try {
                    startActivity(
                        Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                    )
                    true
                } catch (_: Throwable) {
                    false
                }
                result.success(ok)
            }

            "convertMedia" -> {
                val jobId = call.argument<String>("jobId") ?: System.nanoTime().toString()
                val sourcePath = call.argument<String>("sourcePath")
                val outPath = call.argument<String>("outPath")
                val targetFormat = call.argument<String>("targetFormat")
                val resolution = call.argument<String>("resolution")
                if (sourcePath.isNullOrBlank() || outPath.isNullOrBlank() || targetFormat.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "sourcePath, outPath, and targetFormat are required", null)
                    return
                }

                val cancelFlag = AtomicBoolean(false)
                val transformerRef = AtomicReference<Transformer?>(null)
                activeCancelFlags[jobId] = cancelFlag
                activeTransformers[jobId] = transformerRef

                worker.execute {
                    try {
                        Media3Converter.convertVideo(
                            context = applicationContext,
                            sourcePath = sourcePath,
                            outPath = outPath,
                            targetFormat = targetFormat,
                            resolution = resolution,
                            cancelFlag = cancelFlag,
                            onActiveTransformer = { t -> transformerRef.set(t) },
                            onProgress = { progress ->
                                emitProgress(jobId, progress, "Converting to $targetFormat")
                            }
                        )
                        mainHandler.post { result.success(outPath) }
                    } catch (e: Throwable) {
                        mainHandler.post {
                            result.error("MEDIA_FAILED", e.message, null)
                        }
                    } finally {
                        activeCancelFlags.remove(jobId)
                        activeTransformers.remove(jobId)
                    }
                }
            }

            "mergeVideos" -> {
                val jobId = call.argument<String>("jobId") ?: "video_merge"
                val sourcePaths = call.argument<List<String>>("sourcePaths")
                val outPath = call.argument<String>("outPath")
                if (sourcePaths.isNullOrEmpty() || outPath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "sourcePaths and outPath are required", null)
                    return
                }

                val cancelFlag = AtomicBoolean(false)
                val transformerRef = AtomicReference<Transformer?>(null)
                activeCancelFlags[jobId] = cancelFlag
                activeTransformers[jobId] = transformerRef

                worker.execute {
                    try {
                        Media3Converter.mergeVideos(
                            context = applicationContext,
                            sourcePaths = sourcePaths,
                            outPath = outPath,
                            cancelFlag = cancelFlag,
                            onActiveTransformer = { t -> transformerRef.set(t) },
                            onProgress = { progress ->
                                emitProgress(jobId, progress, "Merging ${sourcePaths.size} videos")
                            }
                        )
                        mainHandler.post { result.success(outPath) }
                    } catch (e: Throwable) {
                        mainHandler.post {
                            result.error("VIDEO_MERGE_FAILED", e.message, null)
                        }
                    } finally {
                        activeCancelFlags.remove(jobId)
                        activeTransformers.remove(jobId)
                    }
                }
            }

            "cancelJob" -> {
                val jobId = call.argument<String>("jobId")
                if (jobId.isNullOrBlank()) {
                    cancelAllActiveJobs()
                } else {
                    cancelJob(jobId)
                }
                result.success(true)
            }

            "decodeAndConvertImage" -> {
                val sourcePath = call.argument<String>("sourcePath")
                val outPath = call.argument<String>("outPath")
                val targetFormat = call.argument<String>("targetFormat") ?: "png"
                val targetWidth = call.argument<Int>("targetWidth")
                val targetHeight = call.argument<Int>("targetHeight")
                if (sourcePath.isNullOrBlank() || outPath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "sourcePath and outPath are required", null)
                    return
                }
                worker.execute {
                    try {
                        AndroidImagePdfBridge.convertImage(
                            sourcePath = sourcePath,
                            outPath = outPath,
                            targetFormat = targetFormat,
                            targetWidth = targetWidth,
                            targetHeight = targetHeight
                        )
                        mainHandler.post { result.success(outPath) }
                    } catch (e: Throwable) {
                        mainHandler.post { result.error("IMAGE_FAILED", e.message, null) }
                    }
                }
            }

            "prepareImageForPdf" -> {
                val sourcePath = call.argument<String>("sourcePath")
                val outPath = call.argument<String>("outPath")
                val maxDim = call.argument<Int>("maxDimension") ?: 2400
                if (sourcePath.isNullOrBlank() || outPath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "sourcePath and outPath are required", null)
                    return
                }
                worker.execute {
                    try {
                        AndroidImagePdfBridge.prepareImageForPdf(sourcePath, outPath, maxDim)
                        val actualOut = if (File(outPath).exists()) {
                            outPath
                        } else {
                            // If alpha image was encoded as png or jpg
                            outPath
                        }
                        mainHandler.post { result.success(actualOut) }
                    } catch (e: Throwable) {
                        mainHandler.post { result.error("IMAGE_PREP_FAILED", e.message, null) }
                    }
                }
            }

            "getPdfPageCount" -> {
                val sourcePath = call.argument<String>("sourcePath")
                if (sourcePath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "sourcePath is required", null)
                    return
                }
                worker.execute {
                    try {
                        val count = AndroidImagePdfBridge.getPdfPageCount(sourcePath)
                        mainHandler.post { result.success(count) }
                    } catch (e: Throwable) {
                        mainHandler.post { result.error("PDF_INFO_FAILED", e.message, null) }
                    }
                }
            }

            "renderPdfPages" -> {
                val jobId = call.argument<String>("jobId") ?: "pdf_render"
                val sourcePath = call.argument<String>("sourcePath")
                val outDir = call.argument<String>("outDir")
                val baseName = call.argument<String>("baseName") ?: "page"
                val format = call.argument<String>("format") ?: "png"
                val dpi = call.argument<Int>("dpi") ?: 200
                val pages = call.argument<List<Int>>("pages")
                val bundleZip = call.argument<Boolean>("bundleZip") ?: false
                if (sourcePath.isNullOrBlank() || outDir.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "sourcePath and outDir are required", null)
                    return
                }
                worker.execute {
                    try {
                        val paths = AndroidImagePdfBridge.renderPdfPages(
                            sourcePath = sourcePath,
                            outDir = outDir,
                            baseName = baseName,
                            format = format,
                            dpi = dpi,
                            pagesOneBased = pages,
                            bundleZip = bundleZip,
                            onProgress = { p -> emitProgress(jobId, p, "Rendering PDF pages") }
                        )
                        mainHandler.post { result.success(paths) }
                    } catch (e: Throwable) {
                        mainHandler.post { result.error("PDF_RENDER_FAILED", e.message, null) }
                    }
                }
            }

            "renderHtmlToPdf" -> {
                val sourcePath = call.argument<String>("sourcePath")
                val outPath = call.argument<String>("outPath")
                if (sourcePath.isNullOrBlank() || outPath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "sourcePath and outPath are required", null)
                    return
                }
                worker.execute {
                    try {
                        AndroidImagePdfBridge.renderHtmlToPdf(applicationContext, sourcePath, outPath)
                        mainHandler.post { result.success(outPath) }
                    } catch (e: Throwable) {
                        mainHandler.post { result.error("HTML_PDF_FAILED", e.message, null) }
                    }
                }
            }

            "getCacheUsageBytes" -> {
                worker.execute {
                    val bytes = OutputStorageManager.getCacheUsageBytes(applicationContext)
                    mainHandler.post { result.success(bytes) }
                }
            }

            "clearTempCache" -> {
                worker.execute {
                    val remaining = OutputStorageManager.clearTempCache(applicationContext)
                    mainHandler.post { result.success(remaining) }
                }
            }

            "deleteCachedFile" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.success(false)
                    return
                }
                worker.execute {
                    val deleted = OutputStorageManager.deleteIfInsideCache(
                        applicationContext,
                        File(path)
                    )
                    mainHandler.post { result.success(deleted) }
                }
            }

            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_SAF_FOLDER) {
            val res = pendingSafResult
            pendingSafResult = null
            if (res == null) return
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                try {
                    val info = OutputStorageManager.saveSafFolder(this, data.data!!)
                    res.success(info)
                } catch (e: Throwable) {
                    res.error("SAF_FAILED", e.message, null)
                }
            } else {
                res.success(null)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val res = pendingPermissionResult ?: return
        pendingPermissionResult = null
        when (requestCode) {
            REQ_LEGACY_WRITE -> res.success(OutputStorageManager.hasLegacyWritePermission(this))
            REQ_MEDIA_LIBRARY -> res.success(hasMediaLibraryPermission())
            REQ_POST_NOTIFICATIONS -> res.success(hasNotificationPermission())
            else -> res.success(false)
        }
    }

    private fun hasMediaLibraryPermission(): Boolean {
        if (!BuildConfig.ALLOW_MEDIA_LIBRARY_SCAN) return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.READ_MEDIA_IMAGES) ==
                PackageManager.PERMISSION_GRANTED ||
                ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED
                ) == PackageManager.PERMISSION_GRANTED
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.READ_MEDIA_IMAGES) ==
                PackageManager.PERMISSION_GRANTED ||
                ContextCompat.checkSelfPermission(this, Manifest.permission.READ_MEDIA_VIDEO) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            ContextCompat.checkSelfPermission(this, Manifest.permission.READ_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        }
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun cancelJob(jobId: String) {
        activeCancelFlags[jobId]?.set(true)
        mainHandler.post {
            try {
                activeTransformers[jobId]?.get()?.cancel()
            } catch (_: Throwable) {
            }
        }
    }

    private fun cancelAllActiveJobs() {
        for (key in activeCancelFlags.keys.toList()) {
            cancelJob(key)
        }
    }

    private fun emitProgress(jobId: String, progress: Double, stage: String) {
        emitEvent(
            mapOf(
                "type" to "progress",
                "jobId" to jobId,
                "progress" to progress,
                "stage" to stage
            )
        )
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            try {
                eventSink?.success(payload)
            } catch (_: Throwable) {
            }
        }
    }
}
