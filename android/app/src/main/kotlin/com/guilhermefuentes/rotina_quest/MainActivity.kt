package com.guilhermefuentes.rotina_quest

import android.Manifest
import android.content.pm.PackageManager
import android.provider.CalendarContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Lê as agendas já sincronizadas no celular (Google Agenda e outras) pelo
 * Calendar Provider do Android. Só pede a permissão de leitura da agenda:
 * não precisa de login nem de projeto no Google Cloud, e nada sai do aparelho.
 */
class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "readEvents" -> readEvents(result)
                else -> result.notImplemented()
            }
        }
    }

    private fun hasPermission() =
        checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED

    private fun readEvents(result: MethodChannel.Result) {
        if (hasPermission()) {
            sendEvents(result)
            return
        }
        if (pending != null) {
            result.error("busy", "Já estou pedindo a permissão.", null)
            return
        }
        pending = result
        requestPermissions(arrayOf(Manifest.permission.READ_CALENDAR), REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_CODE) return
        val result = pending ?: return
        pending = null
        if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
            sendEvents(result)
        } else {
            // false depois de uma recusa = "não perguntar de novo": só nas configurações.
            val canAsk = shouldShowRequestPermissionRationale(Manifest.permission.READ_CALENDAR)
            result.error(if (canAsk) "denied" else "blocked", "Permissão de agenda negada.", null)
        }
    }

    private fun sendEvents(result: MethodChannel.Result) {
        Thread {
            try {
                val events = queryEvents()
                runOnUiThread { result.success(events) }
            } catch (e: Exception) {
                runOnUiThread { result.error("read", e.message, null) }
            }
        }.start()
    }

    private fun queryEvents(): List<Map<String, Any?>> {
        val cols = arrayOf(
            CalendarContract.Events.TITLE,
            CalendarContract.Events.DTSTART,
            CalendarContract.Events.DTEND,
            CalendarContract.Events.DURATION,
            CalendarContract.Events.ALL_DAY,
            CalendarContract.Events.RRULE,
            CalendarContract.Events.STATUS,
            CalendarContract.Events.ORIGINAL_ID,
            CalendarContract.Events.ORIGINAL_SYNC_ID,
        )
        // Só agendas visíveis, sem eventos apagados nem os que acabaram há mais de 40 dias.
        val since = System.currentTimeMillis() - 40L * 24 * 60 * 60 * 1000
        val sel = "${CalendarContract.Events.DELETED} = 0 AND ${CalendarContract.Events.VISIBLE} = 1 AND " +
            "(${CalendarContract.Events.LAST_DATE} IS NULL OR ${CalendarContract.Events.LAST_DATE} >= ?)"
        val out = mutableListOf<Map<String, Any?>>()
        contentResolver.query(CalendarContract.Events.CONTENT_URI, cols, sel, arrayOf(since.toString()), null)?.use { c ->
            while (c.moveToNext() && out.size < 5000) {
                out.add(
                    mapOf(
                        "title" to c.getString(0),
                        "start" to (if (c.isNull(1)) null else c.getLong(1)),
                        "end" to (if (c.isNull(2)) null else c.getLong(2)),
                        "duration" to c.getString(3),
                        "allDay" to (c.getInt(4) == 1),
                        "rrule" to c.getString(5),
                        "status" to (if (c.isNull(6)) null else c.getInt(6)),
                        "exception" to (!c.isNull(7) || !c.isNull(8)),
                    )
                )
            }
        }
        return out
    }

    companion object {
        private const val CHANNEL = "rotina_quest/device_calendar"
        private const val REQUEST_CODE = 4127
    }
}
