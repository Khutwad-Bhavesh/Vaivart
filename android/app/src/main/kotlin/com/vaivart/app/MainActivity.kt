package com.vaivart.app

import android.app.DownloadManager
import android.content.ContentValues
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.system.Os
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "vaivart/android"
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        // Initialize writable paths before the Dart VM starts so pure-Dart
        // services and background isolates resolve HOME and TMPDIR safely.
        try {
            Os.setenv("HOME", filesDir.absolutePath, true)
            Os.setenv("TMPDIR", cacheDir.absolutePath, true)
            val downloadsDir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
                ?: File(filesDir, "Downloads")
            downloadsDir.mkdirs()
            Os.setenv("VAIVART_OUTPUT_DIR", downloadsDir.absolutePath, true)
        } catch (_: Throwable) {
        }
        super.onCreate(savedInstanceState)
    }

    override fun onDestroy() {
        worker.shutdownNow()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPaths" -> {
                        val downloadsDir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
                            ?: File(filesDir, "Downloads")
                        downloadsDir.mkdirs()
                        result.success(
                            mapOf(
                                "filesDir" to filesDir.absolutePath,
                                "cacheDir" to cacheDir.absolutePath,
                                "downloadsDir" to downloadsDir.absolutePath,
                                "sdkInt" to Build.VERSION.SDK_INT
                            )
                        )
                    }

                    "exportToDownloads" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        if (sourcePath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "sourcePath is required", null)
                            return@setMethodCallHandler
                        }
                        worker.execute {
                            try {
                                val exported = exportFileToDownloads(File(sourcePath))
                                mainHandler.post { result.success(exported) }
                            } catch (e: Throwable) {
                                mainHandler.post {
                                    result.error("EXPORT_FAILED", e.message, null)
                                }
                            }
                        }
                    }

                    "openPath" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        result.success(openFileOrFolder(path))
                    }

                    "renderPdfFirstPage" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        val outPath = call.argument<String>("outPath")
                        val format = call.argument<String>("format") ?: "png"
                        val dpi = call.argument<Int>("dpi") ?: 200
                        if (sourcePath.isNullOrBlank() || outPath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "sourcePath and outPath are required", null)
                            return@setMethodCallHandler
                        }
                        worker.execute {
                            try {
                                renderPdfFirstPage(sourcePath, outPath, format, dpi)
                                mainHandler.post { result.success(outPath) }
                            } catch (e: Throwable) {
                                mainHandler.post {
                                    result.error("PDF_RENDER_FAILED", e.message, null)
                                }
                            }
                        }
                    }

                    "decodeHeicToImage" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        val outPath = call.argument<String>("outPath")
                        val format = call.argument<String>("format") ?: "jpg"
                        if (sourcePath.isNullOrBlank() || outPath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "sourcePath and outPath are required", null)
                            return@setMethodCallHandler
                        }
                        worker.execute {
                            try {
                                decodeHeicToImage(sourcePath, outPath, format)
                                mainHandler.post { result.success(outPath) }
                            } catch (e: Throwable) {
                                mainHandler.post {
                                    result.error("HEIC_DECODE_FAILED", e.message, null)
                                }
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun exportFileToDownloads(src: File): String? {
        if (!src.exists() || !src.isFile) return null
        val mime = guessMimeType(src.name)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = applicationContext.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, src.name)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(
                    MediaStore.Downloads.RELATIVE_PATH,
                    "${Environment.DIRECTORY_DOWNLOADS}/Vaivart"
                )
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: return null
            try {
                resolver.openOutputStream(uri)?.use { out ->
                    src.inputStream().use { input ->
                        input.copyTo(out)
                    }
                } ?: throw IllegalStateException("Could not open MediaStore output stream")
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                return "${Environment.DIRECTORY_DOWNLOADS}/Vaivart/${src.name}"
            } catch (e: Throwable) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Throwable) {
                }
                throw e
            }
        }

        val pubDownloads =
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val targetDir = File(pubDownloads, "Vaivart")
        targetDir.mkdirs()
        val dest = File(targetDir, src.name)
        src.inputStream().use { input ->
            FileOutputStream(dest).use { out ->
                input.copyTo(out)
            }
        }
        return dest.absolutePath
    }

    private fun openFileOrFolder(path: String): Boolean {
        return try {
            val target = File(path)
            if (target.exists() && target.isFile) {
                val uri = FileProvider.getUriForFile(
                    this,
                    "${applicationContext.packageName}.fileprovider",
                    target
                )
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, guessMimeType(target.name))
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(Intent.createChooser(intent, "Open converted file"))
                true
            } else {
                val downloadsIntent = Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(downloadsIntent)
                true
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun renderPdfFirstPage(
        sourcePath: String,
        outPath: String,
        format: String,
        dpi: Int
    ) {
        val pfd = ParcelFileDescriptor.open(File(sourcePath), ParcelFileDescriptor.MODE_READ_ONLY)
        try {
            val renderer = PdfRenderer(pfd)
            try {
                if (renderer.pageCount <= 0) {
                    throw IllegalStateException("PDF has no pages")
                }
                val page = renderer.openPage(0)
                try {
                    val scale = dpi.coerceIn(72, 300) / 72.0f
                    val width = (page.width * scale).toInt().coerceIn(1, 4096)
                    val height = (page.height * scale).toInt().coerceIn(1, 4096)
                    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                    try {
                        Canvas(bitmap).drawColor(Color.WHITE)
                        page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        saveBitmap(bitmap, outPath, format)
                    } finally {
                        bitmap.recycle()
                    }
                } finally {
                    page.close()
                }
            } finally {
                renderer.close()
            }
        } finally {
            pfd.close()
        }
    }

    private fun decodeHeicToImage(sourcePath: String, outPath: String, format: String) {
        val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val source = ImageDecoder.createSource(File(sourcePath))
            ImageDecoder.decodeBitmap(source) { decoder, _, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
        } else {
            BitmapFactory.decodeFile(sourcePath)
                ?: throw UnsupportedOperationException("HEIC decoding requires Android 9+ (API 28).")
        }

        try {
            saveBitmap(bitmap, outPath, format)
        } finally {
            bitmap.recycle()
        }
    }

    private fun saveBitmap(bitmap: Bitmap, outPath: String, format: String) {
        val target = File(outPath)
        target.parentFile?.mkdirs()
        val compressFormat = when (format.lowercase()) {
            "jpg", "jpeg" -> Bitmap.CompressFormat.JPEG
            "webp" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Bitmap.CompressFormat.WEBP_LOSSY
            } else {
                @Suppress("DEPRECATION")
                Bitmap.CompressFormat.WEBP
            }
            else -> Bitmap.CompressFormat.PNG
        }
        FileOutputStream(target).use { out ->
            if (!bitmap.compress(compressFormat, 95, out)) {
                throw IllegalStateException("Failed to encode bitmap as $format")
            }
        }
    }

    private fun guessMimeType(fileName: String): String {
        val ext = fileName.substringAfterLast('.', "").lowercase()
        if (ext.isEmpty()) return "application/octet-stream"
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
            ?: when (ext) {
                "md" -> "text/markdown"
                "csv" -> "text/csv"
                "json" -> "application/json"
                "pdf" -> "application/pdf"
                else -> "application/octet-stream"
            }
    }
}
