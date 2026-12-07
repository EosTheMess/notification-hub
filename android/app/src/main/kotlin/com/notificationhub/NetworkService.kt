// WebSocket Network Service for local device communication
// This file should be placed in: android/app/src/main/kotlin/com/notificationhub/NetworkService.kt

package com.notificationhub

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import okhttp3.*
import org.json.JSONObject
import java.util.concurrent.TimeUnit

class NetworkService : Service() {
    companion object {
        const val CHANNEL = "com.notificationhub/network_service"
        const val NOTIFICATION_ID = 1001
        const val ACTION_START = "com.notificationhub.START_NETWORK_SERVICE"
        const val ACTION_STOP = "com.notificationhub.STOP_NETWORK_SERVICE"
        const val EXTRA_PORT = "port"
        const val EXTRA_HOST = "host"
    }

    private var webSocket: WebSocket? = null
    private var client: OkHttpClient? = null
    private var isRunning = false
    private var serverPort = 8765
    private var bindHost = "0.0.0.0"

    override fun onCreate() {
        super.onCreate()
        Log.d("NetworkService", "NetworkService created")
        createNotificationChannel()
        initializeClient()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        if (ACTION_START == action) {
            serverPort = intent.getIntExtra(EXTRA_PORT, 8765)
            bindHost = intent.getStringExtra(EXTRA_HOST) ?: "0.0.0.0"
            if (!isRunning) {
                isRunning = true
                startForegroundService()
                startServer()
            }
        } else if (ACTION_STOP == action) {
            stopService()
        }
        return START_STICKY
    }

    private fun startForegroundService() {
        val notification = buildNotification("Running", "Listening on port $serverPort")
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIFICATION_ID, notification, 16) // FOREGROUND_SERVICE_TYPE_DATA_SYNC
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(title: String, content: String): Notification {
        return NotificationCompat.Builder(this, CHANNEL)
            .setContentTitle(title)
            .setContentText(content)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setOngoing(true)
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL,
                "Network Service",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Background WebSocket server for device pairing and notification sync"
                setShowBadge(false)
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
        }
    }

    private fun initializeClient() {
        client = OkHttpClient.Builder()
            .pingInterval(30, TimeUnit.SECONDS)
            .build()
    }

    private fun startServer() {
        // The actual WebSocket server runs in Dart (NetworkService class in network_service.dart)
        // This Android service just keeps the process alive and shows the foreground notification
        Log.d("NetworkService", "Android foreground service started, Dart server handles WebSocket")
    }

    private fun stopService() {
        isRunning = false
        webSocket?.close(1000, "Service stopped")
        client?.dispatcher?.executorService?.shutdown()
        stopForeground(true)
        stopSelf()
        Log.d("NetworkService", "NetworkService stopped")
    }

    override fun onBind(intent: Intent?): IBinder? {
        return null
    }

    override fun onDestroy() {
        super.onDestroy()
        stopService()
    }
}