package com.sabiwallet.app

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * Sako (docs/SAKO_SPEC.md 8.2): entry point for text shared to Sabi
 * (ACTION_SEND text/plain) and for tapped `sako:` / App Link URLs.
 *
 * Disabled in the manifest. Only a build with `SABI_SAKO_BETA=true` turns it
 * on at runtime (`setInboundEnabled` on `com.sabiwallet.app/sako_inbound`), so with
 * the flag off Sabi is not a share target and opens no links.
 *
 * A trampoline: it hands the text to [SakoInbox] (in this process, so no
 * other app can inject it into MainActivity through intent extras), brings
 * the existing Sabi task to the front (or starts it), and finishes. That
 * keeps a share from creating a second MainActivity (and a second Flutter
 * engine) inside the sharing app's task, and leaves MainActivity's launch
 * mode and Flutter's deep-link routing untouched.
 *
 * Needs no permission. Reads no SMS. Never logs the text (it may be a bearer
 * token).
 */
class SakoInboundActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            val i = intent
            val text: String? = when (i?.action) {
                Intent.ACTION_SEND ->
                    if (i.type?.startsWith("text/") == true) {
                        i.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
                    } else {
                        null
                    }
                // Full URI, fragment included (that is where the frame is).
                Intent.ACTION_VIEW -> i.dataString
                else -> null
            }
            val source = if (i?.action == Intent.ACTION_SEND) "share" else "link"
            if (!text.isNullOrBlank()) SakoInbox.put(source, text)
            startActivity(
                Intent(this, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        } catch (e: Exception) {
            // Nothing to do; never log the text.
        }
        finish()
    }
}

/**
 * Process-wide hand-over from [SakoInboundActivity] to Dart. Holds at most
 * one pending text, in memory only.
 */
object SakoInbox {
    /** Longer text is cut (Dart ignores anything this long anyway). */
    const val MAX_CHARS = 64 * 1024

    private var pending: Pair<String, String>? = null

    /** Called on the main thread when a text arrives (MainActivity pings Dart). */
    @Volatile
    var listener: (() -> Unit)? = null

    fun put(source: String, text: String) {
        synchronized(this) {
            pending = source to (if (text.length > MAX_CHARS) text.substring(0, MAX_CHARS) else text)
        }
        listener?.invoke()
    }

    fun take(): Pair<String, String>? = synchronized(this) {
        val p = pending
        pending = null
        p
    }
}
