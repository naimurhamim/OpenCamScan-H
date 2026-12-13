package com.h.opencamscan

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioManager
import android.media.MediaActionSound
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.h.opencamscan/native_import"
        private const val CAMERA_FX_CHANNEL = "com.h.opencamscan/camera_fx"
    }

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var methodChannel: MethodChannel? = null
    private var cameraFxChannel: MethodChannel? = null
    private var shutterSound: MediaActionSound? = null
    private var activeSteadyCancel: (() -> Unit)? = null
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

                "getSupportedAbis" -> {
                    result.success(Build.SUPPORTED_ABIS.toList())
                }

                "canRequestPackageInstalls" -> {
                    val canInstall = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                        packageManager.canRequestPackageInstalls()
                    result.success(canInstall)
                }

                "openInstallPermissionSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val settingsIntent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(settingsIntent)
                    }
                    result.success(true)
                }

                "installApk" -> {
                    val apkPath = call.argument<String>("path")
                    if (apkPath.isNullOrBlank()) {
                        result.error("MISSING_APK", "APK path is required", null)
                        return@setMethodCallHandler
                    }
                    val apkFile = File(apkPath)
                    if (!apkFile.exists() || apkFile.length() == 0L) {
                        result.error("MISSING_APK", "Downloaded APK file does not exist", null)
                        return@setMethodCallHandler
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        !packageManager.canRequestPackageInstalls()
                    ) {
                        result.success("needs_permission")
                        return@setMethodCallHandler
                    }
                    try {
                        val contentUri = FileProvider.getUriForFile(
                            this,
                            "$packageName.apk_installer_provider",
                            apkFile
                        )
                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(contentUri, "application/vnd.android.package-archive")
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_ACTIVITY_NEW_TASK
                            )
                        }
                        startActivity(installIntent)
                        result.success("launched")
                    } catch (e: Exception) {
                        result.error("INSTALL_FAILED", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }

        preloadShutterSound()
        val fxChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CAMERA_FX_CHANNEL)
        cameraFxChannel = fxChannel
        fxChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "playShutterSound" -> {
                    playShutterSoundIfNormal()
                    result.success(true)
                }

                "waitUntilSteady" -> {
                    val maxWaitMs = (call.argument<Number>("maxWaitMs")?.toLong() ?: 700L)
                        .coerceIn(150L, 1500L)
                    val minDelayMs = (call.argument<Number>("minDelayMs")?.toLong() ?: 130L)
                        .coerceIn(0L, maxWaitMs)
                    val stableWindowMs = (call.argument<Number>("stableWindowMs")?.toLong() ?: 110L)
                        .coerceIn(40L, maxWaitMs)
                    val threshold = (call.argument<Number>("threshold")?.toFloat() ?: 0.45f)
                        .coerceIn(0.1f, 3.0f)

                    waitUntilDeviceSteady(
                        maxWaitMs = maxWaitMs,
                        minDelayMs = minDelayMs,
                        stableWindowMs = stableWindowMs,
                        threshold = threshold,
                        result = result
                    )
                }

                "getSupportedAbis" -> {
                    result.success(Build.SUPPORTED_ABIS.toList())
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        activeSteadyCancel?.invoke()
        activeSteadyCancel = null
        mainHandler.removeCallbacksAndMessages(null)
        try {
            shutterSound?.release()
        } catch (_: Exception) {}
        shutterSound = null
        executor.shutdownNow()
        super.onDestroy()
    }

    private fun preloadShutterSound() {
        if (shutterSound != null) return
        try {
            shutterSound = MediaActionSound().apply {
                load(MediaActionSound.SHUTTER_CLICK)
            }
        } catch (_: Exception) {
            shutterSound = null
        }
    }

    private fun playShutterSoundIfNormal() {
        try {
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            val ringer = audioManager?.ringerMode ?: AudioManager.RINGER_MODE_NORMAL
            if (ringer != AudioManager.RINGER_MODE_NORMAL) return

            if (shutterSound == null) {
                preloadShutterSound()
            }
            shutterSound?.play(MediaActionSound.SHUTTER_CLICK)
        } catch (_: Exception) {}
    }

    private fun waitUntilDeviceSteady(
        maxWaitMs: Long,
        minDelayMs: Long,
        stableWindowMs: Long,
        threshold: Float,
        result: MethodChannel.Result
    ) {
        activeSteadyCancel?.invoke()
        activeSteadyCancel = null

        val sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        val linearAccel = sensorManager?.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION)
        val rawAccel = if (linearAccel == null) {
            sensorManager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        } else {
            null
        }
        val sensor = linearAccel ?: rawAccel

        if (sensorManager == null || sensor == null) {
            val noSensorDone = AtomicBoolean(false)
            val fallbackRunnable = Runnable {
                if (noSensorDone.compareAndSet(false, true)) {
                    activeSteadyCancel = null
                    result.success(mapOf("steady" to true, "waitedMs" to minDelayMs))
                }
            }
            activeSteadyCancel = {
                if (noSensorDone.compareAndSet(false, true)) {
                    mainHandler.removeCallbacks(fallbackRunnable)
                    result.success(mapOf("steady" to false, "waitedMs" to 0L))
                }
            }
            mainHandler.postDelayed(fallbackRunnable, minDelayMs)
            return
        }

        val startMs = SystemClock.elapsedRealtime()
        val completed = AtomicBoolean(false)
        val usingRawAccel = linearAccel == null
        val effectiveThreshold = if (usingRawAccel) max(threshold, 0.55f) else threshold

        var steadySinceMs = -1L
        var gravityInitialized = false
        val gravity = FloatArray(3)
        var listener: SensorEventListener? = null
        var timeoutRunnable: Runnable? = null

        fun finish(steady: Boolean) {
            if (!completed.compareAndSet(false, true)) return
            activeSteadyCancel = null
            timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
            listener?.let {
                try {
                    sensorManager.unregisterListener(it)
                } catch (_: Exception) {}
            }
            val waited = (SystemClock.elapsedRealtime() - startMs).coerceAtLeast(0L)
            result.success(mapOf("steady" to steady, "waitedMs" to waited))
        }

        val sensorListener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) {
                if (completed.get()) return
                val now = SystemClock.elapsedRealtime()
                val elapsed = now - startMs

                val lx: Float
                val ly: Float
                val lz: Float
                if (usingRawAccel) {
                    val alpha = 0.8f
                    if (!gravityInitialized) {
                        gravity[0] = event.values[0]
                        gravity[1] = event.values[1]
                        gravity[2] = event.values[2]
                        gravityInitialized = true
                        return
                    }
                    gravity[0] = alpha * gravity[0] + (1f - alpha) * event.values[0]
                    gravity[1] = alpha * gravity[1] + (1f - alpha) * event.values[1]
                    gravity[2] = alpha * gravity[2] + (1f - alpha) * event.values[2]
                    lx = event.values[0] - gravity[0]
                    ly = event.values[1] - gravity[1]
                    lz = event.values[2] - gravity[2]
                } else {
                    lx = event.values[0]
                    ly = event.values[1]
                    lz = event.values[2]
                }

                if (elapsed < minDelayMs) return

                val magnitude = sqrt(lx * lx + ly * ly + lz * lz)
                if (magnitude <= effectiveThreshold) {
                    if (steadySinceMs < 0L) {
                        steadySinceMs = now
                    }
                    if (now - steadySinceMs >= stableWindowMs) {
                        finish(steady = true)
                    }
                } else {
                    steadySinceMs = -1L
                }
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        }

        val timeout = Runnable { finish(steady = false) }
        listener = sensorListener
        timeoutRunnable = timeout
        activeSteadyCancel = { finish(steady = false) }

        val registered = sensorManager.registerListener(
            sensorListener,
            sensor,
            SensorManager.SENSOR_DELAY_GAME
        )
        if (!registered) {
            finish(steady = true)
            return
        }
        mainHandler.postDelayed(timeout, maxWaitMs)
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
