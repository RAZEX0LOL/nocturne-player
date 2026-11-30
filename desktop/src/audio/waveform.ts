/** Пики реального аудио, включая правый канал стереозаписи. */
export function waveformPeaks(channels: Float32Array[], bins = 80): number[] {
  const length = channels[0]?.length ?? 0
  if (!length || bins < 1) return []
  const peaks = Array.from({ length: Math.min(bins, length) }, (_, index) => {
    const start = Math.floor(index * length / Math.min(bins, length))
    const end = Math.floor((index + 1) * length / Math.min(bins, length))
    let peak = 0
    for (const channel of channels) {
      for (let frame = start; frame < end; frame++) peak = Math.max(peak, Math.abs(channel[frame] ?? 0))
    }
    return peak
  })
  const max = Math.max(...peaks)
  return max > 0 ? peaks.map((peak) => peak / max) : peaks
}

/** HEAD ограничивает память до чтения: протокол asset без Range возвращает файл целиком. */
export async function localWaveform(url: string, signal: AbortSignal) {
  const head = await fetch(url, { method: 'HEAD', signal })
  const bytes = Number(head.headers.get('Content-Length'))
  if (!head.ok || bytes <= 0 || bytes > 32 * 1024 * 1024) return
  const response = await fetch(url, { signal })
  if (!response.ok) return
  const encoded = await response.arrayBuffer()
  if (signal.aborted || encoded.byteLength !== bytes) return
  const context = new OfflineAudioContext(1, 1, 8000)
  const audio = await context.decodeAudioData(encoded)
  if (signal.aborted) return
  return waveformPeaks(Array.from({ length: audio.numberOfChannels }, (_, index) => audio.getChannelData(index)))
}
