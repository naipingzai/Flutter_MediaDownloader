package com.npznnz.mediadownloader

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Matrix
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.DocumentsContract
import android.provider.Settings
import android.view.WindowManager
import java.io.ByteArrayOutputStream
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "media_downloader/background"

    private val reqNotification = 12024
    private val reqBattery = 12025
    private val reqExport = 12026
    private var keepAliveResult: MethodChannel.Result? = null // 保活申请的异步回调
    private var exportResult: MethodChannel.Result? = null
    private var exportPaths: List<String> = emptyList()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "media_downloader/foreground_keep_alive",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepScreenOn" -> {
                    keepScreenOn = call.argument<Boolean>("enabled") ?: false
                    applyKeepScreenOn(keepScreenOn)
                    result.success(true)
                }
                "setBlackout" -> result.success(true)
                "query" -> result.success(
                    mapOf("supported" to true, "enabled" to keepScreenOn))
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "media_downloader/video_poster")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "firstFrame" -> {
                        val path = call.argument<String>("path")
                        val timeMs = (call.argument<Number>("timeMs") ?: 0).toLong()
                        if (path == null) {
                            result.success(null)
                        } else {
                            extractVideoFrame(path, timeMs, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        DownloadForegroundService.start(
                            this, call.argument<String>("text") ?: "下载进行中")
                        result.success(null)
                    }
                    "update" -> {
                        DownloadForegroundService.update(
                            this, call.argument<String>("text") ?: "")
                        result.success(null)
                    }
                    "stop" -> {
                        DownloadForegroundService.stop(this)
                        result.success(null)
                    }
                    // 查询保活实际状态（不弹窗）
                    "checkKeepAlive" -> result.success(keepAliveState())
                    // 静默恢复：权限齐备则直接拉起服务，不齐只回报状态
                    "resumeKeepAlive" -> {
                        if (keepAlivePermitted()) {
                            DownloadForegroundService.start(this, KEEP_ALIVE_TEXT)
                        }
                        result.success(keepAliveState())
                    }
                    // 申请保活：依次弹通知权限、电池优化白名单，全部通过后启动前台服务
                    "requestKeepAlive" -> {
                        keepAliveResult = result
                        requestNotificationThenBattery()
                    }
                    // 关闭保活意愿；服务是否停止由 Dart 侧按下载状态决定
                    "disableKeepAlive" -> result.success(null)
                    "exportFiles" -> startExport(
                        call.argument<List<String>>("paths") ?: emptyList(),
                        result,
                    )
                    else -> result.notImplemented()
                }
            }
    }

    private companion object {
        const val KEEP_ALIVE_TEXT = "后台保活中"
        var keepScreenOn = false
    }

    private fun applyKeepScreenOn(enabled: Boolean) {
        runOnUiThread {
            if (enabled) {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
    }

    override fun onResume() {
        super.onResume()
        if (keepScreenOn) applyKeepScreenOn(true)
    }

    // ============================== 后台保活 ==============================

    private fun notificationGranted(): Boolean =
        Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED

    private fun batteryIgnored(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val pm = getSystemService(POWER_SERVICE) as PowerManager
        return pm.isIgnoringBatteryOptimizations(packageName)
    }

    private fun keepAlivePermitted(): Boolean =
        notificationGranted() && batteryIgnored()

    private fun keepAliveState(): Map<String, Any> {
        val notif = notificationGranted()
        val batt = batteryIgnored()
        return mapOf(
            "supported" to true,
            "notification" to notif,
            "battery" to batt,
            "active" to (notif && batt),
        )
    }

    // 申请流程第 1 步：通知权限（Android 13+ 运行时弹窗），拒绝则直接以失败收场
    private fun requestNotificationThenBattery() {
        if (!notificationGranted()) {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS), reqNotification)
            return
        }
        requestBatteryThenFinish()
    }

    // 申请流程第 2 步：电池优化白名单（系统弹窗 / 设置页），授权结果在 onActivityResult 校验
    private fun requestBatteryThenFinish() {
        if (batteryIgnored()) {
            finishKeepAliveRequest()
            return
        }
        val launched = try {
            startActivityForResult(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                    .setData(Uri.parse("package:$packageName")),
                reqBattery,
            )
            true
        } catch (_: Exception) {
            false
        }
        if (!launched) {
            // 个别厂商不支持单应用弹窗，退回白名单总列表页
            try {
                startActivityForResult(
                    Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
                    reqBattery,
                )
                return
            } catch (_: Exception) {
            }
            // 两个入口都不可用时按当前状态收尾，避免 Dart 侧永久等待
            finishKeepAliveRequest()
        }
    }

    // 申请流程收尾：权限齐备则拉起保活前台服务；否则回报缺失项，开关由 Dart 侧回退
    private fun finishKeepAliveRequest() {
        val result = keepAliveResult
        keepAliveResult = null
        val notif = notificationGranted()
        val batt = batteryIgnored()
        if (notif && batt) {
            DownloadForegroundService.start(this, KEEP_ALIVE_TEXT)
            result?.success(
                mapOf(
                    "supported" to true,
                    "notification" to true,
                    "battery" to true,
                    "active" to true,
                ))
        } else {
            result?.success(
                mapOf(
                    "supported" to true,
                    "notification" to notif,
                    "battery" to batt,
                    "active" to false,
                ))
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqNotification) {
            requestBatteryThenFinish()
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == reqBattery) {
            finishKeepAliveRequest()
        } else if (requestCode == reqExport) {
            handleExportResult(resultCode, data)
        }
    }

    // ============================== 导出媒体到系统目录 ==============================

    private fun startExport(paths: List<String>, result: MethodChannel.Result) {
        if (paths.isEmpty()) {
            result.success(mapOf("ok" to false, "error" to "没有可导出的媒体文件"))
            return
        }
        if (exportResult != null) {
            result.success(mapOf("ok" to false, "error" to "正在导出，请稍候"))
            return
        }
        exportResult = result
        exportPaths = paths
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            }
            startActivityForResult(intent, reqExport)
        } catch (e: Exception) {
            exportResult = null
            exportPaths = emptyList()
            result.success(mapOf("ok" to false, "error" to (e.message ?: "无法打开目录选择器")))
        }
    }

    private fun handleExportResult(resultCode: Int, data: Intent?) {
        val result = exportResult ?: return
        val paths = exportPaths
        exportResult = null
        exportPaths = emptyList()
        val treeUri = data?.data
        if (resultCode != Activity.RESULT_OK || treeUri == null) {
            result.success(mapOf("ok" to false, "cancelled" to true))
            return
        }
        try {
            contentResolver.takePersistableUriPermission(
                treeUri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        } catch (_: Exception) {
        }
        Thread {
            var copied = 0
            var error = ""
            try {
                val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
                val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocId)
                for (path in paths) {
                    val src = File(path)
                    if (!src.isFile) continue
                    val mime = guessMime(src.name)
                    val destUri = createOrReplaceDocument(treeUri, parentUri, src.name, mime)
                    contentResolver.openOutputStream(destUri, "w")?.use { out ->
                        src.inputStream().use { input -> input.copyTo(out) }
                    } ?: throw Exception("无法写入 ${src.name}")
                    copied++
                }
            } catch (e: Exception) {
                error = e.message ?: e.toString()
            }
            val response = mutableMapOf<String, Any>(
                "ok" to (error.isEmpty() && copied > 0),
                "count" to copied,
                "dir" to treeUri.toString(),
            )
            if (error.isNotEmpty()) response["error"] = error
            if (error.isEmpty() && copied == 0) response["error"] = "没有可导出的媒体文件"
            runOnUiThread { result.success(response) }
        }.start()
    }

    private fun createOrReplaceDocument(
        treeUri: Uri,
        parentUri: Uri,
        name: String,
        mime: String,
    ): Uri {
        val parentDocId = DocumentsContract.getDocumentId(parentUri)
        val childrenUri =
            DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        var existing: Uri? = null
        try {
            contentResolver.query(
                childrenUri,
                arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                ),
                null,
                null,
                null,
            )?.use { c ->
                while (c.moveToNext()) {
                    val n = c.getString(1) ?: continue
                    if (n == name) {
                        existing = DocumentsContract.buildDocumentUriUsingTree(
                            treeUri, c.getString(0))
                        break
                    }
                }
            }
        } catch (_: Exception) {
        }
        if (existing != null) {
            try {
                DocumentsContract.deleteDocument(contentResolver, existing!!)
            } catch (_: Exception) {
            }
        }
        return DocumentsContract.createDocument(contentResolver, parentUri, mime, name)
            ?: throw Exception("无法创建 $name")
    }

    // 提取视频指定时间点的真实画面作为封面（JPEG），在后台线程执行
    private fun extractVideoFrame(path: String, timeMs: Long, result: MethodChannel.Result) {
        Thread {
            var retriever: MediaMetadataRetriever? = null
            var bitmap: Bitmap? = null
            try {
                retriever = MediaMetadataRetriever()
                retriever.setDataSource(path)
                val option = if (timeMs == 0L) {
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC
                } else {
                    MediaMetadataRetriever.OPTION_CLOSEST
                }
                bitmap = retriever.getFrameAtTime(timeMs * 1000L, option)
                    ?: retriever.frameAtTime
                if (bitmap == null) {
                    runOnUiThread { result.success(null) }
                    return@Thread
                }
                val rotation = retriever
                    .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                    ?.toIntOrNull() ?: 0
                if (rotation != 0) {
                    val matrix = Matrix().apply { postRotate(rotation.toFloat()) }
                    val rotated = Bitmap.createBitmap(
                        bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
                    if (rotated !== bitmap) {
                        bitmap.recycle()
                        bitmap = rotated
                    }
                }
                val maxSide = 1280
                val longest = maxOf(bitmap.width, bitmap.height)
                val scaled = if (longest > maxSide && longest > 0) {
                    val ratio = maxSide.toDouble() / longest
                    Bitmap.createScaledBitmap(
                        bitmap,
                        (bitmap.width * ratio).toInt().coerceAtLeast(1),
                        (bitmap.height * ratio).toInt().coerceAtLeast(1),
                        true,
                    )
                } else {
                    bitmap
                }
                val out = ByteArrayOutputStream()
                scaled.compress(Bitmap.CompressFormat.JPEG, 88, out)
                if (scaled !== bitmap) scaled.recycle()
                val bytes = out.toByteArray()
                runOnUiThread { result.success(bytes) }
            } catch (_: Exception) {
                runOnUiThread { result.success(null) }
            } finally {
                try {
                    bitmap?.recycle()
                } catch (_: Exception) {
                }
                try {
                    retriever?.release()
                } catch (_: Exception) {
                }
            }
        }.start()
    }

    private fun guessMime(name: String): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        return when (ext) {
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "webp" -> "image/webp"
            "gif" -> "image/gif"
            "bmp" -> "image/bmp"
            "mp4" -> "video/mp4"
            "mov" -> "video/quicktime"
            "mkv" -> "video/x-matroska"
            "webm" -> "video/webm"
            "ts" -> "video/mp2t"
            "mp3" -> "audio/mpeg"
            "m4a" -> "audio/mp4"
            "aac" -> "audio/aac"
            "flac" -> "audio/flac"
            "wav" -> "audio/wav"
            "ogg" -> "audio/ogg"
            else -> "application/octet-stream"
        }
    }

}
