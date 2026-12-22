package ca.dutiva.genai_assistant

import android.content.Intent
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FragmentActivity base is required by local_auth for biometric prompts.
class MainActivity : FlutterFragmentActivity() {
    private var channel: MethodChannel? = null
    // Shared content from other apps, buffered until Dart consumes it.
    private var pendingShare: HashMap<String, Any?>? = null

    // External API: other apps can ask Nova things with an ASK intent —
    // the prompt is consumed by Dart like a widget voice-note tap.
    private var pendingAsk: String? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        pendingShare = extractShare(intent)
        pendingAsk = extractAsk(intent)
    }

    private fun extractAsk(i: Intent?): String? {
        // NFC tags / QR links / automation deep links: nova://ask?q=...
        if ((i?.action == Intent.ACTION_VIEW ||
                i?.action == "android.nfc.action.NDEF_DISCOVERED") &&
            i.data?.scheme == "nova" && i.data?.host == "ask"
        ) {
            val q = i.data?.getQueryParameter("q") ?: return null
            i.data = null
            return q.ifBlank { null }
        }
        if (i?.action != "ca.dutiva.genai_assistant.ASK") return null
        val prompt = i.getStringExtra("prompt") ?: return null
        i.removeExtra("prompt")
        // The caller says where answers should go: explicit-package
        // broadcasts are the only kind modern Android delivers reliably.
        i.getStringExtra("reply_package")?.let {
            replyTarget = it
            i.removeExtra("reply_package")
        }
        return prompt.ifBlank { null }
    }

    companion object {
        // Package the next reply broadcast targets — set by the caller's
        // reply_package extra, defaulting to any registered receiver.
        var replyTarget: String? = null
    }

    // Reads EXTRA_TEXT / EXTRA_STREAM out of a SEND intent, copying any
    // shared images into cache files Dart can open directly. Returns
    // null when the intent isn't a share.
    private fun extractShare(i: Intent?): HashMap<String, Any?>? {
        if (i == null) return null
        val action = i.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return null
        val out = HashMap<String, Any?>()
        i.getStringExtra(Intent.EXTRA_TEXT)?.let { if (it.isNotBlank()) out["text"] = it }
        val files = ArrayList<String>()
        fun copyUri(uri: android.net.Uri) {
            try {
                val mime = contentResolver.getType(uri) ?: ""
                val ext = when {
                    mime.contains("png") -> ".png"
                    mime.contains("webp") -> ".webp"
                    else -> ".jpg"
                }
                val f = java.io.File(cacheDir, "share_${System.currentTimeMillis()}_${files.size}$ext")
                contentResolver.openInputStream(uri)?.use { inp ->
                    f.outputStream().use { inp.copyTo(it) }
                }
                files.add(f.absolutePath)
            } catch (_: Exception) {}
        }
        if (action == Intent.ACTION_SEND) {
            @Suppress("DEPRECATION")
            (i.getParcelableExtra<android.net.Uri>(Intent.EXTRA_STREAM))?.let { copyUri(it) }
        } else {
            @Suppress("DEPRECATION")
            (i.getParcelableArrayListExtra<android.net.Uri>(Intent.EXTRA_STREAM))?.forEach { copyUri(it) }
        }
        if (files.isNotEmpty()) out["files"] = files
        if (out.isEmpty()) return null
        // Consume the extras so a stale intent can't reshare on rotation.
        i.removeExtra(Intent.EXTRA_TEXT)
        i.removeExtra(Intent.EXTRA_STREAM)
        return out
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nova/wakeservice")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val svc = Intent(this, NovaWakeService::class.java)
                        if (android.os.Build.VERSION.SDK_INT >= 26) startForegroundService(svc) else startService(svc)
                        result.success(true)
                    }
                    "stop" -> {
                        stopService(Intent(this, NovaWakeService::class.java))
                        result.success(true)
                    }
                    "bringToFrontVoice" -> {
                        // Relaunch the activity with the voice autostart flag —
                        // the existing consumeVoiceAutostart pipeline takes over.
                        val open = Intent(this, MainActivity::class.java)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                            .putExtra("voice", true)
                        startActivity(open)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nova/settings")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openNotificationAccess" -> {
                        startActivity(
                            Intent("android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS")
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(null)
                    }
                    // External API: Dart asks once at startup whether an
                    // ASK intent launched the app.
                    "consumeAsk" -> {
                        result.success(pendingAsk)
                        pendingAsk = null
                    }
                    // Intents hub: device panels any app may open.
                    "openPanel" -> {
                        val kind = call.argument<String>("kind") ?: "settings"
                        val action = when (kind) {
                            "wifi" -> android.provider.Settings.ACTION_WIFI_SETTINGS
                            "bluetooth" -> android.provider.Settings.ACTION_BLUETOOTH_SETTINGS
                            "display" -> android.provider.Settings.ACTION_DISPLAY_SETTINGS
                            "location" -> android.provider.Settings.ACTION_LOCATION_SOURCE_SETTINGS
                            "apps" -> android.provider.Settings.ACTION_MANAGE_APPLICATIONS_SETTINGS
                            "battery" -> android.provider.Settings.ACTION_BATTERY_SAVER_SETTINGS
                            else -> android.provider.Settings.ACTION_SETTINGS
                        }
                        startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(null)
                    }
                    // Media volume 0-100 — no permission needed.
                    "setVolume" -> {
                        val percent = call.argument<Int>("percent") ?: 50
                        val audio = getSystemService(android.media.AudioManager::class.java)
                        val max = audio.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)
                        val level = (max * percent.coerceIn(0, 100)) / 100
                        audio.setStreamVolume(android.media.AudioManager.STREAM_MUSIC, level, 0)
                        result.success(level * 100 / max)
                    }
                    // Screen brightness needs the WRITE_SETTINGS special
                    // permission — send the user to grant it once.
                    "setBrightness" -> {
                        val percent = call.argument<Int>("percent") ?: 50
                        if (!android.provider.Settings.System.canWrite(this)) {
                            startActivity(
                                Intent(android.provider.Settings.ACTION_MANAGE_WRITE_SETTINGS)
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            result.success(-1)
                        } else {
                            android.provider.Settings.System.putInt(
                                contentResolver,
                                android.provider.Settings.System.SCREEN_BRIGHTNESS,
                                (255 * percent.coerceIn(1, 100)) / 100,
                            )
                            result.success(percent)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // External API responses: forward Dart's reply broadcast as an
        // Android broadcast other apps can register a receiver for.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nova/broadcast")
            .setMethodCallHandler { call, result ->
                if (call.method == "reply") {
                    val text = call.argument<String>("text") ?: ""
                    val intent = Intent("ca.dutiva.genai_assistant.RESPONSE")
                        .putExtra("reply", text)
                    // Replies are private: when the caller named its
                    // package, only that package can receive the answer.
                    replyTarget?.let { intent.setPackage(it) }
                    sendBroadcast(intent)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nova/widget",
        ).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> {
                        NovaWidgetProvider.updateAll(applicationContext)
                        result.success(null)
                    }
                    // Cold start: Dart asks once it is ready. Reading the
                    // activity intent here means no state to keep in sync.
                    "consumeVoiceAutostart" -> {
                        // Widget taps carry the extra; assistant-gesture
                        // launches arrive with the ASSIST action.
                        val voice = intent?.getBooleanExtra("voice", false) == true ||
                            intent?.action == Intent.ACTION_ASSIST
                        if (voice) intent?.removeExtra("voice")
                        result.success(voice)
                    }
                    "consumeShare" -> {
                        val share = pendingShare
                        pendingShare = null
                        result.success(share)
                    }
                    "consumeNewChat" -> {
                        val nc = intent?.getBooleanExtra("newchat", false) == true
                        if (nc) intent?.removeExtra("newchat")
                        result.success(nc)
                    }
                    "consumeVoiceNote" -> {
                        val note = intent?.getBooleanExtra("voicenote", false) == true
                        if (note) intent?.removeExtra("voicenote")
                        result.success(note)
                    }
                    "consumeBriefing" -> {
                        val briefing = intent?.getBooleanExtra("briefing", false) == true
                        if (briefing) intent?.removeExtra("briefing")
                        result.success(briefing)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    // Warm start: app already running, widget tap delivers a new intent.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra("voice", false) ||
            intent.action == Intent.ACTION_ASSIST
        ) {
            channel?.invokeMethod("voiceStart", null)
            intent.removeExtra("voice")
        }
        if (intent.getBooleanExtra("briefing", false)) {
            channel?.invokeMethod("briefingStart", null)
            intent.removeExtra("briefing")
        }
        if (intent.getBooleanExtra("voicenote", false)) {
            channel?.invokeMethod("voiceNoteStart", null)
            intent.removeExtra("voicenote")
        }
        if (intent.getBooleanExtra("newchat", false)) {
            channel?.invokeMethod("newChatStart", null)
            intent.removeExtra("newchat")
        }
        val share = extractShare(intent)
        if (share != null) channel?.invokeMethod("sharedContent", share)
        // Warm ASK intents — cold ones are consumed by Dart at startup.
        val ask = extractAsk(intent)
        if (ask != null) channel?.invokeMethod("askStart", ask)
    }
}
