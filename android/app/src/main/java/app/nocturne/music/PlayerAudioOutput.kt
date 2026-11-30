package app.nocturne.music

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.media.MediaRouter
import android.provider.Settings
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.mediarouter.app.SystemOutputSwitcherDialogController

internal fun showSystemAudioOutput(context: Context): Boolean = try {
    SystemOutputSwitcherDialogController.showDialog(context)
} catch (_: ActivityNotFoundException) { false } catch (_: SecurityException) { false }

@Suppress("DEPRECATION")
@Composable internal fun LocalOutputDialog(close: () -> Unit) {
    val context = LocalContext.current
    val router = remember(context) { context.getSystemService(Context.MEDIA_ROUTER_SERVICE) as MediaRouter }
    val audio = MediaRouter.ROUTE_TYPE_LIVE_AUDIO
    fun available() = (0 until router.routeCount).map(router::getRouteAt).filter {
        it.supportedTypes and audio != 0 && it.playbackType == MediaRouter.RouteInfo.PLAYBACK_TYPE_LOCAL && it.isEnabled
    }
    var routes by remember { mutableStateOf(available()) }
    var selected by remember { mutableStateOf(router.getSelectedRoute(audio)) }
    DisposableEffect(router) {
        fun update() { routes = available(); selected = router.getSelectedRoute(audio) }
        val callback = object : MediaRouter.SimpleCallback() {
            override fun onRouteAdded(router: MediaRouter, info: MediaRouter.RouteInfo) = update()
            override fun onRouteRemoved(router: MediaRouter, info: MediaRouter.RouteInfo) = update()
            override fun onRouteChanged(router: MediaRouter, info: MediaRouter.RouteInfo) = update()
            override fun onRouteSelected(router: MediaRouter, type: Int, info: MediaRouter.RouteInfo) = update()
        }
        router.addCallback(audio, callback)
        update()
        onDispose { router.removeCallback(callback) }
    }
    var settingsUnavailable by remember { mutableStateOf(false) }
    AlertDialog(onDismissRequest = close, title = { Text(tr("Аудиовыход")) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            routes.forEach { route ->
                Row(Modifier.fillMaxWidth().selectable(selected == route, role = Role.RadioButton) {
                    router.selectRoute(audio, route)
                    close()
                }.heightIn(min = 48.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(selected = selected == route, onClick = null)
                    Text(route.name.toString(), Modifier.padding(start = 12.dp))
                }
            }
            if (!settingsUnavailable) TextButton(onClick = {
                val opened = listOf(Settings.ACTION_BLUETOOTH_SETTINGS, Settings.ACTION_SOUND_SETTINGS).any { action ->
                    try { context.startActivity(Intent(action)); true }
                    catch (_: ActivityNotFoundException) { false } catch (_: SecurityException) { false }
                }
                if (opened) close() else settingsUnavailable = true
            }) { Text(tr("Настройки Bluetooth")) }
        }
    }, confirmButton = { TextButton(onClick = close) { Text(tr("Готово")) } })
}
