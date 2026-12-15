import { recapSeasonYear } from './year-in-music'

export const recapTimeEndpoint = 'https://nocturne.razex.online/recap-time'
const day = 86_400_000

/** В браузере календарь может только аннулировать допуск, если таймер остановился во сне. */
export interface RecapTick { elapsed: number; wall?: number }
function elapsedSince(start: RecapTick, now: RecapTick) {
  const elapsed = now.elapsed - start.elapsed
  if (!Number.isFinite(elapsed) || elapsed < 0) return Infinity
  if (start.wall !== undefined && now.wall !== undefined && Math.abs(now.wall - start.wall - elapsed) > 2000) return Infinity
  return elapsed
}

export class RecapGrant {
  private constructor(readonly year: number, private start: RecapTick, private duration: number) {}

  static fromResponse(serverTime: number, start: RecapTick, received: RecapTick) {
    const year = recapSeasonYear(new Date(serverTime))
    if (year === undefined) return
    // Date имеет точность в секунду. Отсчёт от начала запроса учитывает и задержку сети.
    const duration = Math.min(day, Date.UTC(year + 1, 0, 1) - serverTime - 1000)
    const grant = new RecapGrant(year, start, duration)
    if (grant.remaining(received) > 0) return grant
  }

  remaining(now: RecapTick) {
    return Math.max(0, this.duration - elapsedSince(this.start, now))
  }
}

export function parseRecapResponse(response: Response, url: URL) {
  const date = response.headers.get('Date')
  const age = response.headers.get('Age')
  if (response.status !== 204 || response.redirected || response.url !== url.href ||
      !date || !/^[A-Z][a-z]{2}, \d{2} [A-Z][a-z]{2} \d{4} \d{2}:\d{2}:\d{2} GMT$/.test(date) ||
      (age !== null && !/^0+$/.test(age))) throw new Error('Invalid clock response')
  const stamp = Date.parse(date)
  if (!Number.isFinite(stamp) || new Date(stamp).toUTCString() !== date) throw new Error('Invalid clock date')
  return stamp
}

export async function fetchRecapTime(signal: AbortSignal) {
  const url = new URL(recapTimeEndpoint)
  const nonce = Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2, '0')).join('')
  url.searchParams.set('v', nonce)
  const response = await fetch(url, { method: 'GET', cache: 'no-store', credentials: 'omit',
    redirect: 'error', referrerPolicy: 'no-referrer', signal })
  return parseRecapResponse(response, url)
}
