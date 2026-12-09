package com.kikoeta.kikoeta_app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 安卓可选外置下载目录桥接（`Documents/kikoeta`）。
 *
 * 默认下载仍落在应用私有目录；用户显式开启外置选项后，通过本模块校验并申请
 * 外部存储权限（Android 11+ 使用 MANAGE_EXTERNAL_STORAGE，Android 10 及以下使用
 * 旧版读写权限），并在目标目录自动写入 `.nomedia` 以避免污染相册和音乐库。
 */
class DownloadStorage(private val activity: Activity) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "kikoeta/download_storage"
        private const val REQUEST_CODE_MANAGE_STORAGE = 0x4B46
        private const val REQUEST_CODE_LEGACY_STORAGE = 0x4B47
        private const val FOLDER_NAME = "kikoeta"
    }

    private var pendingPermissionResult: MethodChannel.Result? = null

    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasPermission" -> result.success(hasPermission())
            "requestPermission" -> requestPermission(result)
            "resolveExternalVoiceDir" -> result.success(resolveExternalVoiceDir())
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int): Boolean {
        if (requestCode != REQUEST_CODE_MANAGE_STORAGE) return false
        val pending = pendingPermissionResult ?: return true
        pendingPermissionResult = null
        pending.success(hasPermission())
        return true
    }

    fun onRequestPermissionsResult(requestCode: Int): Boolean {
        if (requestCode != REQUEST_CODE_LEGACY_STORAGE) return false
        val pending = pendingPermissionResult ?: return true
        pendingPermissionResult = null
        pending.success(hasPermission())
        return true
    }

    private fun hasPermission(): Boolean {
        return when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.R ->
                Environment.isExternalStorageManager()
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.M ->
                activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                    PackageManager.PERMISSION_GRANTED &&
                    activity.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) ==
                    PackageManager.PERMISSION_GRANTED
            else -> true
        }
    }

    private fun requestPermission(result: MethodChannel.Result) {
        if (hasPermission()) {
            result.success(true)
            return
        }
        if (pendingPermissionResult != null) {
            result.error("busy", "Another storage permission request is active.", null)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val appIntent = Intent(
                Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                Uri.parse("package:${activity.packageName}"),
            )
            val fallbackIntent = Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
            val intent = if (appIntent.resolveActivity(activity.packageManager) != null) {
                appIntent
            } else {
                fallbackIntent
            }
            try {
                pendingPermissionResult = result
                @Suppress("DEPRECATION")
                activity.startActivityForResult(intent, REQUEST_CODE_MANAGE_STORAGE)
            } catch (error: Exception) {
                pendingPermissionResult = null
                result.error("open_settings_failed", error.message, null)
            }
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            pendingPermissionResult = result
            activity.requestPermissions(
                arrayOf(
                    Manifest.permission.WRITE_EXTERNAL_STORAGE,
                    Manifest.permission.READ_EXTERNAL_STORAGE,
                ),
                REQUEST_CODE_LEGACY_STORAGE,
            )
            return
        }
        result.success(true)
    }

    private fun resolveExternalVoiceDir(): String? {
        if (!hasPermission()) return null
        return try {
            @Suppress("DEPRECATION")
            val docs = Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOCUMENTS,
            )
            val target = File(docs, FOLDER_NAME)
            if (!target.isDirectory && !target.mkdirs()) return null
            val probe = File(target, ".kikoeta_write_probe")
            probe.writeBytes(ByteArray(0))
            probe.delete()
            val nomedia = File(target, ".nomedia")
            if (!nomedia.exists()) {
                try {
                    nomedia.createNewFile()
                } catch (_: Exception) {
                    // Best effort: failing to create .nomedia should not block downloads.
                }
            }
            target.absolutePath
        } catch (_: Exception) {
            null
        }
    }
}
