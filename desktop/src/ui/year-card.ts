import { t } from '../i18n'
import { isDesktop, saveYearCard } from '../platform'

export async function shareYearCard(year: number, title: string, artist: string | undefined, counts: string, range: string, artURL?: string) {
  const canvas = document.createElement('canvas')
  canvas.width = 1080; canvas.height = 1920
  const context = canvas.getContext('2d')
  if (!context) throw new Error('canvas_unavailable')
  const ctx = context
  const ink = '#f2f1ff', accent = '#a4afff'
  ctx.fillStyle = '#0c0c14'; ctx.fillRect(0, 0, canvas.width, canvas.height)
  function write(value: string, x: number, y: number, size: number, color = ink, mono = false) {
    ctx.fillStyle = color; ctx.font = '600 ' + size + 'px ' + (mono ? '"JetBrains Mono", monospace' : 'system-ui, sans-serif')
    ctx.fillText(value, x, y, 940)
  }
  ctx.fillStyle = accent
  for (const [i,h] of [15,25,38,51,38,25,15].entries()) ctx.fillRect(72+i*10, 112-h/2, 6, h)
  write('Nocturne Player', 161, 132, 42, accent, true)
  write(t('Мой год в музыке'), 68, 308, 83)
  write(String(year), 68, 435, 115, accent, true)
  const cx = 946, cy = 931
  const glint = typeof ctx.createConicGradient === 'function' ? ctx.createConicGradient(-0.2, cx, cy) : ctx.createLinearGradient(380, 0, canvas.width, canvas.height)
  for (const [stop, color] of [[0,'#1b1a24'], [.22,'#6972a7'], [.43,'#21212f'], [.64,'#3f4157'], [.79,'#15141c'], [1,'#1b1a24']] as const) glint.addColorStop(stop, color)
  ctx.fillStyle = glint; ctx.beginPath(); ctx.arc(cx, cy, 555, 0, 2 * Math.PI); ctx.fill()
  ctx.strokeStyle = '#0d0e17'; ctx.lineWidth = 2
  for (let r = 196; r < 555; r += 6) { ctx.beginPath(); ctx.arc(cx, cy, r, 0, Math.PI * 2); ctx.stroke() }
  ctx.fillStyle = accent; ctx.beginPath(); ctx.arc(cx,cy,187,0,Math.PI*2); ctx.fill()
  if (artURL) {
    // Только принятая браузером копия: чужая обложка не должна блокировать экспорт холста.
    try {
      const response = await fetch(artURL, {redirect:'error', signal:AbortSignal.timeout(2500)})
      if (response.ok) {
        const image = await createImageBitmap(await response.blob())
        const size = Math.min(image.width, image.height)
        ctx.save(); ctx.beginPath(); ctx.arc(cx,cy,187,0,Math.PI*2); ctx.clip()
        ctx.drawImage(image,(image.width-size)/2,(image.height-size)/2,size,size,cx-187,cy-187,374,374)
        ctx.restore(); image.close()
      }
    } catch { /* Пластинка без обложки по-прежнему пригодна для публикации. */ }
  }
  ctx.fillStyle = '#171724'; ctx.beginPath(); ctx.arc(cx,cy,19,0,Math.PI*2); ctx.fill()
  write(t('Трек года'), 72, 1360, 43, accent)
  // Две строки для длинных названий. По графемам сохраняем emoji и комбинируемые знаки.
  function lines(value: string, size: number, max: number) {
    ctx.font = '600 ' + size + 'px system-ui, sans-serif'
    const result: string[] = []
    const letters = typeof Intl.Segmenter === 'function' ? Array.from(new Intl.Segmenter(undefined, {granularity:'grapheme'}).segment(value), part => part.segment) : Array.from(value)
    let line = ''
    for (const [i, char] of letters.entries()) {
      if (ctx.measureText(line + char).width <= 920) { line += char; continue }
      if (result.length === max - 1) { line = line.trimEnd() + '…'; break }
      result.push(line.trim()); line = char
      if (i === letters.length - 1) break
    }
    if (line) result.push(line.trim())
    return result
  }
  lines(title, 80, 2).forEach((line, i) => write(line, 72, 1460 + i * 95, 80))
  if (artist) write(lines(artist, 48, 1)[0] ?? '', 72, 1638, 48)
  ctx.fillStyle = accent; ctx.fillRect(72, 1717, 936, 2)
  write(counts, 72, 1790, 43); write(range, 72, 1861, 33, accent)
  const png = await new Promise<Blob>((resolve,reject) => canvas.toBlob(blob => blob ? resolve(blob) : reject(new Error('png_failed')), 'image/png'))
  if (isDesktop()) return saveYearCard(new Uint8Array(await png.arrayBuffer()), year)
  const file = new File([png], 'Nocturne-' + year + '.png', {type:'image/png'})
  if (navigator.canShare?.({files:[file]})) {
    try { await navigator.share({files:[file]}); return true }
    catch (error) { if (error instanceof DOMException && error.name === 'AbortError') return false; throw error }
  }
  const link = document.createElement('a')
  link.href = URL.createObjectURL(png); link.download = file.name; link.click()
  setTimeout(() => URL.revokeObjectURL(link.href), 2000)
  return true
}
