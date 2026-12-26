package com.example.kalender

import android.content.Context
import android.content.Intent
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray

/**
 * Was als nächstes ansteht: Termine und eingeplante To-dos in einer Reihe.
 *
 * Darf seit Android 16 auch auf den Sperrbildschirm (auf dem Pixel in den
 * Streifen links daneben) — dafür steht `keyguard` in
 * `anstehend_widget_info.xml`. Gefüttert wird es von `SperrUebersicht`,
 * die dieselben Zeilen schon für die Meldung rechnet.
 */
class AnstehendWidget : GlanceAppWidget() {

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        // Lesen darf nicht werfen: fliegt hier etwas, kommt es nie zu
        // provideContent, und auf dem Sperrbildschirm steht fuer immer
        // "Wird geladen...". Auf einem Geraet, das seit dem Einschalten
        // noch nicht entsperrt war, sind die Daten der App gar nicht
        // lesbar - dann eben eine leere Liste.
        val zeilen = try {
            val prefs = HomeWidgetPlugin.getData(context)
            lies(prefs.getString("anstehend_json", "[]") ?: "[]")
        } catch (e: Exception) {
            emptyList()
        }

        provideContent {
            AnstehendInhalt(context, zeilen)
        }
    }

    private fun lies(json: String): List<AnstehendZeile> {
        val out = mutableListOf<AnstehendZeile>()
        return try {
            val arr = JSONArray(json)
            for (i in 0 until arr.length()) {
                val z = arr.getJSONObject(i)
                out.add(
                    AnstehendZeile(
                        zeit = z.optString("zeit", ""),
                        titel = z.optString("titel", ""),
                        istTodo = z.optBoolean("istTodo", false),
                    )
                )
            }
            out
        } catch (e: Exception) {
            out
        }
    }
}

data class AnstehendZeile(val zeit: String, val titel: String, val istTodo: Boolean)

@Composable
fun AnstehendInhalt(context: Context, zeilen: List<AnstehendZeile>) {
    val auf = Intent(context, MainActivity::class.java).apply {
        putExtra("from_widget", true)
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
    }
    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(Color(0xFF1E1E2E))
            .padding(12.dp)
            .clickable(actionStartActivity(auf))
    ) {
        Text(
            text = "Was ansteht",
            style = TextStyle(
                color = ColorProvider(Color.White),
                fontSize = 13.sp,
                fontWeight = FontWeight.Bold,
            ),
        )
        Spacer(modifier = GlanceModifier.height(6.dp))
        if (zeilen.isEmpty()) {
            Text(
                text = "Nichts in den nächsten 24 Stunden",
                style = TextStyle(
                    color = ColorProvider(Color(0xFF888888)),
                    fontSize = 12.sp,
                ),
            )
        } else {
            zeilen.take(5).forEach { z ->
                Row(
                    modifier = GlanceModifier.fillMaxWidth().padding(vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = z.zeit,
                        style = TextStyle(
                            color = ColorProvider(
                                if (z.istTodo) Color(0xFF7C6AF7) else Color(0xFF69F0AE)
                            ),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                        ),
                        maxLines = 1,
                        modifier = GlanceModifier.width(78.dp),
                    )
                    Text(
                        text = z.titel,
                        style = TextStyle(
                            color = ColorProvider(Color.White),
                            fontSize = 13.sp,
                        ),
                        maxLines = 1,
                    )
                }
            }
            if (zeilen.size > 5) {
                Text(
                    text = "+ ${zeilen.size - 5} weitere",
                    style = TextStyle(
                        color = ColorProvider(Color(0xFF888888)),
                        fontSize = 11.sp,
                    ),
                )
            }
        }
    }
}

class AnstehendWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = AnstehendWidget()
}
