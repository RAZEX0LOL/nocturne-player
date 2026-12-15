import type { Song } from './models'

export const DEVICE_HISTORY = 'on-device'
export interface RecordedPlay {
  scope: string
  playId: string
  time: number
  song: Song
  seconds: number
  counted: boolean
}
export interface ServerPlay { id: number; mediaFileId: string; submissionTime: number }
export interface RankedSong { song: Song; count: number; last: number; availableMetadata: boolean }

export function yearBounds(year: number) {
  return [new Date(year, 0, 1).getTime(), new Date(year + 1, 0, 1).getTime()] as const
}
export function recapSeasonYear(date = new Date()): number | undefined {
  return date.getUTCMonth() === 11 ? date.getUTCFullYear() : undefined
}
export function yearSummary(year: number, scope: string, local: RecordedPlay[], remote: ServerPlay[], metadata: ReadonlyMap<string, Song>) {
  const [start, end] = yearBounds(year)
  const tracks = new Map<string, RankedSong>()
  const months = new Map<number, Map<string, RankedSong>>()
  type Artists = Map<string, { count: number; last: number }>
  const artists: Artists = new Map()
  function creditArtist(ranking: Artists, artist: string | undefined, added: number, time: number) {
    if (!artist?.trim()) return
    const prior = ranking.get(artist)
    ranking.set(artist, { count: (prior?.count ?? 0) + added, last: Math.max(prior?.last ?? 0, time) })
  }
  const days = new Set<string>()
  const twins = new Map<string, number>()
  const seenSessions = new Set<string>()
  const seenServer = new Set<number>()
  let seconds = 0, count = 0, first = Infinity, last = -Infinity
  function rank(table: Map<string, RankedSong>, song: Song, time: number, known: boolean) {
    const prior = table.get(song.id)
    table.set(song.id, { song: prior?.availableMetadata ? prior.song : song, count: (prior?.count ?? 0) + 1,
      last: Math.max(prior?.last ?? 0, time), availableMetadata: !!prior?.availableMetadata || known })
  }
  function listen(song: Song, time: number, known = true) {
    const date = new Date(time)
    const month = date.getMonth()
    count++
    days.add(month + '-' + date.getDate())
    first = Math.min(first, time)
    last = Math.max(last, time)
    rank(tracks, song, time, known)
    const table = months.get(month) ?? new Map<string, RankedSong>()
    rank(table, song, time, known)
    months.set(month, table)
    creditArtist(artists, song.artist, 1, time)
  }
  const twin = (id: string, second: number) => JSON.stringify([id, second])
  for (const play of local) {
    if ((play.scope !== scope && play.scope !== DEVICE_HISTORY) || !(play.time >= start && play.time < end)) continue
    const key = JSON.stringify([play.scope, play.playId])
    if (seenSessions.has(key)) continue
    seenSessions.add(key)
    seconds += Number.isFinite(play.seconds) ? Math.max(0, play.seconds) : 0
    if (play.seconds > 0) { first = Math.min(first, play.time); last = Math.max(last, play.time) }
    if (!play.counted) continue
    listen(play.song, play.time)
    if (play.scope === scope && scope !== DEVICE_HISTORY) {
      const key = twin(play.song.id, Math.floor(play.time / 1000))
      twins.set(key, (twins.get(key) ?? 0) + 1)
    }
  }
  for (const play of remote) {
    const time = play.submissionTime * 1000
    if (scope === DEVICE_HISTORY || !(time >= start && time < end) || seenServer.has(play.id)) continue
    seenServer.add(play.id)
    const key = twin(play.mediaFileId, play.submissionTime)
    const matches = twins.get(key) ?? 0
    if (matches) { twins.set(key, matches - 1); continue }
    const song = metadata.get(play.mediaFileId)
    listen(song ?? { id: play.mediaFileId, title: '' }, time, !!song)
  }
  const compareId = (a: string, b: string) => a < b ? -1 : a > b ? 1 : 0
  const sorted = (table: Map<string, RankedSong>) => [...table.values()].sort((a, b) => b.count - a.count || b.last - a.last || compareId(a.song.id, b.song.id))
  const artistRanking = (items: Artists) => [...items.entries()].sort((a,b) => b[1].count - a[1].count || b[1].last - a[1].last || compareId(a[0], b[0]))
  return { ranked: sorted(tracks), seconds, count, days: days.size, first, last, artists: artistRanking(artists),
    months: [...months.entries()].sort(([a],[b]) => a-b).map(([month, table]) => {
      const monthArtists: Artists = new Map()
      let monthCount = 0
      for (const track of table.values()) {
        creditArtist(monthArtists, track.song.artist, track.count, track.last)
        monthCount += track.count
      }
      return {month, count: monthCount, artist: artistRanking(monthArtists)[0]?.[0], top: sorted(table)[0]!}
    }) }

}

export function countsForYear(duration: number, seconds: number) {
  return Number.isFinite(duration) && duration > 30 && seconds >= Math.min(duration / 2, 240)
}

export function elapsedListening(wallSeconds: number, mediaDelta: number, rate: number) {
  if (![wallSeconds, mediaDelta, rate].every(Number.isFinite) || rate <= 0 || wallSeconds <= 0 || mediaDelta <= 0) return 0
  return Math.min(wallSeconds, mediaDelta / rate)
}
