package com.h.opencamscan

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.h.opencamscan/native_import"
    }

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private var methodChannel: MethodChannel? = null
    private val pendingSharedFiles = mutableListOf<Map<String, Any>>()
    private var dartReady = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeInitialSharedFiles" -> {
                    dartReady = true
                    val copy = ArrayList(pendingSharedFiles)
                    pendingSharedFiles.clear()
                    result.success(copy)
                }

                "resolveContentUri" -> {
                    val uriStr = call.argument<String>("uri")
                    val fallbackName = call.argument<String>("fallbackName")
                    if (uriStr.isNullOrBlank()) {
                        result.error("INVALID_URI", "URI is missing", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            val resolved = copyUriToCache(Uri.parse(uriStr), "picked_import", fallbackName, 0)
                            runOnUiThread {
                                if (resolved != null) {
                                    result.success(resolved)
                                } else {
                                    result.error("READ_FAILED", "Could not read selected file", null)
                                }
                            }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("READ_FAILED", e.message, null)
                            }
                        }
                    }
                }

                "renderPdfToImages" -> {
                    val pdfPath = call.argument<String>("pdfPath")
                    val outDir = call.argument<String>("outDir")
                    val maxSide = call.argument<Int>("maxSide") ?: 2200
                    if (pdfPath.isNullOrBlank() || outDir.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "pdfPath and outDir are required", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            val pages = renderPdfPages(pdfPath, outDir, maxSide)
                            runOnUiThread { result.success(pages) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("PDF_RENDER_FAILED", e.message, null) }
                        }
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        executor.shutdownNow()
        super.onDestroy()
    }

    private fun handleShareIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return

        val uris = extractUris(intent)
        // Clear share action so configuration changes do not re-deliver the same intent.
        intent.action = Intent.ACTION_MAIN
        if (uris.isEmpty()) return

        executor.execute {
            val copied = mutableListOf<Map<String, Any>>()
            for ((index, uri) in uris.withIndex()) {
                val item = copyUriToCache(uri, "shared_import", null, index) ?: continue
                val name = (item["name"] as String).lowercase(Locale.US)
                val mime = (item["mimeType"] as String).lowercase(Locale.US)
                if (isSupportedImport(name, mime)) {
                    copied.add(item)
                } else {
                    File(item["path"] as String).delete()
                }
            }
            if (copied.isEmpty()) return@execute

            runOnUiThread {
                val ch = methodChannel
                if (dartReady && ch != null) {
                    ch.invokeMethod("onSharedFiles", copied)
                } else {
                    pendingSharedFiles.addAll(copied)
                }
            }
        }
    }

    private fun extractUris(intent: Intent): List<Uri> {
        val uris = linkedSetOf<Uri>()
        when (intent.action) {
            Intent.ACTION_SEND -> {
                val extraUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                if (extraUri != null) uris.add(extraUri)
            }

            Intent.ACTION_SEND_MULTIPLE -> {
                val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                if (list != null) uris.addAll(list)
            }
        }

        val clip = intent.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) {
                val u = clip.getItemAt(i).uri
                if (u != null) uris.add(u)
            }
        }
        return uris.toList()
    }

    private fun copyUriToCache(
        uri: Uri,
        subDirName: String,
        fallbackName: String?,
        index: Int
    ): Map<String, Any>? {
        var displayName = fallbackName
        var lastModifiedMs = 0L
        var mimeType = contentResolver.getType(uri) ?: ""

        if (uri.scheme == "file" && uri.path != null) {
            val f = File(uri.path!!)
            if (displayName.isNullOrBlank()) displayName = f.name
            lastModifiedMs = f.lastModified()
        } else {
            try {
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) {
                            val queried = c.getString(idx)
                            if (!queried.isNullOrBlank()) displayName = queried
                        }
                    }
                }
            } catch (_: Exception) {}

            try {
                contentResolver.query(
                    uri,
                    arrayOf(DocumentsContract.Document.COLUMN_LAST_MODIFIED),
                    null,
                    null,
                    null
                )?.use { c ->
                    if (c.moveToFirst()) {
                        val idx = c.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                        if (idx >= 0 && !c.isNull(idx)) {
                            lastModifiedMs = c.getLong(idx)
                        }
                    }
                }
            } catch (_: Exception) {}
        }

        val rawName = (displayName ?: uri.lastPathSegment ?: "import_$index")
            .replace(Regex("[\\\\/:*?\"<>|]"), "_")
            .trim()
        val withExt = ensureExtension(rawName, mimeType)

        if (mimeType.isBlank()) {
            mimeType = inferMimeFromName(withExt)
        }

        val targetDir = File(cacheDir, subDirName)
        if (!targetDir.exists()) targetDir.mkdirs()
        val outFile = File(targetDir, "${System.nanoTime()}_${index}_$withExt")

        val copiedOk = try {
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output, bufferSize = 32 * 1024)
                }
                true
            } ?: false
        } catch (_: Exception) {
            false
        }

        if (!copiedOk || !outFile.exists() || outFile.length() == 0L) {
            outFile.delete()
            return null
        }

        return mapOf(
            "path" to outFile.absolutePath,
            "name" to withExt,
            "mimeType" to mimeType,
            "lastModified" to lastModifiedMs
        )
    }

    private fun ensureExtension(name: String, mime: String): String {
        val lower = name.lowercase(Locale.US)
        if (lower.endsWith(".pdf") ||
            lower.endsWith(".jpg") ||
            lower.endsWith(".jpeg") ||
            lower.endsWith(".png") ||
            lower.endsWith(".webp")
        ) {
            return name
        }
        val m = mime.lowercase(Locale.US)
        return when {
            m.contains("pdf") -> "$name.pdf"
            m.contains("png") -> "$name.png"
            m.contains("webp") -> "$name.webp"
            m.startsWith("image/") -> "$name.jpg"
            else -> name
        }
    }

    private fun inferMimeFromName(name: String): String {
        val lower = name.lowercase(Locale.US)
        return when {
            lower.endsWith(".pdf") -> "application/pdf"
            lower.endsWith(".png") -> "image/png"
            lower.endsWith(".webp") -> "image/webp"
            lower.endsWith(".jpg") || lower.endsWith(".jpeg") -> "image/jpeg"
            else -> "application/octet-stream"
        }
    }

    private fun isSupportedImport(lowerName: String, lowerMime: String): Boolean {
        if (lowerMime == "application/pdf" || lowerMime.startsWith("image/")) return true
        return lowerName.endsWith(".pdf") ||
            lowerName.endsWith(".jpg") ||
            lowerName.endsWith(".jpeg") ||
            lowerName.endsWith(".png") ||
            lowerName.endsWith(".webp")
    }

    private fun renderPdfPages(pdfPath: String, outDirPath: String, maxSide: Int): List<String> {
        val outDir = File(outDirPath)
        if (!outDir.exists()) outDir.mkdirs()

        val renderedPaths = mutableListOf<String>()
        val pfd = ParcelFileDescriptor.open(File(pdfPath), ParcelFileDescriptor.MODE_READ_ONLY)
        pfd.use { descriptor ->
            val renderer = PdfRenderer(descriptor)
            renderer.use { pdf ->
                for (i in 0 until pdf.pageCount) {
                    val page = pdf.openPage(i)
                    try {
                        val rawMax = max(page.width, page.height).coerceAtLeast(1)
                        val scale = min(2.5f, maxSide.toFloat() / rawMax.toFloat())
                        val outW = max(1, (page.width * scale).toInt())
                        val outH = max(1, (page.height * scale).toInt())

                        val bitmap = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
                        try {
                            bitmap.eraseColor(Color.WHITE)
                            page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                            val outFile = File(outDir, String.format(Locale.US, "page_%04d.jpg", i))
                            FileOutputStream(outFile).use { fos ->
                                bitmap.compress(Bitmap.CompressFormat.JPEG, 90, fos)
                            }
                            renderedPaths.add(outFile.absolutePath)
                        } finally {
                            bitmap.recycle()
                        }
                    } finally {
                        page.close()
                    }
                }
            }
        }
        return renderedPaths
    }
}
