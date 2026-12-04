package com.example.frenos_cerna

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build

class NotificacionesPush(private val contexto: Context) {
    private val gestor = contexto.getSystemService(NotificationManager::class.java)
    private val canal = "precios_proveedor"

    fun crearCanal() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            gestor.createNotificationChannel(NotificationChannel(canal,
                "Precios de proveedores", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Avisos de aumentos de precio de productos del proveedor"
            })
        }
    }

    fun mostrar(id: String, texto: String) {
        if (texto.isBlank()) return
        if (Build.VERSION.SDK_INT >= 33 && contexto.checkSelfPermission(
                Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val abrir = Intent(contexto, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pendiente = PendingIntent.getActivity(contexto, 0, abrir,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val aviso = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            Notification.Builder(contexto, canal) else Notification.Builder(contexto)
        gestor.notify("notificacion_$id", 0, aviso
            .setSmallIcon(R.drawable.ic_notificacion)
            .setContentTitle("Precio de proveedor")
            .setContentText(texto)
            .setStyle(Notification.BigTextStyle().bigText(texto))
            .setContentIntent(pendiente).setAutoCancel(true).build())
    }
}
