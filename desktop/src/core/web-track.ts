import type { Song } from './models'

export const WEB_DOWNLOAD_OWNER = 'device-web-tracks'
export const isWebTrack = (id: string) => id.startsWith('local:web:')

export interface WebTrack {
  song: Song
  url: string
  saved: boolean
  transfer?: { state: 'loading' | 'ready' | 'failed'; at: number; expired?: boolean }
}

export async function makeWebTrack(input: string): Promise<WebTrack | undefined> {
  const url = input.trim().split('#', 1)[0]!
  let parsed: URL
  try { parsed = new URL(url) } catch { return }
  if (!/^https?:\/\//i.test(url) || /[\s\\]/u.test(url) || !parsed.hostname || parsed.username || parsed.password) return
  const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(url))
  const hash = Array.from(new Uint8Array(bytes), byte => byte.toString(16).padStart(2, '0')).join('')
  let filename = parsed.pathname.split('/').pop() || parsed.hostname
  try { filename = decodeURIComponent(filename) } catch { /* URL может содержать буквальный знак процента. */ }
  const suffix = filename.match(/\.(mp3|m4[ab]|flac|aac|ogg|opus|wav|aiff?|alac)$/i)?.[1]?.toLowerCase()
  const title = suffix ? filename.slice(0, -suffix.length - 1) || filename : filename
  return { url, saved: false, song: { id: 'local:web:' + hash, title, suffix } }
}

/** Обычный media-элемент умеет проверить файл даже на сайте, который не разрешает читать его через fetch. */
export function probeWebTrack(url: string): Promise<number> {
  return new Promise((resolve, reject) => {
    const audio = new Audio()
    const finish = (seconds?: number) => {
      clearTimeout(timer)
      audio.onloadedmetadata = null
      audio.onerror = null
      audio.removeAttribute('src')
      audio.load()
      if (seconds && Number.isFinite(seconds)) resolve(seconds)
      else reject(new Error('unplayable_audio'))
    }
    const timer = setTimeout(() => finish(), 15000)
    audio.preload = 'metadata'
    audio.onloadedmetadata = () => finish(audio.duration)
    audio.onerror = () => finish()
    audio.src = url
  })
}
