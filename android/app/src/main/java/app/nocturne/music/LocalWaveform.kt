package app.nocturne.music

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.util.LruCache
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.sqrt

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ListeningSeekBar(
    path: String?, value: Float, duration: Long,
    onValueChange: (Float) -> Unit, onValueChangeFinished: () -> Unit,
) {
    var amplitudes by remember(path) { mutableStateOf<FloatArray?>(null) }
    LaunchedEffect(path) { if (path != null) amplitudes = localWaveform(File(path)) }
    val maximum = duration.coerceAtLeast(1).toFloat()
    val progress = value.coerceIn(0f, maximum)
    val played = MaterialTheme.colorScheme.primary
    val remaining = Muted.copy(alpha = 0.65f)
    Slider(
        value = progress, valueRange = 0f..maximum, enabled = duration > 0,
        onValueChange = onValueChange, onValueChangeFinished = onValueChangeFinished,
        modifier = Modifier.semantics { contentDescription = tr("Позиция воспроизведения") },
        track = { state ->
            val samples = amplitudes
            if (samples == null) SliderDefaults.Track(sliderState = state)
            else Canvas(Modifier.fillMaxWidth().height(28.dp)) {
                val step = size.width / samples.size
                samples.forEachIndexed { i, amplitude ->
                    val center = (i + 0.5f) * step
                    val x = if (layoutDirection == LayoutDirection.Rtl) size.width - center else center
                    val half = (amplitude * size.height * 0.46f).coerceAtLeast(0.5.dp.toPx())
                    drawLine(if (center <= size.width * (progress / maximum)) played else remaining,
                        Offset(x, size.height / 2 - half), Offset(x, size.height / 2 + half),
                        step * 0.52f, StrokeCap.Round)
                }
            }
        },
    )
}

private const val BINS = 80
private data class AudioCopy(val path: String, val bytes: Long, val modified: Long)
private val envelopes = LruCache<AudioCopy, FloatArray>(32)

internal suspend fun localWaveform(file: File): FloatArray? = withContext(Dispatchers.IO) {
    if (!file.isAbsolute || !file.isFile) return@withContext null
    val key = AudioCopy(file.path, file.length(), file.lastModified())
    envelopes.get(key)?.let { return@withContext it }
    // Эскиз строится отдельно от плеера и только для готовой локальной копии.
    val samples = try {
        withTimeoutOrNull(10_000L) { extractWaveform(file) }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) { null }
    if (samples != null) envelopes.put(key, samples)
    samples
}

private suspend fun extractWaveform(file: File): FloatArray? {
    val extractor = MediaExtractor()
    try {
        FileInputStream(file).use { extractor.setDataSource(it.fd) }
        val track = (0 until extractor.trackCount).firstOrNull {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        } ?: return null
        extractor.selectTrack(track)
        val format = extractor.getTrackFormat(track)
        val duration = format.getLong(MediaFormat.KEY_DURATION)
        if (duration <= 0) return null
        val levels = AudioLevels(duration)
        val mime = format.getString(MediaFormat.KEY_MIME) ?: return null
        if (mime == MediaFormat.MIMETYPE_AUDIO_RAW) {
            val bytes = if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE) else 65536
            val pcm = ByteBuffer.allocateDirect(bytes.coerceIn(65536, 1024 * 1024))
            do {
                currentCoroutineContext().ensureActive()
                pcm.clear()
                val length = extractor.readSampleData(pcm, 0)
                if (length < 0) break
                pcm.position(0).limit(length)
                levels.add(pcm, extractor.sampleTime, format)
            } while (extractor.advance())
        } else decodeWaveform(extractor, mime, format, levels)
        return levels.result()
    } finally { extractor.release() }
}

private suspend fun decodeWaveform(extractor: MediaExtractor, mime: String, format: MediaFormat, levels: AudioLevels) {
    val codec = MediaCodec.createDecoderByType(mime)
    try {
        codec.configure(format, null, null, 0)
        codec.start()
        val info = MediaCodec.BufferInfo()
        var pcm = format
        var inputEnded = false
        while (true) {
            currentCoroutineContext().ensureActive()
            if (!inputEnded) {
                val index = codec.dequeueInputBuffer(5_000)
                if (index >= 0) {
                    val buffer = requireNotNull(codec.getInputBuffer(index))
                    val length = extractor.readSampleData(buffer, 0)
                    inputEnded = length < 0
                    if (inputEnded) codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    else {
                        codec.queueInputBuffer(index, 0, length, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val index = codec.dequeueOutputBuffer(info, 5_000)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) pcm = codec.outputFormat
            if (index >= 0) {
                if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                    val buffer = requireNotNull(codec.getOutputBuffer(index))
                    buffer.position(info.offset).limit(info.offset + info.size)
                    levels.add(buffer, info.presentationTimeUs, pcm)
                }
                codec.releaseOutputBuffer(index, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
            }
        }
    } finally { codec.release() }
}

private class AudioLevels(private val durationUs: Long) {
    private val energy = DoubleArray(BINS)
    private val count = IntArray(BINS)

    fun add(pcm: ByteBuffer, timeUs: Long, format: MediaFormat) {
        val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        val encoding = if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) format.getInteger(MediaFormat.KEY_PCM_ENCODING) else AudioFormat.ENCODING_PCM_16BIT
        val bytes = when (encoding) {
            AudioFormat.ENCODING_PCM_8BIT -> 1
            AudioFormat.ENCODING_PCM_16BIT -> 2
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> 3
            AudioFormat.ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT -> 4
            else -> return
        }
        if (channels <= 0 || rate <= 0) return
        val data = pcm.slice().order(ByteOrder.LITTLE_ENDIAN)
        val frames = data.remaining() / (bytes * channels)
        for (frame in 0 until frames step 8) {
            val bin = (((timeUs + frame.toLong() * 1_000_000 / rate).toDouble() / durationUs) * BINS).toInt().coerceIn(0, BINS - 1)
            for (channel in 0 until channels) {
                val index = (frame * channels + channel) * bytes
                val sample = when (encoding) {
                    AudioFormat.ENCODING_PCM_8BIT -> ((data.get(index).toInt() and 255) - 128) / 128.0
                    AudioFormat.ENCODING_PCM_16BIT -> data.getShort(index) / 32768.0
                    AudioFormat.ENCODING_PCM_24BIT_PACKED -> ((data.get(index + 2).toInt() shl 16) or ((data.get(index + 1).toInt() and 255) shl 8) or (data.get(index).toInt() and 255)) / 8388608.0
                    AudioFormat.ENCODING_PCM_32BIT -> data.getInt(index) / 2147483648.0
                    else -> data.getFloat(index).toDouble()
                }
                if (sample.isFinite()) { energy[bin] += sample * sample; count[bin]++ }
            }
        }
    }

    fun result(): FloatArray? {
        if (count.all { it == 0 }) return null
        val rms = FloatArray(BINS) { sqrt(energy[it] / count[it].coerceAtLeast(1)).toFloat() }
        val peak = rms.max()
        return if (peak == 0f) rms else FloatArray(BINS) { rms[it] / peak }
    }
}
