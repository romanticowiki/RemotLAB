package mx.uteq.aula_remota

import android.Manifest
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity y no FlutterActivity: el BiometricPrompt de Android
// es un DialogFragment y necesita un FragmentManager. Con FlutterActivity a
// secas, local_auth lanza "no_fragment_activity" y el desbloqueo nunca aparece.
class MainActivity : FlutterFragmentActivity() {

    private var permisoPendiente: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mx.uteq.aula_remota/vigilancia")
            .setMethodCallHandler(::alLlamar)
    }

    private fun alLlamar(llamada: MethodCall, resultado: MethodChannel.Result) {
        when (llamada.method) {
            "permiso" -> pedirPermiso(resultado)
            "vigilar" -> {
                val intent = Intent(this, VigiaLaboratorioService::class.java)
                    .setAction(VigiaLaboratorioService.ACCION_VIGILAR)
                    .putExtra(VigiaLaboratorioService.EXTRA_URL, llamada.argument<String>("url"))
                    .putExtra(VigiaLaboratorioService.EXTRA_TOKEN, llamada.argument<String>("token"))
                    .putExtra(
                        VigiaLaboratorioService.EXTRA_CLAVES,
                        (llamada.argument<List<String>>("claves") ?: emptyList()).toTypedArray(),
                    )
                    .putExtra(VigiaLaboratorioService.EXTRA_PLAZO_SEG, llamada.argument<Int>("plazo_seg") ?: 600)
                    .putExtra(
                        VigiaLaboratorioService.EXTRA_INTERVALO_SEG,
                        llamada.argument<Int>("intervalo_seg") ?: 15,
                    )
                try {
                    startForegroundService(intent)
                    resultado.success(true)
                } catch (e: RuntimeException) {
                    // Android puede negar el arranque (restricciones de segundo plano).
                    resultado.success(false)
                }
            }
            "cancelar" -> {
                stopService(Intent(this, VigiaLaboratorioService::class.java))
                VigiaLaboratorioService.limpiarAvisoFinal(this)
                resultado.success(null)
            }
            else -> resultado.notImplemented()
        }
    }

    private fun avisosActivados(): Boolean =
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).areNotificationsEnabled()

    // Android 13+ lo pide en tiempo de ejecución; antes no existe el permiso.
    private fun pedirPermiso(resultado: MethodChannel.Result) {
        val concedido = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        if (concedido) {
            resultado.success(avisosActivados())
            return
        }
        if (permisoPendiente != null) {
            resultado.success(false)
            return
        }
        permisoPendiente = resultado
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7701)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != 7701) return
        val pendiente = permisoPendiente
        permisoPendiente = null
        pendiente?.success(
            grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED && avisosActivados(),
        )
    }
}
