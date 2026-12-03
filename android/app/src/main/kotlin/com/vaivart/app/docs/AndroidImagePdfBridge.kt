package com.vaivart.app.docs

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.pdf.PdfDocument
import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.view.View
import android.webkit.WebView
import android.webkit.WebViewClient
import com.vaivart.app.storage.OutputStorageManager
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Android-native image decoder/encoder (real WebP, HEIC, EXIF auto-orientation,
 * OOM-safe subsampling), multi-page PdfRenderer, and offscreen WebView HTML-to-PDF.
 */
object AndroidImagePdfBridge {
    private const val MAX_SAFE_IMAGE_DIM = 4096

    fun convertImage(
        sourcePath: String,
        outPath: String,
        targetFormat: String,
        targetWidth: Int? = null,
        targetHeight: Int? = null,
        maxDimension: Int = MAX_SAFE_IMAGE_DIM
    ) {
        val bitmap = decodeSafely(sourcePath, targetWidth, targetHeight, maxDimension)
        try {
            saveBitmap(bitmap, outPath, targetFormat)
        } finally {
            bitmap.recycle()
        }
    }

    fun prepareImageForPdf(
        sourcePath: String,
        outPath: String,
        maxDimension: Int = 2400
    ) {
        val bitmap = decodeSafely(sourcePath, null, null, maxDimension)
        try {
            val format = if (bitmap.hasAlpha()) "png" else "jpg"
            saveBitmap(bitmap, outPath, format)
        } finally {
            bitmap.recycle()
        }
    }

    fun getPdfPageCount(sourcePath: String): Int {
        val pfd = ParcelFileDescriptor.open(File(sourcePath), ParcelFileDescriptor.MODE_READ_ONLY)
        return pfd.use {
            try {
                PdfRenderer(it).use { renderer -> renderer.pageCount }
            } catch (se: SecurityException) {
                throw IllegalStateException("This PDF is password-protected and cannot be read.", se)
            }
        }
    }

    fun renderPdfPages(
        sourcePath: String,
        outDir: String,
        baseName: String,
        format: String,
        dpi: Int,
        pagesOneBased: List<Int>?,
        bundleZip: Boolean,
        onProgress: (Double) -> Unit
    ): List<String> {
        val outDirectory = File(outDir).apply { mkdirs() }
        val ext = format.lowercase().let { if (it == "jpeg") "jpg" else it }
        val pfd = ParcelFileDescriptor.open(File(sourcePath), ParcelFileDescriptor.MODE_READ_ONLY)

        val generatedFiles = mutableListOf<File>()
        try {
            val renderer = try {
                PdfRenderer(pfd)
            } catch (se: SecurityException) {
                throw IllegalStateException("This PDF is password-protected and cannot be rendered.", se)
            }

            renderer.use { pdf ->
                if (pdf.pageCount <= 0) {
                    throw IllegalStateException("PDF contains no pages.")
                }

                val targetIndices = if (pagesOneBased.isNullOrEmpty()) {
                    (0 until pdf.pageCount).toList()
                } else {
                    pagesOneBased
                        .filter { it in 1..pdf.pageCount }
                        .distinct()
                        .sorted()
                        .map { it - 1 }
                }

                if (targetIndices.isEmpty()) {
                    throw IllegalArgumentException("No valid page numbers matched (PDF has ${pdf.pageCount} pages).")
                }

                val scale = dpi.coerceIn(72, 300) / 72.0f
                val total = targetIndices.size

                for ((pos, pageIndex) in targetIndices.withIndex()) {
                    val page = pdf.openPage(pageIndex)
                    try {
                        val rawW = (page.width * scale).roundToInt().coerceAtLeast(1)
                        val rawH = (page.height * scale).roundToInt().coerceAtLeast(1)
                        val maxSide = max(rawW, rawH)
                        val clampRatio = if (maxSide > 3600) 3600f / maxSide else 1f
                        val width = (rawW * clampRatio).roundToInt().coerceAtLeast(1)
                        val height = (rawH * clampRatio).roundToInt().coerceAtLeast(1)

                        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                        try {
                            Canvas(bitmap).drawColor(Color.WHITE)
                            page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)

                            val fileName = if (total == 1 && pagesOneBased == null) {
                                "$baseName.$ext"
                            } else {
                                "${baseName}_page${pageIndex + 1}.$ext"
                            }
                            val outFile = File(outDirectory, fileName)
                            saveBitmap(bitmap, outFile.absolutePath, ext)
                            generatedFiles.add(outFile)
                        } finally {
                            bitmap.recycle()
                        }
                    } finally {
                        page.close()
                    }
                    onProgress(((pos + 1).toDouble() / total).coerceIn(0.0, 0.98))
                }
            }
        } finally {
            pfd.close()
        }

