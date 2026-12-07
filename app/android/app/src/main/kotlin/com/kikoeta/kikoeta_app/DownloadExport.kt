package com.kikoeta.kikoeta_app

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 下载导出桥接。
 *
 * Dart 侧先生成临时 zip，本模块把文件发布到公共下载目录。Android 10 起走
 * MediaStore（无需存储权限）；更低版本直接写入公共目录，并按需申请旧版写权限。
 */
class DownloadExport(private val activity: Activity) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "kikoeta/download_export"

        // 与通知权限的 1001 区分，避免结果串线。
        private const val REQUEST_CODE = 0x4B45
        private const val DEFAULT_RELATIVE_PATH = "Download/kikoeta"
        private const val MIME_ZIP = "application/zip"
    }

    private data class ExportFile(val source: File, val name: String)

    private data class PendingExport(
        val files: List<ExportFile>,
        val relativePath: String,
        val result: MethodChannel.Result,
    )

    private var pending: PendingExport? = null

    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "saveZips" -> saveZips(call, result)
            else -> result.notImplemented()
        }
    }

    private fun saveZips(call: MethodCall, result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", "另一个导出任务仍在进行。", null)
            return
        }
        val rawFiles = (call.arguments as? Map<*, *>)?.get("files") as? List<*>
        val files = rawFiles.orEmpty().mapNotNull { entry ->
            val map = entry as? Map<*, *> ?: return@mapNotNull null
            val path = map["path"] as? String ?: return@mapNotNull null
            val name = map["name"] as? String ?: return@mapNotNull null
            ExportFile(File(path), name)
        }
        if (files.isEmpty()) {
            result.error("no_files", "没有可导出的文件。", null)
            return
        }
        val relativePath =
            (call.arguments as? Map<*, *>)?.get("relativePath") as? String
                ?: DEFAULT_RELATIVE_PATH

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q && !canWriteLegacyStorage()) {
            pending = PendingExport(files, relativePath, result)
            activity.requestPermissions(
                arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                REQUEST_CODE,
            )
            return
        }
        copyInBackground(files, relativePath, result)
    }

    /** 由 MainActivity 转发；返回 true 表示这次结果属于本模块。 */
    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val task = pending ?: return true
        pending = null
        if (grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        ) {
            copyInBackground(task.files, task.relativePath, task.result)
        } else {
            task.result.error("permission_denied", "没有存储写入权限。", null)
        }
        return true
    }

    private fun canWriteLegacyStorage(): Boolean =
        activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED

    private fun copyInBackground(
        files: List<ExportFile>,
        relativePath: String,
        result: MethodChannel.Result,
    ) {
        Thread {
            try {
                val location = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    saveToMediaStore(files, relativePath)
                } else {
                    saveToLegacyDirectory(files, relativePath)
                }
                activity.runOnUiThread { result.success(location) }
            } catch (error: Exception) {
                activity.runOnUiThread {
                    result.error(
                        "export_failed",
                        error.message ?: "导出失败。",
                        null,
                    )
                }
            }
        }.start()
    }

    private fun saveToMediaStore(
        files: List<ExportFile>,
        relativePath: String,
    ): String {
        val resolver = activity.contentResolver
        val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        for (file in files) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
                put(MediaStore.MediaColumns.MIME_TYPE, MIME_ZIP)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(collection, values)
                ?: throw IllegalStateException("无法创建导出文件：${file.name}")
            try {
                resolver.openOutputStream(uri)?.use { output ->
                    file.source.inputStream().use { input -> input.copyTo(output) }
                } ?: throw IllegalStateException("无法写入导出文件：${file.name}")
                resolver.update(
                    uri,
                    ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
                    null,
                    null,
                )
            } catch (error: Exception) {
                resolver.delete(uri, null, null)
                throw error
            }
        }
        return relativePath
    }

    private fun saveToLegacyDirectory(
        files: List<ExportFile>,
        relativePath: String,
    ): String {
        val root = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_DOWNLOADS,
        )
        val folder = File(root, relativePath.substringAfterLast('/'))
        if (!folder.isDirectory && !folder.mkdirs()) {
            throw IllegalStateException("无法创建导出目录：${folder.path}")
        }
        for (file in files) {
            val target = File(folder, file.name)
            file.source.inputStream().use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            }
            MediaScannerConnection.scanFile(
                activity,
                arrayOf(target.absolutePath),
                arrayOf(MIME_ZIP),
                null,
            )
        }
        return relativePath
    }
}
