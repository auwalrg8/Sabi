package com.sabi.app

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.sabi.app/background"

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // Set up working directory for Breez SDK before Flutter initializes
        // The FileProvider in AndroidManifest.xml + Breez file paths configuration
        // will handle the storage.sql location issue
        try {
            val appDir = getFilesDir().absolutePath
            val dir = File(appDir)
            if (!dir.exists()) {
                dir.mkdirs()
            }
            System.setProperty("user.dir", appDir)
            println("✅ Breez SDK working directory configured: $appDir")
        } catch (e: Exception) {
            println("❌ Failed to set working directory: ${e.message}")
        }
        
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "moveToBackground") {
                moveTaskToBack(true)
                result.success(true)
            } else if (call.method == "setSecureScreen") {
                // Blocks screenshots, screen recording and the recents preview
                // while sensitive content (the recovery phrase) is visible.
                val secure = call.argument<Boolean>("secure") ?: false
                runOnUiThread {
                    if (secure) {
                        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                    }
                }
                result.success(true)
            } else {
                result.notImplemented()
            }
        }
    }
    
    /**
     * Override onBackPressed to move app to background instead of killing it.
     * This keeps the app running and maintains wallet connections.
     */
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        // Move task to back (minimize) instead of finishing the activity
        moveTaskToBack(true)
    }
}
