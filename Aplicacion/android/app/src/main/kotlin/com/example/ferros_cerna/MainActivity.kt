package com.example.frenos_cerna

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ResultReceiver
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val principal = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val push = NotificacionesPush(this)
        push.crearCanal()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "frenos_cerna/push")
            .setMethodCallHandler { llamada, resultado ->
                when (llamada.method) {
                    "crearCanal" -> { push.crearCanal(); resultado.success(null) }
                    "mostrar" -> {
                        push.mostrar(llamada.argument<String>("id") ?: "precio",
                            llamada.argument<String>("texto") ?: "")
                        resultado.success(null)
                    }
                    else -> resultado.notImplemented()
                }
            }
        // Expone el servicio de micrófono al asistente Flutter.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "frenos_cerna/escucha")
            .setMethodCallHandler { llamada, resultado ->
                val servicio = Intent(this, ServicioEscuchaCerna::class.java)
                when (llamada.method) {
                    "iniciar" -> {
                        servicio.putExtra("respuesta", object : ResultReceiver(principal) {
                            override fun onReceiveResult(codigo: Int, datos: Bundle?) {
                                resultado.success(codigo == 1)
                            }
                        })
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(servicio)
                            } else {
                                startService(servicio)
                            }
                        } catch (_: RuntimeException) {
                            resultado.success(false)
                        }
                    }
                    "detener" -> {
                        stopService(servicio)
                        resultado.success(null)
                    }
                    else -> resultado.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        stopService(Intent(this, ServicioEscuchaCerna::class.java))
        super.onDestroy()
    }
}
