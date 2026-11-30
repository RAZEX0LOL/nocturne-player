package app.nocturne.music

import android.Manifest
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

    /** Вернулись в приложение — может, за это время слушали на компьютере. */
    override fun onResume() {
        super.onResume()
        vm.checkRemoteQueue()
        vm.checkPinnedPlaylists()
        vm.checkForAppUpdate()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestNotificationsIfNeeded()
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
                CompositionLocalProvider(LocalCoverFiles provides vm.coverFiles) { NocturneApp(vm) }
            }
            connectFromIntentIfDebug(vm)
        }
    }

    /**
     * Отладочный вход без набора на клавиатуре: adb ... -e server ... -e user ... -e password ...
     * Только для отладочной сборки — в релизе этого пути нет.
     */
    @androidx.compose.runtime.Composable
    private fun connectFromIntentIfDebug(vm: MusicViewModel) {
        if (!BuildConfig.DEBUG) return
        val server = intent.getStringExtra("server") ?: return
        val user = intent.getStringExtra("user") ?: return
        val password = intent.getStringExtra("password") ?: return
        androidx.compose.runtime.LaunchedEffect(server, user) {
            if (vm.client == null) vm.connect(server, user, password) {}
        }
    }

    /** Без этого разрешения Android 13+ прячет уведомление плеера, и музыкой не поуправлять из шторки. */
    private fun requestNotificationsIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        registerForActivityResult(ActivityResultContracts.RequestPermission()) {}.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
}
