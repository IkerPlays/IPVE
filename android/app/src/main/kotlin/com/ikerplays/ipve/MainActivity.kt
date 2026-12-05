package com.ikerplays.ipve

import android.content.ContentValues
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val io = Executors.newCachedThreadPool()
    private var engine: ExportEngine? = null
    private lateinit var channel: MethodChannel

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ipve/native")
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun <T> background(result: MethodChannel.Result, block: () -> T) {
        io.execute {
            try {
                val v = block()
                runOnUiThread { result.success(v) }
            } catch (e: Throwable) {
                runOnUiThread { result.error("native_error", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probe" -> background(result) { probe(call.argument<String>("path")!!) }
            "thumbnail" -> background(result) {
                thumbnail(
                    call.argument<String>("path")!!,
                    call.argument<String>("out")!!,
                    (call.argument<Number>("atMs") ?: 0).toLong(),
                    (call.argument<Number>("maxH") ?: 240).toInt()
                )
            }
            "strip" -> background(result) {
                strip(
                    call.argument<String>("path")!!,
                    call.argument<String>("dir")!!,
                    call.argument<String>("id")!!,
                    (call.argument<Number>("durationMs") ?: 0).toLong(),
                    (call.argument<Number>("count") ?: 8).toInt()
                )
            }
            "export" -> {
                @Suppress("UNCHECKED_CAST")
                val plan = call.arguments as Map<String, Any?>
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                val e = ExportEngine(this, plan, channel) {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                engine = e
                e.start(result)
            }
            "exportCancel" -> {
                engine?.cancel()
                result.success(null)
            }
            "saveToGallery" -> background(result) {
                saveToMediaStore(
                    call.argument<String>("path")!!,
                    call.argument<String>("name")!!,
                    "video/mp4",
                    Environment.DIRECTORY_MOVIES + "/IPVE",
                    video = true
                )
            }
            "saveToDownloads" -> background(result) {
                saveToMediaStore(
                    call.argument<String>("path")!!,
                    call.argument<String>("name")!!,
                    "application/vnd.android.package-archive",
                    Environment.DIRECTORY_DOWNLOADS,
                    video = false
                )
            }
            "canInstall" -> result.success(packageManager.canRequestPackageInstalls())
            "openInstallSettings" -> {
                val i = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(i)
                result.success(null)
            }
            "installApk" -> {
                try {
                    val file = File(call.argument<String>("path")!!)
                    val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                    val i = Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(i)
                    result.success(null)
                } catch (e: Throwable) {
                    result.error("install_failed", e.message, null)
                }
            }
            "requestNotifications" -> {
                if (Build.VERSION.SDK_INT >= 33) {
                    requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 7)
                }
                result.success(null)
            }
            "uninstallSelf" -> {
                val i = Intent(Intent.ACTION_DELETE, Uri.parse("package:$packageName"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(i)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun probe(path: String): Map<String, Any> {
        val ext = path.substringAfterLast('.', "").lowercase()
        if (ext in setOf("jpg", "jpeg", "png", "webp", "bmp", "gif", "heic")) {
            val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, o)
            return mapOf("durationMs" to 0, "width" to o.outWidth, "height" to o.outHeight, "hasAudio" to false)
        }
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            fun s(k: Int) = r.extractMetadata(k)
            val dur = s(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            var w = s(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            var h = s(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val rot = s(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            if (rot == 90 || rot == 270) { val t = w; w = h; h = t }
            val hasAudio = s(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
            return mapOf("durationMs" to dur, "width" to w, "height" to h, "hasAudio" to hasAudio)
        } finally {
            r.release()
        }
    }

    private fun thumbnail(path: String, out: String, atMs: Long, maxH: Int): String? {
        val ext = path.substringAfterLast('.', "").lowercase()
        var bmp: Bitmap? = null
        if (ext in setOf("jpg", "jpeg", "png", "webp", "bmp", "gif", "heic")) {
            val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, o)
            val sample = if (maxH > 0) maxOf(1, o.outHeight / maxH) else 1
            bmp = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
        } else {
            val r = MediaMetadataRetriever()
            try {
                r.setDataSource(path)
                bmp = r.getFrameAtTime(atMs * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            } finally {
                r.release()
            }
        }
        if (bmp == null) return null
        val scaled = if (maxH > 0 && bmp.height > maxH) {
            Bitmap.createScaledBitmap(bmp, bmp.width * maxH / bmp.height, maxH, true)
        } else bmp
        FileOutputStream(out).use { scaled.compress(Bitmap.CompressFormat.JPEG, 90, it) }
        return out
    }

    private fun strip(path: String, dir: String, id: String, durationMs: Long, count: Int): List<String> {
        val res = mutableListOf<String>()
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            for (i in 0 until count) {
                val t = durationMs * 1000 * (2 * i + 1) / (2L * count)
                val bmp = r.getFrameAtTime(t, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: continue
                val h = 120
                val sc = Bitmap.createScaledBitmap(bmp, bmp.width * h / bmp.height, h, true)
                val f = File(dir, "${id}_s${(i + 1).toString().padStart(2, '0')}.jpg")
                FileOutputStream(f).use { sc.compress(Bitmap.CompressFormat.JPEG, 80, it) }
                res.add(f.absolutePath)
            }
        } finally {
            r.release()
        }
        return res
    }

    private fun saveToMediaStore(
        path: String, name: String, mime: String, relative: String, video: Boolean
    ): String {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relative)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val collection = if (video)
            MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        else
            MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = contentResolver.insert(collection, values)
            ?: throw IllegalStateException("No se pudo crear el archivo en $relative")
        contentResolver.openOutputStream(uri)!!.use { os ->
            File(path).inputStream().use { it.copyTo(os, 1 shl 20) }
        }
        values.clear()
        values.put(MediaStore.MediaColumns.IS_PENDING, 0)
        contentResolver.update(uri, values, null, null)
        return "$relative/$name"
    }
}
