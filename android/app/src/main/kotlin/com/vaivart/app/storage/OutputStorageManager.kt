package com.vaivart.app.storage

import android.Manifest
import android.app.DownloadManager
import android.content.ClipData
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import java.io.File
import java.io.FileOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

data class ExportedOutput(
    val displayPath: String,
    val contentUri: String,
    val fileName: String
)

/**
 * Handles Android Scoped Storage output export (MediaStore Downloads on API 29+,
 * public Downloads on API 28, or user-chosen SAF DocumentFile trees),
 * collision auto-suffixing, Open/Share intents, and temp cache lifecycle.
 */
object OutputStorageManager {
    private const val PREFS = "vaivart_storage"
    private const val KEY_SAF_TREE_URI = "saf_tree_uri"
    private const val KEY_SAF_LABEL = "saf_tree_label"

    fun getStagingDir(context: Context): File =
        File(context.cacheDir, "vaivart_staging").apply { mkdirs() }

    fun getIncomingDir(context: Context): File =
        File(context.cacheDir, "vaivart_incoming").apply { mkdirs() }

    fun getSafFolderInfo(context: Context): Map<String, String?> {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val uriStr = prefs.getString(KEY_SAF_TREE_URI, null)
        val label = prefs.getString(KEY_SAF_LABEL, null)
        if (uriStr.isNullOrBlank()) {
            return mapOf("uri" to null, "label" to null)
        }
        val uri = Uri.parse(uriStr)
        val persisted = context.contentResolver.persistedUriPermissions.any {
            it.uri == uri && it.isWritePermission
        }
        if (!persisted) {
            clearSafFolder(context)
            return mapOf("uri" to null, "label" to null)
        }
        return mapOf("uri" to uriStr, "label" to (label ?: "Custom Folder"))
    }

