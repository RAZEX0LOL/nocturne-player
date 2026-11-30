package app.nocturne.music

import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.sin

class LocalWaveformTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    @Test fun pcmReflectsSilenceAndAudioInTheCorrectPartsOfTheFile() = runBlocking {
        val rate = 8000
        val frames = rate * 2
        val content = ByteBuffer.allocate(44 + frames * 2).order(ByteOrder.LITTLE_ENDIAN)
        content.put("RIFF".toByteArray()).putInt(36 + frames * 2).put("WAVEfmt ".toByteArray())
        content.putInt(16).putShort(1).putShort(1).putInt(rate).putInt(rate * 2).putShort(2).putShort(16)
        content.put("data".toByteArray()).putInt(frames * 2)
        repeat(frames) { frame ->
            val sample = if (frame < rate) 0 else (16000 * sin(2 * PI * 220 * frame / rate)).toInt()
            content.putShort(sample.toShort())
        }
        val file = File.createTempFile("envelope-", ".wav", context.cacheDir)
        try {
            file.writeBytes(content.array())
            val values = requireNotNull(localWaveform(file))
            assertEquals(80, values.size)
            assertTrue(values.take(35).all { it == 0f })
            assertTrue(values.drop(45).all { it > 0.8f })
        } finally { file.delete() }
    }

    @Test fun bundledAacDecodesAndDamagedCopyFallsBackToTheSlider() = runBlocking {
        val file = File.createTempFile("envelope-", ".m4a", context.cacheDir)
        try {
            context.assets.open("listening/demo_0.m4a").use { source -> file.outputStream().use(source::copyTo) }
            val values = localWaveform(file)
            assertNotNull(values)
            assertTrue(values!!.max() - values.min() > 0.2f)
            file.writeBytes(byteArrayOf(1, 2, 3))
            assertNull(localWaveform(file))
        } finally { file.delete() }
    }
}
