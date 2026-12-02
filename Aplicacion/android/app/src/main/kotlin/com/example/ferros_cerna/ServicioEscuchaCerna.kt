package com.example.frenos_cerna

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.ResultReceiver

// Mantiene el acceso al micrófono mientras Flutter procesa el audio.
class ServicioEscuchaCerna : Service() {
    private var bloqueoCpu: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    @Suppress("DEPRECATION")
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val respuesta = intent?.getParcelableExtra<ResultReceiver>("respuesta")
        try {
            // La notificación permite volver a la app para pausar la escucha.
            val canal = "escucha_cerna"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(canal, "Escucha de Cerna", NotificationManager.IMPORTANCE_LOW)
                )
            }
            val abrir = PendingIntent.getActivity(
                this, 0,
                Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
            val aviso = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, canal)
            } else {
                Notification.Builder(this)
            }
            val notificacion = aviso
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentTitle("Cerna escucha la frase de activación")
                .setContentText("Abre Frenos Cerna para pausar la escucha.")
                .setContentIntent(abrir)
                .setOngoing(true)
                .build()

            // Promueve el servicio antes de que Flutter inicie la captura.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(410, notificacion, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(410, notificacion)
            }
            // Mantiene el reconocimiento local cuando la pantalla se apaga.
            if (bloqueoCpu == null) {
                bloqueoCpu = getSystemService(PowerManager::class.java)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "FrenosCerna:Escucha")
                    .apply { acquire() }
            }
            respuesta?.send(1, null)
        } catch (_: RuntimeException) {
            respuesta?.send(0, null)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        bloqueoCpu?.release()
        bloqueoCpu = null
        super.onDestroy()
    }
}