    fun saveSafFolder(context: Context, treeUri: Uri): Map<String, String?> {
        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        context.contentResolver.takePersistableUriPermission(treeUri, flags)
        val doc = DocumentFile.fromTreeUri(context, treeUri)
        val label = doc?.name?.takeIf { it.isNotBlank() } ?: "Custom Folder"
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_SAF_TREE_URI, treeUri.toString())
            .putString(KEY_SAF_LABEL, label)
            .apply()
        return mapOf("uri" to treeUri.toString(), "label" to label)
    }

    fun clearSafFolder(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val existing = prefs.getString(KEY_SAF_TREE_URI, null)
        if (!existing.isNullOrBlank()) {
            try {
                context.contentResolver.releasePersistableUriPermission(
                    Uri.parse(existing),
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
            } catch (_: Throwable) {
            }
        }
        prefs.edit().remove(KEY_SAF_TREE_URI).remove(KEY_SAF_LABEL).apply()
    }

    fun hasLegacyWritePermission(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return true
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.WRITE_EXTERNAL_STORAGE
        ) == PackageManager.PERMISSION_GRANTED
    }

    fun exportStagingFile(
        context: Context,
        stagingFile: File,
        preferredName: String? = null
    ): ExportedOutput {
        if (!stagingFile.exists() || !stagingFile.isFile) {
            throw IllegalStateException("Staging output file does not exist: ${stagingFile.absolutePath}")
        }
        val baseFileName = sanitizeFileName(preferredName ?: stagingFile.name)
        val mime = guessMimeType(baseFileName)

        try {
            val safInfo = getSafFolderInfo(context)
            val safUriStr = safInfo["uri"]
            if (!safUriStr.isNullOrBlank()) {
                val treeUri = Uri.parse(safUriStr)
                val treeDoc = DocumentFile.fromTreeUri(context, treeUri)
                if (treeDoc != null && treeDoc.canWrite()) {
                    return exportToSafTree(
                        context = context,
                        src = stagingFile,
                        tree = treeDoc,
                        folderLabel = safInfo["label"] ?: "Custom Folder",
                        desiredName = baseFileName,
                        mime = mime
                    )
                }
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                return exportToMediaStoreDownloads(context, stagingFile, baseFileName, mime)
            }

            return exportToLegacyDownloads(context, stagingFile, baseFileName)
        } finally {
            deleteIfInsideCache(context, stagingFile)
        }
    }

    fun bundleFilesToZip(files: List<File>, zipOutFile: File): File {
        zipOutFile.parentFile?.mkdirs()
        ZipOutputStream(FileOutputStream(zipOutFile)).use { zos ->
            val usedNames = HashSet<String>()
            val buf = ByteArray(65536)
            for (f in files) {
                if (!f.exists() || !f.isFile) continue
                var entryName = f.name
                if (!usedNames.add(entryName)) {
                    val (stem, ext) = splitName(entryName)
                    var n = 1
                    while (!usedNames.add("$stem ($n)$ext")) n++
                    entryName = "$stem ($n)$ext"
                }
                zos.putNextEntry(ZipEntry(entryName))
                f.inputStream().use { input ->
                    while (true) {
                        val r = input.read(buf)
                        if (r <= 0) break
                        zos.write(buf, 0, r)
                    }
                }
                zos.closeEntry()
            }
        }
        return zipOutFile
    }

    private fun exportToSafTree(
        context: Context,
        src: File,
        tree: DocumentFile,
        folderLabel: String,
        desiredName: String,
        mime: String
    ): ExportedOutput {
        val (stem, ext) = splitName(desiredName)
        var candidate = desiredName
        var idx = 1
        while (tree.findFile(candidate) != null) {
            candidate = "$stem ($idx)$ext"
            idx++
        }

        val doc = tree.createFile(mime, candidate)
            ?: throw IllegalStateException("Could not create file in selected folder.")
        val resolver = context.contentResolver
        try {
            resolver.openOutputStream(doc.uri)?.use { out ->
                src.inputStream().use { input -> input.copyTo(out, 65536) }
            } ?: throw IllegalStateException("Unable to open output stream in selected folder.")
            val actualName = doc.name ?: candidate
            return ExportedOutput(
                displayPath = "$folderLabel/$actualName",
                contentUri = doc.uri.toString(),
                fileName = actualName
            )
        } catch (t: Throwable) {
            try {
                doc.delete()
            } catch (_: Throwable) {
            }
            throw t
        }
    }

    private fun exportToMediaStoreDownloads(
        context: Context,
        src: File,
        desiredName: String,
        mime: String
    ): ExportedOutput {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return exportToLegacyDownloads(context, src, desiredName)
        }
        val resolver = context.contentResolver
        val relPath = "${Environment.DIRECTORY_DOWNLOADS}/Vaivart"
        val uniqueName = findUniqueMediaStoreName(context, relPath, desiredName)

        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, uniqueName)
            put(MediaStore.Downloads.MIME_TYPE, mime)
            put(MediaStore.Downloads.RELATIVE_PATH, relPath)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("MediaStore rejected export to Downloads/Vaivart.")
        try {
            resolver.openOutputStream(uri)?.use { out ->
                src.inputStream().use { input -> input.copyTo(out, 65536) }
            } ?: throw IllegalStateException("Failed to open MediaStore output stream.")
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return ExportedOutput(
                displayPath = "Downloads/Vaivart/$uniqueName",
                contentUri = uri.toString(),
                fileName = uniqueName
            )
        } catch (t: Throwable) {
            try {
                resolver.delete(uri, null, null)
            } catch (_: Throwable) {
            }
            throw t
        }
    }

    private fun findUniqueMediaStoreName(
        context: Context,
        relPath: String,
        desiredName: String
    ): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return desiredName
        val (stem, ext) = splitName(desiredName)
        val existing = HashSet<String>()
        val projection = arrayOf(MediaStore.Downloads.DISPLAY_NAME)
        val selection = "${MediaStore.Downloads.RELATIVE_PATH} LIKE ?"
        val args = arrayOf("$relPath%")
        try {
            context.contentResolver.query(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                projection,
                selection,
                args,
                null
            )?.use { cursor ->
                val nameCol = cursor.getColumnIndex(MediaStore.Downloads.DISPLAY_NAME)
                while (cursor.moveToNext()) {
                    if (nameCol >= 0) {
                        cursor.getString(nameCol)?.let { existing.add(it) }
                    }
                }
            }
        } catch (_: Throwable) {
        }

        var candidate = desiredName
        var idx = 1
        while (existing.contains(candidate)) {
            candidate = "$stem ($idx)$ext"
            idx++
        }
        return candidate
    }

    @Suppress("DEPRECATION")
    private fun exportToLegacyDownloads(
        context: Context,
        src: File,
        desiredName: String
    ): ExportedOutput {
        if (!hasLegacyWritePermission(context)) {
            throw SecurityException(
                "Storage permission is required on Android 9 to save into Downloads/Vaivart."
            )
        }
        val downloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val targetDir = File(downloads, "Vaivart").apply { mkdirs() }
        val (stem, ext) = splitName(desiredName)
        var dest = File(targetDir, desiredName)
        var idx = 1
        while (dest.exists()) {
            dest = File(targetDir, "$stem ($idx)$ext")
            idx++
        }
        src.inputStream().use { input ->
            FileOutputStream(dest).use { out ->
                input.copyTo(out, 65536)
            }
        }
        MediaScannerConnection.scanFile(
            context,
            arrayOf(dest.absolutePath),
            arrayOf(guessMimeType(dest.name)),
            null
        )
        val providerUri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            dest
        )
        return ExportedOutput(
            displayPath = "Downloads/Vaivart/${dest.name}",
            contentUri = providerUri.toString(),
            fileName = dest.name
        )
    }

    fun openOutput(context: Context, uriOrPath: String, fileNameHint: String? = null): Boolean {
        return try {
            val uri = resolveViewableUri(context, uriOrPath)
            if (uri != null) {
                val resolvedName = fileNameHint ?: uri.lastPathSegment ?: "file"
                val mime = context.contentResolver.getType(uri) ?: guessMimeType(resolvedName)
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, mime)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(Intent.createChooser(intent, "Open file"))
                true
            } else {
                val downloadsIntent = Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(downloadsIntent)
                true
            }
        } catch (_: Throwable) {
            false
        }
    }

    fun shareOutput(context: Context, uriOrPath: String, fileNameHint: String? = null): Boolean {
        return try {
            val uri = resolveViewableUri(context, uriOrPath) ?: return false
            val resolvedName = fileNameHint ?: uri.lastPathSegment ?: "file"
            val mime = context.contentResolver.getType(uri) ?: guessMimeType(resolvedName)
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = mime
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newRawUri(resolvedName, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(
                Intent.createChooser(intent, "Share converted file").apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            )
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun outputExists(context: Context, uriOrPath: String): Boolean {
        return try {
            if (uriOrPath.startsWith("content://")) {
                val uri = Uri.parse(uriOrPath)
                context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { true } ?: false
            } else {
                File(uriOrPath).exists()
            }
        } catch (_: Throwable) {
            false
        }
    }

    fun getCacheUsageBytes(context: Context): Long {
        val dirs = listOf(
            File(context.cacheDir, "vaivart_staging"),
            File(context.cacheDir, "vaivart_incoming"),
            File(context.cacheDir, "file_picker")
        )
        var total = 0L
        for (dir in dirs) {
            if (!dir.exists()) continue
            dir.walkTopDown().forEach { f ->
                if (f.isFile) total += f.length()
            }
        }
        return total
    }

    fun clearTempCache(context: Context): Long {
        val dirs = listOf(
            File(context.cacheDir, "vaivart_staging"),
            File(context.cacheDir, "vaivart_incoming"),
            File(context.cacheDir, "file_picker")
        )
        for (dir in dirs) {
            try {
                if (dir.exists()) dir.deleteRecursively()
            } catch (_: Throwable) {
            }
        }
        return getCacheUsageBytes(context)
    }

    fun deleteIfInsideCache(context: Context, target: File): Boolean {
        return try {
            val cacheCanonical = context.cacheDir.canonicalPath
            val targetCanonical = target.canonicalPath
            if (targetCanonical == cacheCanonical ||
                !targetCanonical.startsWith(cacheCanonical + File.separator)
            ) {
                return false
            }
            target.delete()
        } catch (_: Throwable) {
            false
        }
    }

    private fun resolveViewableUri(context: Context, uriOrPath: String): Uri? {
        if (uriOrPath.startsWith("content://")) {
            val uri = Uri.parse(uriOrPath)
            return if (outputExists(context, uriOrPath)) uri else null
        }
        val file = File(uriOrPath)
        if (!file.exists() || !file.isFile) return null
        return FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    }

    internal fun sanitizeFileName(raw: String): String {
        val base = File(raw).name.replace(Regex("""[\\/:*?"<>|]"""), "_").trim()
        return if (base.isBlank()) "converted_${System.currentTimeMillis()}" else base
    }

    internal fun splitName(fileName: String): Pair<String, String> {
        val dot = fileName.lastIndexOf('.')
        return if (dot > 0) {
            fileName.substring(0, dot) to fileName.substring(dot)
        } else {
            fileName to ""
        }
    }

    internal fun buildIndexedFileName(base: String, ext: String, index: Int): String {
        return "$base ($index)$ext"
    }

    fun guessMimeType(fileName: String): String {
        val ext = fileName.substringAfterLast('.', "").lowercase()
        if (ext.isEmpty()) return "application/octet-stream"
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: when (ext) {
            "md", "markdown" -> "text/markdown"
            "csv" -> "text/csv"
            "tsv" -> "text/tab-separated-values"
            "json" -> "application/json"
            "yaml", "yml" -> "text/yaml"
            "pdf" -> "application/pdf"
            "webp" -> "image/webp"
            "heic" -> "image/heic"
            "svg" -> "image/svg+xml"
            "flac" -> "audio/flac"
            "opus" -> "audio/opus"
            "mkv" -> "video/x-matroska"
            else -> "application/octet-stream"
        }
    }
}
