package dev.wyny.mygo_music_mobile

import android.app.UiModeManager
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import com.ryanheise.audioservice.AudioServiceForegroundBridge
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "futuremusic/qq_music_auth")
            .setMethodCallHandler { call, result ->
                if (call.method != "open") { result.notImplemented(); return@setMethodCallHandler }
                val uri = call.argument<String>("url")?.let { Uri.parse(it) }
                if (uri?.scheme != "qqmusic" || uri.host != "qq.com" || uri.path != "/ui/openUrl") {
                    result.success(false); return@setMethodCallHandler
                }
                try {
                    startActivity(Intent(Intent.ACTION_VIEW, uri).setPackage("com.tencent.qqmusic"))
                    result.success(true)
                } catch (_: Exception) { result.success(false) }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "futuremusic/soda_verify")
            .setMethodCallHandler { call, result ->
                if (call.method != "open") { result.notImplemented(); return@setMethodCallHandler }
                val uri = call.argument<String>("url")?.let { Uri.parse(it) }
                if (uri?.scheme != "http" || uri.host != "127.0.0.1" || uri.path != "/security_host.html") {
                    result.success(false); return@setMethodCallHandler
                }
                try {
                    startActivity(Intent(Intent.ACTION_VIEW, uri))
                    result.success(true)
                } catch (_: Exception) { result.success(false) }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "futuremusic/tv_mode")
            .setMethodCallHandler { call, result ->
                if (call.method != "isAndroidTv") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                result.success(isAndroidTvDevice())
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "futuremusic/audio_foreground")
            .setMethodCallHandler { call, result ->
                if (call.method != "stopForegroundRemove") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                AudioServiceForegroundBridge.stopForegroundRemove()
                result.success(null)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "futuremusic/app_update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getVersion" -> {
                        try {
                            val info = packageManager.getPackageInfo(packageName, 0)
                            val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                info.longVersionCode.toInt()
                            } else {
                                @Suppress("DEPRECATION")
                                info.versionCode
                            }
                            result.success(
                                mapOf(
                                    "version" to (info.versionName ?: ""),
                                    "buildNumber" to versionCode,
                                    "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
                                )
                            )
                        } catch (_: Exception) {
                            result.success(null)
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            val file = File(path).canonicalFile
                            val cacheRoot = File(cacheDir, "app_updates").canonicalFile
                            if (!file.exists() || !file.path.startsWith(cacheRoot.path + File.separator)) {
                                result.success(false)
                                return@setMethodCallHandler
                            }
                            val apkUri = FileProvider.getUriForFile(
                                this,
                                "$packageName.update.fileprovider",
                                file
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(apkUri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "openUrl" -> {
                        val text = call.argument<String>("url")?.trim().orEmpty()
                        val allowed = text.startsWith("https://github.com/jypleo/future_music") ||
                            text.startsWith("https://gh-proxy.com/https://github.com/jypleo/future_music")
                        if (!allowed) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(text)))
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Suppress("DEPRECATION")
    private fun isAndroidTvDevice(): Boolean {
        val uiModeManager = getSystemService(UI_MODE_SERVICE) as? UiModeManager
        if (uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION) {
            return true
        }
        return packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_TELEVISION)
    }
}
