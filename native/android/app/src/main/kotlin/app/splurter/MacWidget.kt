package app.splurter

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.widget.RemoteViews
import android.widget.Toast
import org.json.JSONObject

/**
 * Home-screen widget for the paired Mac: name, battery, volume and (Music/Spotify) the current track, plus buttons that lock it,
 * put it to sleep, change its volume, make it ring and press its media keys. The Mac sends "mac_status" every ~30 s and after each
 * command; buttons send "mac_cmd". Lock and Sleep need a second tap within 3 s. Buttons go through [MacWidgetActions], which isn't
 * exported, so another app can't press them.
 *
 * Layout by size: strip (about one row), compact (narrow), wide (about 4x2), large (about 4x3, adds a volume bar).
 */
class MacWidget : AppWidgetProvider() {
    override fun onUpdate(c: Context, m: AppWidgetManager, ids: IntArray) = ids.forEach { update(c, m, it) }
    override fun onAppWidgetOptionsChanged(c: Context, m: AppWidgetManager, id: Int, o: Bundle) = update(c, m, id)

    companion object {
        private const val ACTION = "app.splurter.MAC_CMD"
        private fun prefs(c: Context) = c.getSharedPreferences("mac_widget", Context.MODE_PRIVATE)

        fun save(c: Context, m: JSONObject) {
            val p = prefs(c); val e = p.edit()
            e.putString("name", m.optString("name")).putInt("battery", m.optInt("battery", -1)).putBoolean("charging", m.optBoolean("charging"))
                .putBoolean("remote", m.optBoolean("remote", true)).putInt("volume", (m.optDouble("volume", 0.0) * 100).toInt())
            val np = m.optJSONObject("playing")
            e.putString("track", np?.let { listOf(it.optString("title"), it.optString("artist")).filter { s -> s.isNotEmpty() }.joinToString(" · ") }.orEmpty())
                .putBoolean("playing", np?.optBoolean("playing") ?: false)
            if (p.getBoolean("vol_pending", false)) { e.putBoolean("vol_pending", false); e.apply(); note(c, "Volume ${(m.optDouble("volume", 0.0) * 100).toInt()}%") } else { e.apply(); refresh(c) }
        }

        /** A short message in place of the status line ("Locking…", "Volume 40%"), then back to normal. */
        fun note(c: Context, text: String, ms: Long = 3000) {
            prefs(c).edit().putString("note", text).putLong("note_until", System.currentTimeMillis() + ms).apply()
            refresh(c)
            Handler(Looper.getMainLooper()).postDelayed({ refresh(c) }, ms + 150)
        }

        fun refresh(c: Context) {
            val m = AppWidgetManager.getInstance(c)
            m.getAppWidgetIds(ComponentName(c, MacWidget::class.java)).forEach { update(c, m, it) }
        }

        private fun update(c: Context, m: AppWidgetManager, id: Int) {
            val o = m.getAppWidgetOptions(id)
            val w = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH); val h = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT)
            val layout = when {
                w >= 250 && h in 1..99 -> R.layout.widget_mac_strip
                w >= 250 && h >= 190 -> R.layout.widget_mac_large
                w >= 250 && h >= 110 -> R.layout.widget_mac
                else -> R.layout.widget_mac_small
            }
            val v = RemoteViews(c.packageName, layout)
            val p = prefs(c); val now = System.currentTimeMillis()
            v.setTextViewText(R.id.w_name, p.getString("name", null)?.takeIf { it.isNotEmpty() } ?: "Your Mac")
            val bat = p.getInt("battery", -1)
            v.setTextViewText(R.id.w_status, when {
                !App.link.paired -> "Not paired. Open Splurter."
                !App.link.connected -> "Not reachable"
                p.getLong("note_until", 0) > now -> p.getString("note", "")
                !p.getBoolean("remote", true) -> "Controls are off on the Mac"
                bat >= 0 -> "Connected · $bat%" + if (p.getBoolean("charging", false)) " · Charging" else ""
                else -> "Connected"
            })
            fun btn(view: Int, cmd: String, level: Double? = null) = v.setOnClickPendingIntent(view, PendingIntent.getBroadcast(c, (cmd + level).hashCode(),
                Intent(c, MacWidgetActions::class.java).setAction(ACTION).putExtra("cmd", cmd).apply { if (level != null) putExtra("level", level) },
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            btn(R.id.w_lock, "lock")
            btn(R.id.w_ring, "ring")
            if (layout != R.layout.widget_mac_small) { btn(R.id.w_vdown, "vol_down"); btn(R.id.w_vup, "vol_up") }
            if (layout == R.layout.widget_mac || layout == R.layout.widget_mac_large) {
                btn(R.id.w_sleep, "sleep"); btn(R.id.w_prev, "prev"); btn(R.id.w_play, "play_pause"); btn(R.id.w_next, "next")
                v.setTextViewText(R.id.w_media, p.getString("track", "").orEmpty())
                v.setImageViewResource(R.id.w_playicon, if (p.getBoolean("playing", false)) R.drawable.w_pause else R.drawable.w_play)
            }
            if (layout == R.layout.widget_mac_large) {
                val vol = p.getInt("volume", 0)
                intArrayOf(R.id.w_v1, R.id.w_v2, R.id.w_v3, R.id.w_v4, R.id.w_v5).forEachIndexed { i, sid ->
                    v.setInt(sid, "setBackgroundResource", if (vol > i * 20) R.drawable.seg_on else R.drawable.seg_off)
                    btn(sid, "vol_set", (i + 1) * 0.2)
                }
            }
            m.updateAppWidget(id, v)
        }

        fun pin(c: Context): Boolean {
            val m = AppWidgetManager.getInstance(c)
            return m.isRequestPinAppWidgetSupported && m.requestPinAppWidget(ComponentName(c, MacWidget::class.java), null, null)
        }
    }
}

class MacWidgetActions : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        val cmd = i.getStringExtra("cmd") ?: return
        if (!App.link.connected) {
            // The link service is normally always up; after an update or a force-stop this tap (a user action, so allowed) starts it again.
            runCatching { c.startForegroundService(Intent(c, LinkService::class.java)) }
            Toast.makeText(c, "Reconnecting to your Mac. Try again in a moment.", Toast.LENGTH_SHORT).show(); return
        }
        val p = c.getSharedPreferences("mac_widget", Context.MODE_PRIVATE); val now = System.currentTimeMillis()
        if (cmd == "lock" || cmd == "sleep") { // destructive enough to need a second tap
            if (p.getString("armed", null) != cmd || now - p.getLong("armed_at", 0) > 3000) {
                p.edit().putString("armed", cmd).putLong("armed_at", now).apply()
                MacWidget.note(c, "Tap again to ${if (cmd == "lock") "lock" else "sleep"} the Mac"); return
            }
            p.edit().remove("armed").apply()
        }
        val m = JSONObject().put("t", "mac_cmd").put("cmd", cmd)
        if (i.hasExtra("level")) m.put("level", i.getDoubleExtra("level", 0.0))
        App.link.send(m)
        when (cmd) {
            "lock" -> MacWidget.note(c, "Locking…")
            "sleep" -> MacWidget.note(c, "Sleeping…")
            "ring" -> MacWidget.note(c, "Ringing…", 10_000)
            "vol_up", "vol_down", "vol_set" -> p.edit().putBoolean("vol_pending", true).apply() // the Mac's reply carries the new level
            else -> {}
        }
    }
}
