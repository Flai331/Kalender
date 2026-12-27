package com.example.kalender

import android.content.Context
import android.content.Intent
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.appWidgetBackground
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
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
                        fahrt = z.optString("fahrt", ""),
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

data class AnstehendZeile(
    val zeit: String,
    val titel: String,
    /** "losfahren 17:31" - leer, wenn keine Fahrzeit dranhaengt. */
    val fahrt: String,
    val istTodo: Boolean,
)

@Composable
fun AnstehendInhalt(context: Context, zeilen: List<AnstehendZeile>) {
    val auf = Intent(context, MainActivity::class.java).apply {
        putExtra("from_widget", true)
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
    }
    // GlanceTheme nimmt ab Android 12 die Farben des Hintergrundbildes:
    // auf dem Sperrbildschirm sieht das Widget damit aus, als gehoerte es
    // dorthin, statt als dunkler Kasten aufzufallen.
    GlanceTheme {
        Column(
            modifier = GlanceModifier
                .fillMaxSize()
                .appWidgetBackground()
                .background(GlanceTheme.colors.widgetBackground)
                .cornerRadius(24.dp)
                .padding(horizontal = 14.dp, vertical = 12.dp)
                .clickable(actionStartActivity(auf))
        ) {
            Kopf()
            Spacer(modifier = GlanceModifier.height(8.dp))
            if (zeilen.isEmpty()) {
                Text(
                    text = "Nichts mehr vor",
                    style = TextStyle(
                        color = GlanceTheme.colors.onSurfaceVariant,
                        fontSize = 13.sp,
                    ),
                )
            } else {
                zeilen.take(5).forEachIndexed { i, z ->
                    if (i > 0) Spacer(modifier = GlanceModifier.height(7.dp))
                    Zeile(z, hervor = i == 0)
                }
                if (zeilen.size > 5) {
                    Spacer(modifier = GlanceModifier.height(6.dp))
                    Text(
                        text = "+ ${zeilen.size - 5} weitere",
                        style = TextStyle(
                            color = GlanceTheme.colors.onSurfaceVariant,
                            fontSize = 11.sp,
                        ),
                    )
                }
            }
        }
    }
}

/** Die Zeile ganz oben - klein und ruhig, der Inhalt soll auffallen. */
@Composable
private fun Kopf() {
    Text(
        text = "WAS ANSTEHT",
        style = TextStyle(
            color = GlanceTheme.colors.onSurfaceVariant,
            fontSize = 10.sp,
            fontWeight = FontWeight.Medium,
        ),
    )
}

/**
 * Ein Eintrag: Balken, Uhrzeit, Titel - und darunter, wenn es eine gibt,
 * die Fahrzeit.
 *
 * Der Balken statt gefaerbter Schrift - die Uhrzeit bleibt so auch auf
 * einem hellen Hintergrundbild lesbar, und das Auge findet die Spalte.
 */
@Composable
private fun Zeile(z: AnstehendZeile, hervor: Boolean) {
    Row(
        modifier = GlanceModifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = GlanceModifier
                .width(3.dp)
                .height(
                    if (z.fahrt.isNotEmpty()) 30.dp
                    else if (hervor) 22.dp else 18.dp
                )
                .cornerRadius(2.dp)
                .background(
                    if (z.istTodo) GlanceTheme.colors.primary
                    else GlanceTheme.colors.secondary
                )
        ) {}
        Spacer(modifier = GlanceModifier.width(9.dp))
        Text(
            text = z.zeit,
            style = TextStyle(
                color = GlanceTheme.colors.onSurfaceVariant,
                fontSize = 11.sp,
                fontWeight = if (hervor) FontWeight.Bold else FontWeight.Medium,
            ),
            maxLines = 1,
            modifier = GlanceModifier.width(74.dp),
        )
        Column {
            Text(
                text = z.titel,
                style = TextStyle(
                    color = GlanceTheme.colors.onSurface,
                    fontSize = if (hervor) 14.sp else 13.sp,
                    fontWeight = if (hervor) FontWeight.Medium else FontWeight.Normal,
                ),
                maxLines = 1,
            )
            if (z.fahrt.isNotEmpty()) {
                Text(
                    text = z.fahrt,
                    style = TextStyle(
                        color = GlanceTheme.colors.onSurfaceVariant,
                        fontSize = 10.sp,
                    ),
                    maxLines = 1,
                )
            }
        }
    }
}

class AnstehendWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = AnstehendWidget()
}
