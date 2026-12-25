package com.npznnz.mediadownloader

import android.Manifest
import android.app.DownloadManager
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "media_downloader/background"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        ensureNotificationPermission()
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
                    "openFolder" -> {
                        result.success(openFolderInFileManager(
                            call.argument<String>("dir") ?: ""))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// 用系统文件管理器打开目录：
    /// 1) resource/folder MIME（多数文件管理器支持）
    /// 2) 回退到系统下载应用
    private fun openFolderInFileManager(dir: String): Boolean {
        val d = java.io.File(dir)
        if (!d.exists()) d.mkdirs()
        try {
            val i = Intent(Intent.ACTION_VIEW)
                .setDataAndType(android.net.Uri.parse("file://$dir"), "resource/folder")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            startActivity(i)
            return true
        } catch (_: Exception) {
        }
        try {
            startActivity(Intent(DownloadManager.ACTION_VIEW_DOWNLOADS))
            return true
        } catch (_: Exception) {
        }
        return false
    }

    /// Android 13+ 通知需要运行时权限：首次启动前台服务时顺带申请
    private fun ensureNotificationPermission() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 12024)
        }
    }
}
