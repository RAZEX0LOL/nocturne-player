package app.nocturne.music

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.*
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import androidx.core.content.FileProvider
import app.nocturne.core.Song
import app.nocturne.core.YearRecap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.math.max
import kotlin.math.roundToInt

internal suspend fun shareRecap(context: Context, report: YearRecap, song: Song?, cover: Bitmap?, includesServer: Boolean) {
    val folder = File(context.cacheDir, "year-in-music")
    val art = withContext(Dispatchers.IO) {
        folder.mkdirs()
        folder.listFiles()?.filter { it.lastModified() < System.currentTimeMillis() - 86_400_000 }?.forEach { it.delete() }
        val bitmap = Bitmap.createBitmap(1080, 1920, Bitmap.Config.ARGB_8888)
        try {
            drawRecapPoster(context, Canvas(bitmap), report, song, cover, includesServer)
            val temp = File.createTempFile("Nocturne-${report.year}-", ".part", folder)
            try {
                temp.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
                File(folder, temp.nameWithoutExtension + ".png").also { check(temp.renameTo(it)) }
            } finally { temp.delete() }
        } finally { bitmap.recycle() }
    }
    val uri = FileProvider.getUriForFile(context,context.packageName + ".recap",art)
    val share = Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM,uri)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION).apply { clipData = ClipData.newRawUri("Nocturne",uri) }
    context.startActivity(Intent.createChooser(share,tr("Поделиться карточкой")))
}

internal fun drawRecapPoster(context: Context, canvas: Canvas, report: YearRecap, song: Song?, cover: Bitmap?, includesServer: Boolean) {
    val paper = 0xffdce0ff.toInt()
    val ink = 0xff0a0d1d.toInt()
    val muted = 0xffbec5df.toInt()
    val accent = 0xffb4c0ff.toInt()
    val mono = context.resources.getFont(R.font.jetbrains_mono_semibold)
    val bold = Typeface.create("sans-serif-black",Typeface.NORMAL)
    val plain = Typeface.create(Typeface.SANS_SERIF,Typeface.NORMAL)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    fun write(text: String, x: Int, top: Int, width: Int, size: Float, color: Int, font: Typeface, lines: Int = 1): Int {
        val brush = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { this.textSize = size; this.color = color; typeface = font }
        val block = StaticLayout.Builder.obtain(text, 0, text.length, brush, width)
            .setAlignment(Layout.Alignment.ALIGN_NORMAL).setIncludePad(false)
            .setMaxLines(lines).setEllipsize(TextUtils.TruncateAt.END).build()
        canvas.save()
        canvas.translate(x.toFloat(),top.toFloat())
        block.draw(canvas)
        canvas.restore()
        return top + block.height
    }
    fun crop(image: Bitmap, destination: RectF) {
        val scale = max(destination.width() / image.width, destination.height() / image.height)
        val w = (destination.width() / scale).roundToInt().coerceIn(1, image.width)
        val h = (destination.height() / scale).roundToInt().coerceIn(1, image.height)
        val left = (image.width - w) / 2
        val top = (image.height - h) / 2
        paint.color = Color.WHITE
        canvas.drawBitmap(image, Rect(left,top,left + w,top + h),destination,paint)
    }
    fun rule(y: Float) { paint.color = 0xff484e67.toInt(); canvas.drawRect(68f,y,1012f,y+2,paint) }

    canvas.drawColor(ink)
    val signal = BitmapFactory.decodeResource(context.resources,R.drawable.recap_signal)
    try { crop(signal,RectF(0f,0f,1080f,930f)) } finally { signal.recycle() }
    paint.shader = LinearGradient(0f,0f,1080f,0f,0x990a0d1d.toInt(),0x080a0d1d,Shader.TileMode.CLAMP)
    canvas.drawRect(0f,0f,1080f,930f,paint)
    paint.shader = LinearGradient(0f,650f,0f,930f,0x000a0d1d,ink,Shader.TileMode.CLAMP)
    canvas.drawRect(0f,650f,1080f,930f,paint)
    paint.shader = null
    write("NOCTURNE PLAYER",68,70,944,32f,paper,mono)
    write(report.year.toString(),60,150,950,196f,paper,bold)
    write(tr("Мой год в музыке"),72,384,900,56f,Color.WHITE,bold)
    if (cover != null) {
        val target = RectF(70f,706f,334f,970f)
        canvas.save()
        canvas.clipPath(Path().apply { addRoundRect(target,9f,9f,Path.Direction.CW) })
        crop(cover,target)
        canvas.restore()
    }
    write(tr("Трек года").uppercase(appLocale()),70,1016,940,34f,accent,mono)
    val end = write(song?.title ?: tr("Трек недоступен"),66,1070,944,100f,Color.WHITE,bold,2)
    val artist = recapArtistName(song?.artist)
    if (artist != null) write(artist,70,end+18,940,47f,muted,plain,2)
    rule(1465f)
    val metrics = buildList {
        add(report.plays.toString() to RecapMeasure.Plays.label(report.plays))
        add(report.days.toString() to RecapMeasure.Days.label(report.days))
        if (report.measuredMillis > 0) add(listenMinutes(report.measuredMillis) to tr("мин на устройстве"))
        report.artists?.let { add(it.toString() to RecapMeasure.Artists.label(it)) }
    }
    val grid = metrics.size == 4
    val columns = if (grid) 2 else metrics.size
    val cell = 948 / columns
    metrics.forEachIndexed { index, (value,label) ->
        val x = 70 + cell * (index % columns)
        val y = if (grid) 1486 + 131 * (index / columns) else 1508
        write(value, x, y, cell - 10, if (grid) 58f else 74f, paper, mono)
        write(label, x, y + if (grid) 71 else 104, cell - 14, 32f, muted, plain, 2)
    }
    rule(1750f)
    val format = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(appLocale())
    val dates = listOfNotNull(report.first, report.last).distinct().joinToString(" – ") { it.format(format) }
    write(dates,70,1788,940,30f,paper,mono)
    write(tr(if (includesServer) "На устройстве и в Navidrome" else "По истории на этом устройстве"),70,1846,940,28f,muted,plain)
}
