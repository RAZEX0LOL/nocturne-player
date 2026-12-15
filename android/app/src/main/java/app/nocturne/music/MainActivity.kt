package app.nocturne.music

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.activity.enableEdgeToEdge
import androidx.activity.SystemBarStyle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.activity.viewModels

class MainActivity : ComponentActivity() {
    /** Тот же экземпляр, что получает интерфейс через viewModel(): он живёт вместе с экраном. */
    private val vm: MusicViewModel by viewModels()

    private var handledShare = false
    private val requestNotifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}

    /** Вернулись в приложение — может, за это время слушали на компьютере. */
    override fun onResume() {
        super.onResume()
        vm.checkRemoteQueue()
        vm.checkPinnedPlaylists()
        vm.checkForAppUpdate()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handledShare = savedInstanceState?.getBoolean("handled-audio-share") == true
        if (!handledShare && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) receiveShare(intent)
        connectFromIntentIfDebug(intent)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
        )
        setContent {
            val vm: MusicViewModel = viewModel()
            // Акцент оформления выбирают в настройках, поэтому тема читает его из состояния.
            val coverHue = rememberCoverHue(vm.playback.current?.coverArt, vm.client, vm.coverFiles, vm.settings.accent == AccentTheme.cover)
            NocturneTheme(vm.settings.accent, vm.settings.theme, coverHue, vm.settings.corners, vm.settings.customAccent,
                vm.settings.surfacePalette, vm.settings.highContrast) {
                CompositionLocalProvider(LocalCoverFiles provides vm.coverFiles) {
                    RecapSeasonProvider(vm) {
                        NocturneApp(vm) { cancelled ->
                            vm.sharedAudioLink = null
                            handledShare = true
                            if (cancelled) moveTaskToBack(true)
                        }
                    }
                }
            }
            val playing = vm.playback.playing
            androidx.compose.runtime.LaunchedEffect(playing) { if (playing) requestNotificationsIfNeeded() }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receiveShare(intent)
        connectFromIntentIfDebug(intent)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean("handled-audio-share", handledShare)
        super.onSaveInstanceState(outState)
    }

    private fun receiveShare(intent: Intent) {
        if (intent.action != Intent.ACTION_SEND || intent.type != "text/plain") return
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty()
        val link = text.lineSequence().mapNotNull { app.nocturne.core.DirectAudioLink.parse(it) }.firstOrNull()
        handledShare = false
        vm.sharedAudioLink = link?.url
        if (link == null) {
            handledShare = true
            vm.error = tr("Введи прямую ссылку на аудиофайл (http или https).")
        }
    }

    /**
     * Отладочный вход без набора на клавиатуре: adb ... -e server ... -e user ... -e password ...
     * Только для отладочной сборки — в релизе этого пути нет.
     */
    private fun connectFromIntentIfDebug(intent: Intent) {
        if (!BuildConfig.DEBUG) return
        val server = intent.getStringExtra("server") ?: return
        val user = intent.getStringExtra("user") ?: return
        val password = intent.getStringExtra("password") ?: return
        if (vm.client == null) vm.connect(server, user, password) {}
    }

    /** Без этого разрешения Android 13+ прячет уведомление плеера, и музыкой не поуправлять из шторки. */
    private fun requestNotificationsIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        val prefs = getSharedPreferences("permission-prompts", MODE_PRIVATE)
        if (!prefs.getBoolean("asked-notifications", false)) {
            prefs.edit().putBoolean("asked-notifications", true).apply()
            requestNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
}
