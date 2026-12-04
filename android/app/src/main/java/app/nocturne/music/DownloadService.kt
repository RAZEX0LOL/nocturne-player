package app.nocturne.music

import android.app.*
import android.content.Context
import android.content.Intent
import android.os.IBinder
import androidx.core.content.ContextCompat
import app.nocturne.core.NavidromeClient
import kotlinx.coroutines.*

/** Время жизни загрузки принадлежит сервису; экран только добавляет задания. */
class DownloadService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var worker: Job? = null
    @Volatile private var lastStart = 0

    override fun onCreate() {
        super.onCreate()
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("downloads", "Nocturne Player", NotificationManager.IMPORTANCE_LOW))
        startForeground(42, Notification.Builder(this, "downloads").setSmallIcon(app.nocturne.music.R.drawable.ic_nocturne)
            .setContentTitle("Nocturne Player").setContentText(tr("Загрузка музыки")).setOngoing(true).build())
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStart = startId
        if (worker?.isActive != true) worker = scope.launch {
            val store = DownloadStore.get(this@DownloadService)
            val web = WebTracks.get(this@DownloadService)
            val vault = CredentialVault(this@DownloadService)
            while (isActive) {
                val started = lastStart
                val settings = Settings(this@DownloadService)
                web.run(store, settings)
                val credentials = if (vault.prefersOnDevice()) null else runCatching { vault.load() }.getOrNull()
                if (credentials != null) {
                    store.restoreOwner(credentials.account)
                    if (store.activeAccount() == credentials.account && store.jobs(credentials.account).isNotEmpty())
                        store.run(NavidromeClient(credentials), settings)
                }
                if (started != lastStart) continue
                val serverPending = credentials != null && store.activeAccount() == credentials.account && store.jobs(credentials.account).isNotEmpty()
                if (!serverPending && !web.hasJobs()) {
                    val finished = withContext(Dispatchers.Main.immediate) {
                        if (lastStart != started) false else {
                            worker = null
                            stopSelfResult(started)
                        }
                    }
                    if (finished) break
                } else delay(15_000)
            }
        }
        return START_STICKY
    }
    override fun onTimeout(startId: Int, fgsType: Int) { scope.cancel(); stopSelf() }
    override fun onDestroy() { scope.cancel(); super.onDestroy() }
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        fun resume(context: Context) {
            runCatching { ContextCompat.startForegroundService(context, Intent(context, DownloadService::class.java)) }
        }
    }
}
