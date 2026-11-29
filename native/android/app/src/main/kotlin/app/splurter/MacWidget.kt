package app.splurter

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.RemoteViews
import android.widget.Toast
import org.json.JSONObject

/**
 * Home-screen widget for the paired Mac: its name, battery and whether it's reachable, plus buttons that lock it, put it to sleep,
 * change its volume, make it ring and press its media keys. The Mac sends "mac_status" every ~30 s; buttons send "mac_cmd".
 * Buttons go through [MacWidgetActions], which isn't exported, so another app can't press them.
 */
class MacWidget : AppWidgetProvider() {
    override fun onUpdate(c: Context, m: AppWidgetManager, ids: IntArray) = ids.forEach { update(c, m, it) }
    override fun onAppWidgetOptionsChanged(c: Context, m: AppWidgetManager, id: Int, o: Bundle) = update(c, m, id)

    companion object {
        private const val ACTION = "app.splurter.MAC_CMD"
        private fun prefs(c: Context) = c.getSharedPreferences("mac_widget", Context.MODE_PRIVATE)

        fun save(c: Context, m: JSONObject) {
            prefs(c).edit().putString("name", m.optString("name")).putInt("battery", m.optInt("battery", -1)).putBoolean("charging", m.optBoolean("charging"))
                .putBoolean("remote", m.optBoolean("remote", true)).apply()
            refresh(c)
        }

        fun refresh(c: Context) {
            val m = AppWidgetManager.getInstance(c)
            m.getAppWidgetIds(ComponentName(c, MacWidget::class.java)).forEach { update(c, m, it) }
        }

        private fun update(c: Context, m: AppWidgetManager, id: Int) {
            val o = m.getAppWidgetOptions(id)
            val wide = o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH) >= 250 && o.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT) >= 110
            val v = RemoteViews(c.packageName, if (wide) R.layout.widget_mac else R.layout.widget_mac_small)
            val p = prefs(c); val up = App.link.connected
            v.setTextViewText(R.id.w_name, p.getString("name", null)?.takeIf { it.isNotEmpty() } ?: "Your Mac")
            val bat = p.getInt("battery", -1)
            v.setTextViewText(R.id.w_status, when {
                !App.link.paired -> "Not paired. Open Splurter."
                !up -> "Not reachable"
                !p.getBoolean("remote", true) -> "Controls are off on the Mac"
                bat >= 0 -> "Connected · $bat%" + if (p.getBoolean("charging", false)) " · Charging" else ""
                else -> "Connected"
            })
            fun btn(view: Int, cmd: String) = v.setOnClickPendingIntent(view, PendingIntent.getBroadcast(c, cmd.hashCode(),
                Intent(c, MacWidgetActions::class.java).setAction(ACTION).putExtra("cmd", cmd), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            btn(R.id.w_lock, "lock"); btn(R.id.w_ring, "ring")
            if (wide) { btn(R.id.w_sleep, "sleep"); btn(R.id.w_vdown, "vol_down"); btn(R.id.w_vup, "vol_up")
                btn(R.id.w_prev, "prev"); btn(R.id.w_play, "play_pause"); btn(R.id.w_next, "next") }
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
        App.link.send(JSONObject().put("t", "mac_cmd").put("cmd", cmd))
    }
}
