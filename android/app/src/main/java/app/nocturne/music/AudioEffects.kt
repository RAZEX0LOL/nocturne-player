package app.nocturne.music

import android.content.Context
import android.media.audiofx.Equalizer
import android.util.Log

/**
 * Эквалайзер системного звукового движка.
 *
 * Полосы у устройства свои (обычно пять), а настройка общая для всех платформ — семь полос.
 * Поэтому каждой полосе устройства достаётся усиление ближайшей из наших частот: пресеты звучат
 * узнаваемо, а ползунки означают одно и то же на телефоне, компьютере и iPhone.
 */
class AudioEffects(context: Context) {
    private val preferences = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
    private var equalizer: Equalizer? = null
    private var sessionId = 0

    fun attach(audioSessionId: Int) {
        if (sessionId != audioSessionId) release()
        sessionId = audioSessionId
        apply()
    }

    fun apply() {
        // Даже выключенный системный эффект может остаться в тракте устройства.
        if (!preferences.getBoolean("eq.enabled", false) || sessionId <= 0) {
            release()
            return
        }
        runCatching {
            val equalizer = equalizer ?: Equalizer(0, sessionId).also { this.equalizer = it }
            val gains = Settings.readGains(preferences)
            val range = equalizer.bandLevelRange
            for (band in 0 until equalizer.numberOfBands) {
                val centerHz = equalizer.getCenterFreq(band.toShort()) / 1000
                val nearest = Settings.EQ_BANDS.withIndex().minBy { kotlin.math.abs(it.value - centerHz) }.index
                val millibels = (gains[nearest] * 100).toInt()
                equalizer.setBandLevel(band.toShort(), millibels.coerceIn(range[0].toInt(), range[1].toInt()).toShort())
            }
            equalizer.enabled = true
        }.onFailure {
            release()
            Log.w("Nocturne", tr("Не удалось применить эквалайзер"), it)
        }
    }

    fun release() {
        val effect = equalizer ?: return
        equalizer = null
        // У системного эффекта бывают другие наблюдатели: последнее состояние живёт и после release.
        runCatching { if (effect.hasControl()) effect.enabled = false }
        runCatching { effect.release() }
    }
}
