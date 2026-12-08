import type { Song } from './models'

export type PlaybackEvent =
  | 'track' | 'play' | 'playing' | 'pause' | 'waiting' | 'stalled' | 'ended' | 'error'
  | 'output-devices' | 'effects' | 'audio-context' | 'restore'

type EventData = {
  position?: number
  mediaError?: number
  eq?: boolean
  fade?: number
  context?: AudioContextState
}

export class PlaybackTrace {
  private records: { at: number; event: PlaybackEvent; data: EventData }[] = []
  constructor(private now: () => number = () => performance.now()) {}

  record(event: PlaybackEvent, data: EventData = {}) {
    const at = this.now()
    this.records = this.records.filter(row => row.at >= at - 30_000).slice(-95)
    this.records.push({ at, event, data })
  }

  snapshot() {
    const now = this.now()
    return this.records.filter(row => row.at >= now - 30_000).map(({ at, event, data }) => ({
      secondsAgo: Math.round((now - at) / 100) / 10,
      event,
      ...data,
    }))
  }
}

export function recordVersion(song: Song) {
  if (!song.size && !song.created && !song.updated && !song.changed) return
  return JSON.stringify([song.size, song.created, song.updated, song.changed, song.duration, song.suffix, song.bitRate, song.samplingRate])
}

// Переход ползунком к концу не доказывает, что движок действительно воспроизвёл весь файл.
export function fullyPlayed(played: TimeRanges, duration: number) {
  if (!Number.isFinite(duration) || duration <= 0 || !played?.length) return false
  let end = 0
  for (let i = 0; i < played.length; i++) {
    if (played.start(i) > end + 0.25) return false
    end = played.end(i)
  }
  return end > 0 && Math.abs(end - duration) <= 0.25
}
