package com.example.kalender

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.provider.CalendarContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private val CHANNEL = "com.example.kalender/widget"
    private val UPDATE_CHANNEL = "com.example.kalender/updater"
    private val EINLADUNG_CHANNEL = "com.example.kalender/einladung"

    /** Was eine andere App geschickt hat und Dart noch nicht hat. */
    private var offeneEinladung: HashMap<String, Any?>? = null
    private var einladungKanal: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "updateWidgetData" -> {
                        val todayTodos = call.argument<String>("today_todos") ?: "[]"
                        val activeTask = call.argument<String>("active_task") ?: ""
                        val activeTimer = call.argument<String>("active_timer") ?: ""

                        val prefs: SharedPreferences = getSharedPreferences(
                            "kalender_widget_data", Context.MODE_PRIVATE
                        )
                        prefs.edit()
                            .putString("today_todos", todayTodos)
                            .putString("active_task", activeTask)
                            .putString("active_timer", activeTimer)
                            .apply()

                        // Widget neu zeichnen
                        val manager = AppWidgetManager.getInstance(this)
                        val ids = manager.getAppWidgetIds(
                            ComponentName(this, KalenderWidget::class.java)
                        )
                        for (id in ids) {
                            KalenderWidget.updateWidget(this, manager, id)
                        }

                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        // "Zum Kalender hinzufuegen" aus einer anderen App.
        //
        // Beim kalten Start laeuft das hier, bevor Dart seinen Empfaenger
        // gesetzt hat - darum wird die Einladung zusaetzlich gemerkt und
        // Dart holt sie sich mit "offene" ab. Geliefert wird sie trotzdem
        // sofort: ist die App schon offen, soll das Formular ohne Umweg
        // aufgehen.
        einladungKanal =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, EINLADUNG_CHANNEL)
        einladungKanal!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "offene" -> {
                    result.success(offeneEinladung)
                    offeneEinladung = null
                }
                else -> result.notImplemented()
            }
        }
        nimmEinladung(intent)

        // Selbst-Update: nur was native sein muss (installierte Version,
        // Prüfung der geladenen Datei, Installer-Aufruf). Der Download läuft
        // in Dart.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "versionCode" -> result.success(Updater.versionCode(this))
                        "versionName" -> result.success(Updater.versionName(this))
                        "canInstall" -> result.success(Updater.canInstall(this))
                        "openInstallSettings" -> {
                            Updater.openInstallSettings(this)
                            result.success(true)
                        }
                        "verifyApk" -> {
                            val path = call.argument<String>("path")
                            if (path == null) {
                                result.error("ARG", "path fehlt", null)
                            } else {
                                result.success(Updater.verifyApk(this, path))
                            }
                        }
                        "install" -> {
                            val path = call.argument<String>("path")
                            if (path == null) {
                                result.error("ARG", "path fehlt", null)
                            } else {
                                result.success(Updater.install(this, path))
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    // Die Meldung ist für den Nutzer gedacht (siehe verifyApk).
                    result.error("UPDATER", e.message ?: "Unbekannter Fehler", null)
                }
            }
    }

    /** Die App lief schon: dann kommt die Einladung hier an. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        nimmEinladung(intent)
    }

    private fun nimmEinladung(intent: Intent?) {
        val daten = lies(intent) ?: return
        offeneEinladung = daten
        val kanal = einladungKanal ?: return
        kanal.invokeMethod("termin", daten, object : MethodChannel.Result {
            // Erst wenn Dart sie wirklich hat, ist sie nicht mehr offen.
            override fun success(result: Any?) {
                offeneEinladung = null
            }

            override fun error(code: String, msg: String?, details: Any?) {}

            override fun notImplemented() {}
        })
    }

    /**
     * Was in der Absicht steht: ein vorgeschlagener Termin oder ein ICS-Text.
     *
     * Null heisst "geht mich nichts an" - der gewoehnliche Start der App,
     * ein kalender://-Link, irgendetwas anderes.
     */
    private fun lies(intent: Intent?): HashMap<String, Any?>? {
        if (intent == null) return null
        val daten = HashMap<String, Any?>()
        when (intent.action) {
            Intent.ACTION_INSERT, Intent.ACTION_INSERT_OR_EDIT -> {
                daten["titel"] = intent.getStringExtra(CalendarContract.Events.TITLE)
                    ?: intent.getStringExtra("title")
                daten["ort"] =
                    intent.getStringExtra(CalendarContract.Events.EVENT_LOCATION)
                        ?: intent.getStringExtra("eventLocation")
                daten["beschreibung"] =
                    intent.getStringExtra(CalendarContract.Events.DESCRIPTION)
                        ?: intent.getStringExtra("description")
                val von = intent.getLongExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, 0L)
                val bis = intent.getLongExtra(CalendarContract.EXTRA_EVENT_END_TIME, 0L)
                if (von > 0L) daten["von"] = von
                if (bis > 0L) daten["bis"] = bis
                daten["ganztag"] =
                    intent.getBooleanExtra(CalendarContract.EXTRA_EVENT_ALL_DAY, false)
                return daten
            }
            Intent.ACTION_VIEW, Intent.ACTION_SEND -> {
                if (intent.type?.startsWith("text/calendar") != true) return null
                val text = icsText(intent) ?: return null
                daten["ics"] = text
                return daten
            }
            else -> return null
        }
    }

    /** Den Text einer .ics-Datei holen - als Anhang oder als Datei-Verweis. */
    private fun icsText(intent: Intent): String? {
        return try {
            // Die neuere Fassung mit Klasse gibt es erst ab Android 13 -
            // die alte laeuft ueberall, und ihre Warnung ist uns lieber
            // als ein NoSuchMethodError auf dem Samsung.
            @Suppress("DEPRECATION")
            val uri = intent.data
                ?: intent.getParcelableExtra<android.net.Uri>(Intent.EXTRA_STREAM)
                ?: return null
            contentResolver.openInputStream(uri)?.use { strom ->
                strom.readBytes().toString(Charsets.UTF_8)
            }
        } catch (e: Exception) {
            null
        }
    }
}
