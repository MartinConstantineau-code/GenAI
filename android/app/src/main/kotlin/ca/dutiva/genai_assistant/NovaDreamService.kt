package ca.dutiva.genai_assistant

import android.content.Context
import android.service.dreams.DreamService
import android.widget.LinearLayout
import android.widget.TextView

/// Android removed lockscreen widgets in API 21 and always-on-display is
/// OEM-controlled — the closest user-selectable surface left is the
/// screen saver (dream): while the phone is docked/charging it can show
/// Nova's last reply and the time. Enabled system-wide under
/// Settings → Display → Screen saver.
class NovaDreamService : DreamService() {

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        isInteractive = false
        isFullscreen = true
    }

    override fun onDreamingStarted() {
        super.onDreamingStarted()
        val prefs = applicationContext.getSharedPreferences(
            "FlutterSharedPreferences",
            Context.MODE_PRIVATE,
        )
        val reply = prefs.getString("flutter.nova_last_reply", null)
            ?: "Ask Nova anything"
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(120, 200, 120, 120)
        }
        layout.addView(
            TextView(this).apply {
                text = "✨ Nova"
                textSize = 28f
                setTextColor(0xFF80CBC4.toInt())
            },
        )
        layout.addView(
            TextView(this).apply {
                text = reply
                textSize = 20f
                setTextColor(0xFFFFFFFF.toInt())
                setPadding(0, 40, 0, 0)
            },
        )
        setContentView(layout)
    }
}
