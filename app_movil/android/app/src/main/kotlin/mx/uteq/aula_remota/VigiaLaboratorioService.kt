package mx.uteq.aula_remota

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Espera a que el laboratorio esté de verdad disponible y avisa.
 *
 * Es un servicio en primer plano porque el usuario acaba de pedir el
 * encendido y está esperando: Android lo considera la forma correcta de una
 * tarea así, mantiene vivo el proceso con la pantalla apagada y muestra una
 * notificación persistente (se ve que la app está trabajando).
 *
 * Hace él mismo las consultas, sin pasar por Dart: así sigue funcionando
 * aunque el usuario cierre la app deslizándola, que destruye el motor de
 * Flutter. Recibe por el Intent la dirección, el token y la lista de
 * servicios que Dart declara necesarios; el token solo vive en memoria.
 *
 * Termina siempre por uno de estos caminos, y en todos deja la notificación
 * persistente quitada: listo, plazo agotado, sesión caducada, cancelación del
 * usuario o cancelación desde la app (Apagar, cerrar sesión).
 */
class VigiaLaboratorioService : Service() {

    companion object {
        const val ACCION_VIGILAR = "mx.uteq.aula_remota.VIGILAR"
        const val ACCION_CANCELAR = "mx.uteq.aula_remota.CANCELAR"
        const val EXTRA_URL = "url"
        const val EXTRA_TOKEN = "token"
        const val EXTRA_CLAVES = "claves"
        const val EXTRA_PLAZO_SEG = "plazo_seg"
        const val EXTRA_INTERVALO_SEG = "intervalo_seg"

        private const val CANAL_PROGRESO = "encendido_progreso"
        private const val CANAL_AVISOS = "encendido_avisos"
        private const val ID_PROGRESO = 7701
        private const val ID_FINAL = 7702

        /** Quita el aviso final que haya quedado de una vigilancia anterior. */
        fun limpiarAvisoFinal(contexto: Context) {
            (contexto.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .cancel(ID_FINAL)
        }
    }

    private enum class Resultado { LISTO, NO_AUN, SESION_CADUCADA }

    @Volatile private var hilo: Thread? = null
    private var bloqueo: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action != ACCION_VIGILAR) {
            // CANCELAR, o un reinicio sin datos: no hay nada que vigilar.
            detener()
            return START_NOT_STICKY
        }
        val url = intent.getStringExtra(EXTRA_URL)
        val token = intent.getStringExtra(EXTRA_TOKEN)
        val claves = intent.getStringArrayExtra(EXTRA_CLAVES)
        val plazoMs = intent.getIntExtra(EXTRA_PLAZO_SEG, 600) * 1000L
        val intervaloMs = intent.getIntExtra(EXTRA_INTERVALO_SEG, 15) * 1000L
        crearCanales()
        // Quien llamó con startForegroundService() tiene cinco segundos para
        // que esto ocurra; por eso va antes que cualquier otra comprobación.
        iniciarEnPrimerPlano(plazoMs)
        if (url == null || token == null || claves == null || claves.isEmpty()) {
            detener()
            return START_NOT_STICKY
        }

        limpiarAvisoFinal(this)
        hilo?.interrupt()
        liberarBloqueo()
        // Con la pantalla apagada la CPU se duerme y un sleep() se estira sin
        // límite. El bloqueo se pide con caducidad: aunque algo fallara, no
        // puede quedar encendido más allá del plazo.
        bloqueo = (getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "aula_remota:vigia")
            .apply { acquire(plazoMs + 30_000L) }

