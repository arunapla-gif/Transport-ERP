package com.example.transport_erp_app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val updaterChannel = "com.transporterp/updater"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, updaterChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCacheDir" -> {
                        result.success(cacheDir.absolutePath)
                    }
                    "installApk" -> {
                        val filePath = call.argument<String>("path")
                        if (filePath.isNullOrBlank()) {
                            result.error("INVALID_PATH", "APK path is empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val srcFile = File(filePath)
                            if (!srcFile.exists()) {
                                result.error("NOT_FOUND", "APK file does not exist", null)
                                return@setMethodCallHandler
                            }

                            // Android 8+ requires user permission to install APKs from this app
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                                !packageManager.canRequestPackageInstalls()
                            ) {
                                val permIntent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName")
                                ).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(permIntent)
                                result.success("NEEDS_PERMISSION")
                                return@setMethodCallHandler
                            }

                            // Guarantee APK sits directly inside cacheDir so FileProvider <cache-path> always resolves
                            val targetFile = if (srcFile.parentFile?.canonicalPath == cacheDir.canonicalPath) {
                                srcFile
                            } else {
                                File(cacheDir, "ap_bell_erp_update.apk").also { dest ->
                                    srcFile.copyTo(dest, overwrite = true)
                                }
                            }

                            val uri = FileProvider.getUriForFile(
                                this,
                                "${applicationContext.packageName}.fileprovider",
                                targetFile
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success("OK")
                        } catch (e: Exception) {
                            result.error("INSTALL_ERROR", e.message ?: "Failed to launch installer", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
