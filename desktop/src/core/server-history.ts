import type { Song } from './models'
import { yearBounds, type ServerPlay } from './year-in-music'

export interface ServerYear { events: ServerPlay[]; songs: Song[] }

export async function fetchServerYear(year: number, page: (query: string) => Promise<unknown>,
  lookup: (id: string) => Promise<Song | undefined>, known: Map<string, Song>, signal: AbortSignal, catalogPage?: (offset: number) => Promise<Song[]>): Promise<ServerYear> {
  const [start, end] = yearBounds(year)
  const events = new Map<number, ServerPlay>()
  const size = 200
  for (let offset = 0; ; offset += size) {
    signal.throwIfAborted()
    const result = await page('/api/scrobble?' + new URLSearchParams({ from: String(start / 1000), to: String(end / 1000 - 1),
      _start: String(offset), _end: String(offset + size), _sort: 'id', _order: 'ASC' }))
    if (!Array.isArray(result)) throw new Error('invalid_scrobble_history')
    const before = events.size
    for (const row of result) {
      if (!Number.isSafeInteger(row?.id) || typeof row.mediaFileId !== 'string' || !row.mediaFileId || !Number.isSafeInteger(row.submissionTime)) throw new Error('invalid_scrobble')
      if (row.submissionTime * 1000 >= start && row.submissionTime * 1000 < end) events.set(row.id, row)
    }
    if (result.length < size) break
    if (before === events.size) throw new Error('invalid_scrobble_pagination')
  }
  const ids = [...new Set([...events.values()].map(item => item.mediaFileId))]
  const missing = new Set(ids.filter(id => !known.has(id)))
  if (missing.size > 100 && catalogPage) {
    // Крупная медиатека: находим метаданные страницами вместо отдельного запроса на каждый трек.
    const pages = new Set<string>()
    for (let offset = 0; missing.size > 100;) {
      signal.throwIfAborted()
      const songs = await catalogPage(offset)
      if (!songs.length || pages.has(songs[0]!.id)) break
      pages.add(songs[0]!.id)
      for (const song of songs) if (song.title && missing.delete(song.id)) known.set(song.id, song)
      offset += songs.length
    }
  }
  const pending = [...missing]
  let next = 0
  async function resolve() {
    while (next < pending.length) {
      signal.throwIfAborted()
      const id = pending[next++]!
      const song = await lookup(id)
      if (song?.id === id && song.title) known.set(id, song)
    }
  }
  await Promise.all(Array.from({ length: Math.min(pending.length, 6) }, resolve))
  signal.throwIfAborted()
  return { events: [...events.values()], songs: ids.flatMap(id => known.get(id) ?? []) }
}
