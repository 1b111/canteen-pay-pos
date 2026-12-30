package com.zkfingerpos

import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {

    private var reader: ReaderBridge? = null
    private var cards: CardBridge? = null
    private var customer: CustomerDisplayBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        reader = ReaderBridge(this, messenger)
        cards = CardBridge(this, messenger)
        customer = CustomerDisplayBridge(this, messenger)

        MethodChannel(messenger, "vaultpos/system").setMethodCallHandler { call, result ->
            when (call.method) {
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("bad_args", "path is required", null)
                    } else {
                        try {
                            installApk(File(path))
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("install_failed", e.message, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Hands a downloaded update to Android's own installer. */
    private fun installApk(file: File) {
        // Only files this app downloaded into its own updates folder.
        val updates = File(cacheDir, "updates").canonicalFile
        val target = file.canonicalFile
        require(target.parentFile == updates && target.isFile) { "Not an update file" }

        val uri = FileProvider.getUriForFile(this, "$packageName.files", target)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        reader?.handleIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        cards?.onResume()
        customer?.onResume()
    }

    override fun onPause() {
        cards?.onPause()
        super.onPause()
    }

    override fun onStop() {
        customer?.onStop()
        super.onStop()
    }

    override fun onDestroy() {
        reader?.release()
        customer?.release()
        reader = null
        cards = null
        customer = null
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        reader?.onPermissionsResult(requestCode)
    }
}
