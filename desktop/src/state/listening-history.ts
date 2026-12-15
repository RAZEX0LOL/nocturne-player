import type { ServerYear } from '../core/server-history'
import type { Song } from '../core/models'
import type { ListeningSession } from '../core/scrobbles'
import { isLocalId } from '../core/source'
import { DEVICE_HISTORY, countsForYear, elapsedListening, yearBounds, type RecordedPlay } from '../core/year-in-music'

let database: Promise<IDBDatabase> | undefined
function openHistory() {
  database ??= new Promise<IDBDatabase>((resolve, reject) => {
    const request = indexedDB.open('nocturne-listening-history', 1)
    request.onupgradeneeded = () => {
      request.result.createObjectStore('serverYears')
      const store = request.result.createObjectStore('plays', { keyPath: ['scope', 'playId'] })
      store.createIndex('byDate', ['scope', 'time'])
    }
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error)
  }).catch(error => { database = undefined; throw error })
  return database
}

export async function readYear(scope: string, year: number): Promise<RecordedPlay[]> {
  const db = await openHistory()
  const [start, end] = yearBounds(year)
  const groups = await Promise.all([...new Set([scope, DEVICE_HISTORY])].map(owner => new Promise<RecordedPlay[]>((resolve, reject) => {
    const request = db.transaction('plays').objectStore('plays').index('byDate').getAll(IDBKeyRange.bound([owner, start], [owner, end], false, true))
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error)
  })))
  return groups.flat()
}

export async function cachedServerYear(scope: string, year: number): Promise<ServerYear | undefined> {
  const db = await openHistory()
  return new Promise((resolve, reject) => {
    const req = db.transaction('serverYears').objectStore('serverYears').get([scope, year])
    req.onsuccess = () => resolve(req.result)
    req.onerror = () => reject(req.error)
  })
}

export async function cacheServerYear(scope: string, year: number, value: ServerYear) {
  const db = await openHistory()
  await new Promise<void>((resolve, reject) => {
    const tx = db.transaction('serverYears', 'readwrite')
    tx.objectStore('serverYears').put(value, [scope, year])
    tx.oncomplete = () => resolve()
    tx.onabort = tx.onerror = () => reject(tx.error)
  })
}

async function appendTime(play: RecordedPlay) {
  const db = await openHistory()
  await new Promise<void>((resolve, reject) => {
    const tx = db.transaction('plays', 'readwrite')
    const table = tx.objectStore('plays')
    const request = table.get([play.scope, play.playId])
    request.onsuccess = () => {
      const previous: RecordedPlay | undefined = request.result
      const seconds = (previous?.seconds ?? 0) + play.seconds
      const duration = play.song.duration ?? 0
      table.put({ ...play, seconds, counted: previous?.counted || countsForYear(duration, seconds) })
    }
    tx.oncomplete = () => resolve()
    tx.onabort = tx.onerror = () => reject(tx.error)
  })
}

/** Позиция нужна лишь для подтверждения, что движок действительно играл. Считаем время по монотонным часам. */
export class ListeningHistory {
  private play?: RecordedPlay
  private mark?: { wall: number; media: number }
  private pending: Promise<void> = Promise.resolve()
  failed = false

  start(session: ListeningSession, song: Song) {
    this.flush()
    this.mark = undefined
    if (song.streamUrl || song.id.startsWith('radio:')) { this.play = undefined; return }
    this.play = { scope: isLocalId(song.id) ? DEVICE_HISTORY : session.account,
      playId: session.playId, time: session.startedAt, song: { id: song.id, title: song.title, artist: song.artist, album: song.album, albumId: song.albumId, coverArt: song.coverArt, duration: song.duration },
      counted: false, seconds: 0 }
  }
  sample(media: number, duration: number, playing: boolean, rate: number) {
    if (!this.play) return
    const wall = performance.now()
    if (Number.isFinite(duration) && duration > 0) this.play.song.duration = duration
    if (this.mark) this.play.seconds += elapsedListening((wall - this.mark.wall) / 1000, media - this.mark.media, rate)
    this.mark = playing ? { wall, media } : undefined
    if (!playing || this.play.seconds >= 5) this.flush()
  }
  seek() { this.mark = undefined }
  finish() { this.flush(); this.mark = undefined; this.play = undefined }
  flush() {
    if (this.play && this.play.seconds > 0) {
      const delta = { ...this.play, song: {...this.play.song} }
      this.play.seconds = 0
      this.pending = this.pending.then(() => appendTime(delta)).then(() => { this.failed = false }, () => { this.failed = true })
    }
    return this.pending
  }
}
