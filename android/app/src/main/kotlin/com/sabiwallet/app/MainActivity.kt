package com.sabiwallet.app

import android.content.Intent
import android.provider.ContactsContract
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.sabiwallet.app/background"
    private val SAKO_CHANNEL = "com.sabiwallet.app/sako_inbound"
    private val SENSITIVE_CLIP_LABEL = "sabi_sensitive"
    private val CONTACTS_CHANNEL = "com.sabiwallet.app/contacts"

    // Contact picker: the system's own picker (ACTION_PICK on phone
    // numbers). The person chooses one number there; Android grants Sabi a
    // one-time read of only that row, so no READ_CONTACTS permission is
    // needed and the address book is never read.
    private var pendingPick: MethodChannel.Result? = null
    private val pickPhoneLauncher =
        registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { res ->
            val result = pendingPick ?: return@registerForActivityResult
            pendingPick = null
            val uri = res.data?.data
            if (res.resultCode != RESULT_OK || uri == null) {
                result.success(null)
                return@registerForActivityResult
            }
            try {
                val projection = arrayOf(
                    ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                    ContactsContract.CommonDataKinds.Phone.NUMBER
                )
                contentResolver.query(uri, projection, null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        result.success(
                            mapOf(
                                "name" to (c.getString(0) ?: ""),
                                "number" to (c.getString(1) ?: "")
                            )
                        )
                    } else {
                        result.success(null)
                    }
                } ?: result.success(null)
            } catch (e: Exception) {
                result.error("contacts", e.javaClass.simpleName, null)
            }
        }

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
            } else if (call.method == "copySensitive") {
                // Recovery phrase copy: labelled so it can be cleared later,
                // and marked sensitive so Android 13+ hides it from the
                // clipboard preview. The text is never logged.
                val text = call.argument<String>("text") ?: ""
                val clipboard = getSystemService(android.content.Context.CLIPBOARD_SERVICE)
                    as android.content.ClipboardManager
                val clip = android.content.ClipData.newPlainText(SENSITIVE_CLIP_LABEL, text)
                clip.description.extras = android.os.PersistableBundle().apply {
                    // ClipDescription.EXTRA_IS_SENSITIVE (API 33); older
                    // versions ignore it.
                    putBoolean("android.content.extra.IS_SENSITIVE", true)
                }
                clipboard.setPrimaryClip(clip)
                result.success(true)
            } else if (call.method == "clearSensitiveClipboard") {
                // Clear only a clip Sabi put there; leave anything else.
                val clipboard = getSystemService(android.content.Context.CLIPBOARD_SERVICE)
                    as android.content.ClipboardManager
                val label = try {
                    clipboard.primaryClipDescription?.label?.toString()
                } catch (e: Exception) {
                    null
                }
                if (label == SENSITIVE_CLIP_LABEL) {
                    if (android.os.Build.VERSION.SDK_INT >= 28) {
                        clipboard.clearPrimaryClip()
                    } else {
                        clipboard.setPrimaryClip(android.content.ClipData.newPlainText("", ""))
                    }
                    result.success(true)
                } else {
                    result.success(false)
                }
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CONTACTS_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method != "pickPhone") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (pendingPick != null) {
                    result.error("contacts", "busy", null)
                    return@setMethodCallHandler
                }
                val intent = Intent(
                    Intent.ACTION_PICK,
                    ContactsContract.CommonDataKinds.Phone.CONTENT_URI
                )
                try {
                    pendingPick = result
                    pickPhoneLauncher.launch(intent)
                } catch (e: Exception) {
                    // No contacts app on the device.
                    pendingPick = null
                    result.error("contacts", "no_picker", null)
                }
            }

        // Sako (docs/SAKO_SPEC.md 8.2). Dart only uses this channel when
        // SABI_SAKO_BETA is on; with it off Dart only calls
        // setInboundEnabled(false). No SMS permission, no SMS reading.
        val sako = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SAKO_CHANNEL)
        sako.setMethodCallHandler { call, result ->
            when (call.method) {
                "takePending" -> {
                    val p = SakoInbox.take()
                    result.success(p?.let { mapOf("source" to it.first, "text" to it.second) })
                }
                "setInboundEnabled" -> {
                    // Turns the share target and link filters on or off.
                    // Off = the manifest default (disabled).
                    val on = call.argument<Boolean>("enabled") ?: false
                    val component = android.content.ComponentName(this, SakoInboundActivity::class.java)
                    val want = if (on) {
                        android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                    } else {
                        android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
                    }
                    try {
                        if (packageManager.getComponentEnabledSetting(component) != want) {
                            packageManager.setComponentEnabledSetting(
                                component,
                                want,
                                android.content.pm.PackageManager.DONT_KILL_APP
                            )
                        }
                        result.success(on)
                    } catch (e: Exception) {
                        result.error("sako", e.javaClass.simpleName, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        SakoInbox.listener = {
            runOnUiThread { sako.invokeMethod("inboundAvailable", null) }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        SakoInbox.listener = null
        super.cleanUpFlutterEngine(flutterEngine)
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
