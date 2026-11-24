package com.vaivart.app.intent

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import com.vaivart.app.storage.OutputStorageManager
import java.io.File
import java.io.FileOutputStream

/**
 * Extracts shared/opened file URIs from incoming Android intents (ACTION_SEND,
 * ACTION_SEND_MULTIPLE, ACTION_VIEW) and copies them safely into managed cache staging.
 */
object ShareIntentHandler {
    fun extractStagedPaths(context: Context, intent: Intent?): List<String> {
        if (intent == null) return emptyList()
        val uris = mutableListOf<Uri>()

        when (intent.action) {
            Intent.ACTION_SEND -> {
                getParcelableUri(intent, Intent.EXTRA_STREAM)?.let { uris.add(it) }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                getParcelableUriList(intent, Intent.EXTRA_STREAM)?.let { uris.addAll(it) }
            }
            Intent.ACTION_VIEW -> {
                intent.data?.let { uris.add(it) }
            }
            else -> return emptyList()
        }

        if (uris.isEmpty()) return emptyList()

        val incomingDir = OutputStorageManager.getIncomingDir(context)
        val outPaths = mutableListOf<String>()
        for (uri in uris) {
            val copied = copyUriToIncoming(context, uri, incomingDir, intent.type)
            if (copied != null) {
                outPaths.add(copied.absolutePath)
            }
        }
        return outPaths
    }

    private fun copyUriToIncoming(
        context: Context,
        uri: Uri,
        incomingDir: File,
        fallbackMime: String?
    ): File? {
        if (uri.scheme == "file" && !uri.path.isNullOrBlank()) {
            val src = File(uri.path!!)
            if (src.exists() && src.isFile) return src
        }

        return try {
            var fileName = queryDisplayName(context, uri)
            if (fileName.isNullOrBlank()) {
                val mime = context.contentResolver.getType(uri) ?: fallbackMime
                val ext = mime?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
                fileName = if (!ext.isNullOrBlank()) {
                    "shared_${System.currentTimeMillis()}.$ext"
                } else {
                    "shared_${System.currentTimeMillis()}"
                }
            } else if (!fileName.contains('.')) {
                val mime = context.contentResolver.getType(uri) ?: fallbackMime
                val ext = mime?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
                if (!ext.isNullOrBlank()) {
                    fileName = "$fileName.$ext"
                }
            }

            val safeName = File(fileName).name.replace(Regex("""[\\/:*?"<>|]"""), "_")
            val dot = safeName.lastIndexOf('.')
            val stem = if (dot > 0) safeName.substring(0, dot) else safeName
            val ext = if (dot > 0) safeName.substring(dot) else ""

            var dest = File(incomingDir, safeName)
            var idx = 1
            while (dest.exists()) {
                dest = File(incomingDir, "$stem ($idx)$ext")
                idx++
            }

            context.contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(dest).use { out ->
                    input.copyTo(out, 65536)
                }
            } ?: return null

            dest
        } catch (_: Throwable) {
            null
        }
    }

    private fun queryDisplayName(context: Context, uri: Uri): String? {
        try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) {
                            return cursor.getString(idx)
                        }
                    }
                }
        } catch (_: Throwable) {
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }

    @Suppress("DEPRECATION")
    private fun getParcelableUri(intent: Intent, key: String): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(key, Uri::class.java)
        } else {
            intent.getParcelableExtra(key)
        }
    }

    @Suppress("DEPRECATION")
    private fun getParcelableUriList(intent: Intent, key: String): ArrayList<Uri>? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(key, Uri::class.java)
        } else {
            intent.getParcelableArrayListExtra(key)
        }
    }
}