        val nuevo = Thread { vigilar(url, token, claves.toSet(), plazoMs, intervaloMs) }
        hilo = nuevo
        nuevo.start()
        return START_NOT_STICKY
    }

    private fun vigilar(
        url: String, token: String, claves: Set<String>, plazoMs: Long, intervaloMs: Long,
    ) {
        val yo = Thread.currentThread()
        val limite = System.nanoTime() + plazoMs * 1_000_000L
        try {
            while (System.nanoTime() < limite) {
                when (comprobar(url, token, claves)) {
                    Resultado.LISTO -> return terminar(
                        yo, "El laboratorio ya está disponible",
                        "Ya puedes entrar a tus escritorios.",
                    )
                    Resultado.SESION_CADUCADA -> return terminar(
                        yo, "No pude seguir comprobando",
                        "Tu sesión caducó. Abre la app e inicia sesión de nuevo.",
                    )
                    Resultado.NO_AUN -> Unit
                }
                Thread.sleep(intervaloMs)
            }
            terminar(
                yo, "El laboratorio está tardando más de lo normal",
                "Pasaron ${plazoMs / 60_000} minutos y todavía no está listo. " +
                    "Abre la app para ver qué servicio falta.",
            )
        } catch (_: InterruptedException) {
            // Cancelación o vigilancia nueva: quien interrumpe se encarga de todo.
        }
    }

    /**
     * "Disponible" es una respuesta 200 de /api/v1/estado (la API vive, el
     * token vale) Y que cada servicio que Dart declara necesario esté en "ok"
     * Y que ningún servicio de la lista esté en otro estado. Un 200 solo
     * demuestra que Python arrancó; los contenedores y los escritorios
     * arrancan después.
     */
    private fun comprobar(url: String, token: String, claves: Set<String>): Resultado {
        var conexion: HttpURLConnection? = null
        return try {
            conexion = (URL(url).openConnection() as HttpURLConnection).apply {
                connectTimeout = 8_000
                readTimeout = 8_000
                setRequestProperty("Authorization", "Bearer $token")
                setRequestProperty("Accept", "application/json")
            }
            when (conexion.responseCode) {
                200 -> {
                    val cuerpo = conexion.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
                    val servicios = JSONObject(cuerpo).getJSONArray("servicios")
                    val estados = HashMap<String, String>()
                    var todosOk = servicios.length() > 0
                    for (i in 0 until servicios.length()) {
                        val s = servicios.getJSONObject(i)
                        val estado = s.optString("estado")
                        estados[s.optString("clave")] = estado
                        if (estado != "ok") todosOk = false
                    }
                    if (todosOk && claves.all { estados[it] == "ok" }) Resultado.LISTO
                    else Resultado.NO_AUN
                }
                401 -> Resultado.SESION_CADUCADA
                else -> Resultado.NO_AUN
            }
        } catch (e: InterruptedException) {
            throw e
        } catch (_: Exception) {
            // Sin red, DNS, TLS, JSON roto, EC2 todavía arrancando: aún no.
            Resultado.NO_AUN
        } finally {
            conexion?.disconnect()
        }
    }

    private fun terminar(yo: Thread, titulo: String, texto: String) {
        // Si entre tanto llegó una cancelación o una vigilancia nueva, este
        // hilo ya no manda y no debe avisar de nada.
        if (hilo !== yo) return
        val aviso = NotificationCompat.Builder(this, CANAL_AVISOS)
            .setSmallIcon(R.drawable.ic_notificacion)
            .setContentTitle(titulo)
            .setContentText(texto)
            .setStyle(NotificationCompat.BigTextStyle().bigText(texto))
            .setContentIntent(abrirApp())
            .setAutoCancel(true)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .build()
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
            .notify(ID_FINAL, aviso)
        detener()
    }

    private fun abrirApp(): PendingIntent = PendingIntent.getActivity(
        this, 0,
        packageManager.getLaunchIntentForPackage(packageName),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun detener() {
        hilo?.interrupt()
        hilo = null
        liberarBloqueo()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun liberarBloqueo() {
        try {
            bloqueo?.takeIf { it.isHeld }?.release()
        } catch (_: RuntimeException) {
        }
        bloqueo = null
    }

    override fun onDestroy() {
        hilo?.interrupt()
        hilo = null
        liberarBloqueo()
        super.onDestroy()
    }

    private fun iniciarEnPrimerPlano(plazoMs: Long) {
        val cancelar = PendingIntent.getService(
            this, 1,
            Intent(this, VigiaLaboratorioService::class.java).setAction(ACCION_CANCELAR),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notificacion: Notification = NotificationCompat.Builder(this, CANAL_PROGRESO)
            .setSmallIcon(R.drawable.ic_notificacion)
            .setContentTitle("Encendiendo el laboratorio…")
            .setContentText("Te aviso cuando esté listo. Suele tardar entre uno y dos minutos.")
            .setStyle(
                NotificationCompat.BigTextStyle().bigText(
                    "Te aviso cuando esté listo. Suele tardar entre uno y dos minutos; " +
                        "si pasan ${plazoMs / 60_000} sin que lo esté, te lo digo también.",
                ),
            )
            .setProgress(0, 0, true)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(abrirApp())
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .addAction(0, "Dejar de avisar", cancelar)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ID_PROGRESO, notificacion, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID_PROGRESO, notificacion)
        }
    }

    private fun crearCanales() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val gestor = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        gestor.createNotificationChannel(
            NotificationChannel(
                CANAL_PROGRESO, "Encendido del laboratorio", NotificationManager.IMPORTANCE_LOW,
            ).apply { description = "Se muestra mientras el laboratorio arranca." },
        )
        gestor.createNotificationChannel(
            NotificationChannel(
                CANAL_AVISOS, "Avisos del laboratorio", NotificationManager.IMPORTANCE_DEFAULT,
            ).apply { description = "Te dice cuándo el laboratorio ya está disponible." },
        )
    }
}
