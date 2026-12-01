package app.nocturne.music

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaRouter
import android.os.Build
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

internal enum class AudioRoute(val label: String) {
    speaker("Динамик"), earpiece("Разговорный динамик"), headphones("Проводные наушники"),
    bluetooth("Bluetooth"), usb("USB"), hdmi("HDMI"), television("Телевизор"), system("Системный выход")
}

internal data class AudioOutputInfo(val routes: List<AudioRoute>, val systemVolume: Float?, val playerVolume: Float)

@Suppress("DEPRECATION")
internal fun audioOutputInfo(context: Context, playerVolume: Float): AudioOutputInfo {
    val manager = context.getSystemService(AudioManager::class.java)
    val volume = runCatching {
        val max = manager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max > 0) manager.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() / max else null
    }.getOrNull()
    // Список подключённых устройств включает невыбранные выходы. Запрашиваем именно маршрут музыки.
    val routes = if (Build.VERSION.SDK_INT >= 33) runCatching {
        val music = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build()
        manager.getAudioDevicesForAttributes(music).map { device ->
            when (device.type) {
                AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER_SAFE -> AudioRoute.speaker
                AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> AudioRoute.earpiece
                AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> AudioRoute.headphones
                AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLE_HEADSET,
                AudioDeviceInfo.TYPE_BLE_SPEAKER, AudioDeviceInfo.TYPE_BLE_BROADCAST, AudioDeviceInfo.TYPE_HEARING_AID -> AudioRoute.bluetooth
                AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_ACCESSORY -> AudioRoute.usb
                AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC, AudioDeviceInfo.TYPE_HDMI_EARC -> AudioRoute.hdmi
                else -> AudioRoute.system
            }
        }.distinct()
    }.getOrNull().orEmpty() else emptyList()
    if (routes.isNotEmpty()) return AudioOutputInfo(routes, volume, playerVolume)
    val selected = runCatching {
        context.getSystemService(MediaRouter::class.java).getSelectedRoute(MediaRouter.ROUTE_TYPE_LIVE_AUDIO).deviceType
    }.getOrNull()
    val route = when (selected) {
        MediaRouter.RouteInfo.DEVICE_TYPE_BLUETOOTH -> AudioRoute.bluetooth
        MediaRouter.RouteInfo.DEVICE_TYPE_SPEAKER -> AudioRoute.speaker
        MediaRouter.RouteInfo.DEVICE_TYPE_TV -> AudioRoute.television
        else -> AudioRoute.system
    }
    return AudioOutputInfo(listOf(route), volume, playerVolume)
}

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
