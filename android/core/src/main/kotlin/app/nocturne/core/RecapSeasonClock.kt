package app.nocturne.core

import java.io.IOException
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.ResolverStyle
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

/** Подтверждение живёт в памяти процесса. Точка отсчёта включает сон, системная дата не участвует. */
class RecapSeasonClock(
    val elapsedMillis: () -> Long,
    private val fetch: suspend () -> Instant = RecapTimeService::read,
) {
    data class Window(val year: Int?, val started: Long, val until: Long)
    @Volatile private var window: Window? = null
    private val request = Mutex()

    fun cached(): Window? = window?.takeIf { elapsedMillis() in it.started until it.until }

    suspend fun verify(): Window? = request.withLock {
        cached()?.let { return@withLock it }
        val started = elapsedMillis()
        val time = fetch()
        val date = time.atZone(ZoneOffset.UTC).toLocalDate()
        val year = YearRecap.seasonYear(date)
        val boundary = if (year != null) LocalDate.of(year + 1, 1, 1) else LocalDate.of(date.year, 12, 1)
        val remaining = Duration.between(time, boundary.atStartOfDay(ZoneOffset.UTC)).toMillis()
        // Date округлён до секунд. Окончание считаем от отправки запроса, чтобы задержка сети не продлила декабрь.
        val validFor = minOf(Duration.ofDays(1).toMillis(), remaining - 1000L)
        window = Window(year, started, started + validFor)
        cached()
    }
}

internal object RecapTimeService {
    private val endpoint = "https://nocturne.razex.online/recap-time".toHttpUrl()
    private val http = OkHttpClient.Builder()
        .callTimeout(Duration.ofSeconds(8))
        .followRedirects(false)
        .followSslRedirects(false)
        .build()
    private val dateFormat = DateTimeFormatter.ofPattern("EEE, dd MMM uuuu HH:mm:ss 'GMT'", Locale.US)
        .withResolverStyle(ResolverStyle.STRICT)

    internal fun request(): Request = Request.Builder()
        .url(endpoint.newBuilder().addQueryParameter("v", UUID.randomUUID().toString()).build())
        .header("Cache-Control", "no-store, no-cache")
        .build()

    internal fun time(response: Response): Instant {
        val date = response.headers.values("Date").singleOrNull()
        val fresh = response.headers.values("Age").all { it.toLongOrNull() == 0L }
        if (response.code != 204 || !fresh || date == null) throw IOException("Unavailable recap time")
        return LocalDateTime.parse(date, dateFormat).toInstant(ZoneOffset.UTC)
    }

    suspend fun read(): Instant = withContext(Dispatchers.IO) {
        http.newCall(request()).execute().use(::time)
    }
}
