import { t } from '../i18n'
import { isDesktop, saveYearCard } from '../platform'
import signalURL from '../assets/recap-signal.webp'

interface RecapPoster {
  year: number
  title: string
  artist?: string
  metrics: {value: number; label: string}[]
  range: string
  art?: string
}

export async function shareYearCard({year, title, artist, metrics, range, art}: RecapPoster) {
  const canvas = document.createElement('canvas')
  canvas.width = 1080
  canvas.height = 1920
  const context = canvas.getContext('2d')
  if (!context) throw new Error('canvas_unavailable')
  const ctx = context
  const ink = '#f6f7ff', accent = '#beccff', muted = '#ccd2e7', paper = '#080c24'
  const mono = '"JetBrains Mono", ui-monospace, monospace'
  const sans = 'system-ui, sans-serif'
  await document.fonts.load('600 36px "JetBrains Mono"').catch(() => undefined)
  const font = (size: number, weight = 600, family = sans) => { ctx.font = weight+' '+size+'px '+family }
  function write(value: string, x: number, y: number, size: number, color = ink, weight = 600, family = sans) {
    font(size, weight, family)
    ctx.fillStyle = color
    ctx.fillText(value, x, y)
  }

  // Декодируем только локальные или разрешённые CORS-ответы: canvas остаётся пригодным для экспорта.
  async function picture(url: string) {
    const response = await fetch(url, {redirect:'error', signal:AbortSignal.timeout(3000)})
    if (!response.ok) throw new Error('image_unavailable')
    const blob = await response.blob()
    // WebView Nocturne разрешает data: для img-src. Временный blob:-адрес в релизе заблокирован.
    const address = await new Promise<string>((resolve, reject) => {
      const reader = new FileReader()
      reader.onload = () => resolve(String(reader.result))
      reader.onerror = () => reject(reader.error)
      reader.readAsDataURL(blob)
    })
    const image = new Image()
    image.src = address
    await image.decode()
    return image
  }
  const [signal, cover] = await Promise.all([picture(signalURL).catch(() => undefined), art ? picture(art).catch(() => undefined) : undefined])
  ctx.fillStyle = paper
  ctx.fillRect(0,0,canvas.width,canvas.height)
  if (signal) {
    const width = 1316 * signal.naturalWidth / signal.naturalHeight
    ctx.drawImage(signal, (1080-width)*.72, 0, width,1316)
  }
  const topShade = ctx.createLinearGradient(0,0,0,655)
  topShade.addColorStop(0,'#080c24d9'); topShade.addColorStop(1,'#080c2400')
  ctx.fillStyle = topShade; ctx.fillRect(0,0,1080,655)
  const bottomShade = ctx.createLinearGradient(0,730,0,1316)
  bottomShade.addColorStop(0,'#080c2400'); bottomShade.addColorStop(.68,'#080c24c4'); bottomShade.addColorStop(1,paper)
  ctx.fillStyle = bottomShade; ctx.fillRect(0,730,1080,586)

  ctx.fillStyle = accent
  for (const [i,h] of [15,25,38,51,38,25,15].entries()) ctx.fillRect(66+i*10, 95-h/2, 6, h)
  write('Nocturne Player', 157, 109, 39, ink, 600, mono)
  write(t('Мой год в музыке'), 61, 235, 62, ink, 650)
  write(String(year), 52, 438, 225, ink, 740)

  if (cover) {
    const crop = Math.min(cover.naturalWidth, cover.naturalHeight)
    ctx.save()
    ctx.translate(735, 780)
    ctx.rotate(-7*Math.PI/180)
    ctx.shadowColor = '#020415bb'; ctx.shadowBlur = 34; ctx.shadowOffsetY = 26
    ctx.fillStyle = '#d2dcff'
    ctx.fillRect(-191,-191,382,382)
    ctx.shadowColor = 'transparent'
    ctx.drawImage(cover,(cover.naturalWidth-crop)/2,(cover.naturalHeight-crop)/2,crop,crop,-189,-189,378,378)
    ctx.restore()
  }
  ctx.fillStyle = accent; ctx.fillRect(64,1125,68,4)
  write(t('Трек года').toLocaleUpperCase(), 153, 1138, 32, accent, 600, mono)

  const graphemes = (value: string) => typeof Intl.Segmenter === 'function'
    ? Array.from(new Intl.Segmenter(undefined, {granularity:'grapheme'}).segment(value), part => part.segment)
    : Array.from(value)
  // Пробуем сохранить целые слова. Длинные названия без пробелов делим по графемам.
  function lines(value: string, width: number, limit: number) {
    const result: string[] = []
    let line = ''
    for (const char of graphemes(value.trim().replace(/\s+/gu,' '))) {
      if (ctx.measureText(line + char).width <= width) { line += char; continue }
      if (result.length === limit - 1) {
        const kept = graphemes(line.trimEnd())
        while (kept.length && ctx.measureText(kept.join('') + '…').width > width) kept.pop()
        result.push(kept.join('') + '…')
        return result
      }
      const split = line.lastIndexOf(' ')
      if (split > 0) { result.push(line.slice(0,split)); line = line.slice(split+1) + char }
      else { result.push(line.trimEnd()); line = char.trimStart() }
    }
    if (line.trim()) result.push(line.trim())
    return result
  }

  font(92,720)
  const name = lines(title,950,3)
  name.forEach((line,i) => write(line,60,1278 + i*99,92,ink,720))
  const artistY = 1278 + 99*(name.length-1) + 77
  if (artist) {
    font(46,540)
    write(lines(artist,940,1)[0] ?? '',64,artistY,46,muted,540)
  }
  ctx.fillStyle = '#5b6891'; ctx.fillRect(64,1604,952,2)
  const width = 952 / Math.max(1,metrics.length)
  metrics.forEach(({value,label}, i) => {
    const x = 64 + i*width
    const number = value.toLocaleString()
    let size = 83
    font(size,660)
    while (size > 34 && ctx.measureText(number).width > width-24) { size -= 2; font(size,660) }
    write(number,x,1726,size,ink,660)
    font(28,550,mono)
    lines(label,width-24,2).forEach((line,j) => write(line,x,1778+j*36,28,accent,550,mono))
  })
  if (range) write(range,64,1857,30,muted,500,mono)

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