        if (bundleZip && generatedFiles.size > 1) {
            val zipFile = File(outDirectory, "${baseName}_pages.zip")
            OutputStorageManager.bundleFilesToZip(generatedFiles, zipFile)
            generatedFiles.forEach { it.delete() }
            onProgress(1.0)
            return listOf(zipFile.absolutePath)
        }

        onProgress(1.0)
        return generatedFiles.map { it.absolutePath }
    }

    /**
     * Renders local HTML with CSS layout into a paginated A4 PDF using an offscreen WebView.
     */
    fun renderHtmlToPdf(context: Context, sourcePath: String, outPath: String) {
        val htmlContent = File(sourcePath).readText(Charsets.UTF_8)
        val baseUrl = File(sourcePath).parentFile?.toURI()?.toString() ?: "file:///"
        val mainHandler = Handler(Looper.getMainLooper())
        val latch = CountDownLatch(1)
        val errorRef = AtomicReference<Throwable?>(null)

        mainHandler.post {
            try {
                WebView.enableSlowWholeDocumentDraw()
            } catch (_: Throwable) {
            }

            val webView = WebView(context.applicationContext)
            webView.settings.apply {
                javaScriptEnabled = false
                allowFileAccess = true
                useWideViewPort = true
                loadWithOverviewMode = true
                builtInZoomControls = false
            }

            // A4 width at 96dpi ~ 794px, height ~ 1123px (595x842 pt scaled cleanly)
            val pageW = 794
            val pageH = 1123
            val widthSpec = View.MeasureSpec.makeMeasureSpec(pageW, View.MeasureSpec.EXACTLY)
            val heightSpec = View.MeasureSpec.makeMeasureSpec(pageH, View.MeasureSpec.UNSPECIFIED)

            webView.webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView, url: String?) {
                    mainHandler.postDelayed({
                        try {
                            view.measure(widthSpec, heightSpec)
                            val totalW = view.measuredWidth.coerceAtLeast(pageW)
                            val totalH = view.measuredHeight.coerceAtLeast(pageH)
                            view.layout(0, 0, totalW, totalH)

                            val pdfDoc = PdfDocument()
                            try {
                                val pageCount = ceil(totalH.toDouble() / pageH).toInt().coerceAtLeast(1)
                                val scaleToA4 = 595f / pageW.toFloat()
                                for (i in 0 until pageCount) {
                                    val pageInfo = PdfDocument.PageInfo.Builder(595, 842, i + 1).create()
                                    val page = pdfDoc.startPage(pageInfo)
                                    val canvas = page.canvas
                                    canvas.save()
                                    canvas.scale(scaleToA4, scaleToA4)
                                    canvas.translate(0f, -(i * pageH).toFloat())
                                    view.draw(canvas)
                                    canvas.restore()
                                    pdfDoc.finishPage(page)
                                }
                                File(outPath).parentFile?.mkdirs()
                                FileOutputStream(outPath).use { fos ->
                                    pdfDoc.writeTo(fos)
                                }
                            } finally {
                                pdfDoc.close()
                                view.destroy()
                            }
                        } catch (t: Throwable) {
                            errorRef.set(t)
                        } finally {
                            latch.countDown()
                        }
                    }, 180L)
                }
            }

            webView.layout(0, 0, pageW, pageH)
            webView.loadDataWithBaseURL(baseUrl, htmlContent, "text/html", "UTF-8", null)
        }

        if (!latch.await(45, TimeUnit.SECONDS)) {
            throw IllegalStateException("HTML rendering timed out.")
        }
        errorRef.get()?.let { throw it }
    }

    private fun decodeSafely(
        sourcePath: String,
        targetWidth: Int?,
        targetHeight: Int?,
        maxDimension: Int
    ): Bitmap {
        val source = ImageDecoder.createSource(File(sourcePath))
        return ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val srcW = info.size.width.coerceAtLeast(1)
            val srcH = info.size.height.coerceAtLeast(1)

            if (targetWidth != null && targetHeight != null && targetWidth > 0 && targetHeight > 0) {
                decoder.setTargetSize(
                    targetWidth.coerceAtMost(maxDimension),
                    targetHeight.coerceAtMost(maxDimension)
                )
            } else if (srcW > maxDimension || srcH > maxDimension) {
                val scale = maxDimension.toFloat() / max(srcW, srcH).toFloat()
                decoder.setTargetSize(
                    (srcW * scale).roundToInt().coerceAtLeast(1),
                    (srcH * scale).roundToInt().coerceAtLeast(1)
                )
            }
        }
    }

    private fun saveBitmap(bitmap: Bitmap, outPath: String, format: String) {
        val target = File(outPath)
        target.parentFile?.mkdirs()
        val lower = format.lowercase()

        if (lower == "bmp") {
            writeBmp(bitmap, target)
            return
        }

        val needsWhiteFlatten = (lower == "jpg" || lower == "jpeg") && bitmap.hasAlpha()
        val writable = if (needsWhiteFlatten) {
            Bitmap.createBitmap(bitmap.width, bitmap.height, Bitmap.Config.ARGB_8888).apply {
                val c = Canvas(this)
                c.drawColor(Color.WHITE)
                c.drawBitmap(bitmap, 0f, 0f, null)
            }
        } else {
            bitmap
        }

        try {
            val compressFormat = when (lower) {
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
                if (!writable.compress(compressFormat, 94, out)) {
                    throw IllegalStateException("Failed to encode bitmap as $format")
                }
            }
        } finally {
            if (writable !== bitmap) {
                writable.recycle()
            }
        }
    }

    private fun writeBmp(bitmap: Bitmap, outFile: File) {
        val w = bitmap.width
        val h = bitmap.height
        val rowStride = (w * 3 + 3) and 3.inv()
        val pixelBytesSize = rowStride * h
        val fileSize = 54 + pixelBytesSize

        val header = ByteBuffer.allocate(54).order(ByteOrder.LITTLE_ENDIAN)
        header.put('B'.code.toByte())
        header.put('M'.code.toByte())
        header.putInt(fileSize)
        header.putInt(0)
        header.putInt(54)
        header.putInt(40)
        header.putInt(w)
        header.putInt(h)
        header.putShort(1)
        header.putShort(24)
        header.putInt(0)
        header.putInt(pixelBytesSize)
        header.putInt(2835)
        header.putInt(2835)
        header.putInt(0)
        header.putInt(0)

        val pixels = IntArray(w)
        val rowBuf = ByteArray(rowStride)

        FileOutputStream(outFile).use { fos ->
            fos.write(header.array())
            for (y in (h - 1) downTo 0) {
                bitmap.getPixels(pixels, 0, w, 0, y, w, 1)
                var off = 0
                for (x in 0 until w) {
                    val p = pixels[x]
                    rowBuf[off++] = (p and 0xFF).toByte()          // B
                    rowBuf[off++] = ((p shr 8) and 0xFF).toByte()  // G
                    rowBuf[off++] = ((p shr 16) and 0xFF).toByte() // R
                }
                while (off < rowStride) {
                    rowBuf[off++] = 0
                }
                fos.write(rowBuf)
            }
        }
    }
}
