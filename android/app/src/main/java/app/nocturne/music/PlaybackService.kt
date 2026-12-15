package app.nocturne.music

import android.app.PendingIntent
import android.content.Intent
import android.content.SharedPreferences
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService

class PlaybackService : MediaSessionService() {
    private var removeRouteListener: (() -> Unit)? = null
    private var session: MediaSession? = null
    private var recap: RecapRecorder? = null
    private var effects: AudioEffects? = null
    private var settingsStore: SharedPreferences? = null
    private var settingsWatcher: SharedPreferences.OnSharedPreferenceChangeListener? = null

    @androidx.annotation.OptIn(markerClass = [androidx.media3.common.util.UnstableApi::class])
    override fun onCreate() {
        super.onCreate()
        val player = ExoPlayer.Builder(this).build().apply {
            setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), true)
            setHandleAudioBecomingNoisy(true)
        }
        recap = RecapRecorder(RecapJournal.get(this), player).also(player::addListener)
        val openApp = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        session = MediaSession.Builder(this, player).setSessionActivity(openApp).build()

        // Эквалайзер живёт рядом с плеером: сессия звука принадлежит ему, а не окну приложения.
        val effects = AudioEffects(this).also { this.effects = it }
        effects.attach(player.audioSessionId)
        val durations = getSharedPreferences("completed-streams", MODE_PRIVATE)
        val router = getSystemService(android.media.MediaRouter::class.java)
        val routeCallback = object : android.media.MediaRouter.SimpleCallback() {
            override fun onRouteSelected(r: android.media.MediaRouter, type: Int, info: android.media.MediaRouter.RouteInfo) {
                PlaybackEvidence.event("route." + audioOutputInfo(this@PlaybackService, player.volume).routes.joinToString("+") { it.name })
            }
        }
        router.addCallback(android.media.MediaRouter.ROUTE_TYPE_LIVE_AUDIO, routeCallback)
        removeRouteListener = { router.removeCallback(routeCallback) }
        player.addListener(object : Player.Listener {
            private var completeFromStart = true
            private fun complete(item: MediaItem?, ms: Long) {
                val key = item?.mediaMetadata?.extras?.getString("durationKey")
                if (completeFromStart && key != null && ms > 0) durations.edit().putLong(key, ms).apply()
            }
            override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason: Int) {
                if (reason == Player.DISCONTINUITY_REASON_AUTO_TRANSITION) {
                    complete(oldPosition.mediaItem,oldPosition.positionMs)
                }
                completeFromStart = newPosition.positionMs == 0L
            }
            override fun onPlaybackStateChanged(state: Int) {
                PlaybackEvidence.event("state.$state")
                if (state == Player.STATE_ENDED) complete(player.currentMediaItem,player.currentPosition)
            }
            override fun onPlayWhenReadyChanged(ready: Boolean, reason: Int) = PlaybackEvidence.event("play.$ready.$reason")
            override fun onMediaItemTransition(item: MediaItem?, reason: Int) = PlaybackEvidence.event("track.$reason")
            override fun onPlayerError(error: PlaybackException) { completeFromStart = false; PlaybackEvidence.event("error.${error.errorCode}") }
            override fun onAudioSessionIdChanged(audioSessionId: Int) { effects.attach(audioSessionId); PlaybackEvidence.event("session") }
        })
        // Настройки меняются в окне, а применять их нужно здесь.
        val watcher = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
            if (key == null || key.startsWith("eq.")) { effects.apply(); PlaybackEvidence.event("eq.changed") }
            if (key == "playback.fade") PlaybackEvidence.event("fade.changed")
        }
        settingsWatcher = watcher
        settingsStore = getSharedPreferences("settings", MODE_PRIVATE).also { it.registerOnSharedPreferenceChangeListener(watcher) }
    }

    @androidx.annotation.OptIn(markerClass = [androidx.media3.common.util.UnstableApi::class])
    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? =
        if (controllerInfo.packageName == packageName || controllerInfo.isTrusted) session else null

    override fun onDestroy() {
        removeRouteListener?.invoke()
        settingsWatcher?.let { settingsStore?.unregisterOnSharedPreferenceChangeListener(it) }
        recap?.close()
        effects?.release()
        session?.run { player.release(); release() }
        session = null
        super.onDestroy()
    }
}
