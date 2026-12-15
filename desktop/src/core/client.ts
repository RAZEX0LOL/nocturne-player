import { md5 } from './md5'
import {
  MusicError,
  type Album,
  type Artist,
  type ArtistInfo,
  type Genre,
  type Playlist,
  type RadioStation,
  type Song,
  type StructuredLyrics,
} from './models'
import { t } from '../i18n'

/** Правила адресов и подписи описаны в shared/spec/api.md и проверяются shared/cases. */

const API_VERSION = '1.16.1'
const CLIENT_NAME = 'NocturneDesktop'

export type StreamQuality = 'original' | 'mp3High' | 'mp3Medium' | 'mp3Low'

export const streamParameters: Record<StreamQuality, Record<string, string>> = {
  original: { format: 'raw' },
  mp3High: { format: 'mp3', maxBitRate: '320' },
  mp3Medium: { format: 'mp3', maxBitRate: '192' },
  mp3Low: { format: 'mp3', maxBitRate: '128' },
}

function isTailscaleHost(hostname: string): boolean {
  const host = hostname.toLowerCase().replace(/\.$/, '')
  if (host.length > 253 || !host.endsWith('.ts.net')) return false
  const labels = host.slice(0, -'.ts.net'.length).split('.')
  return labels.length >= 2 && labels.every(label => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label))
}

/** Обычный HTTP разрешён для локальной сети и полных имён узлов Tailscale. */
export function isLocalNetworkHost(rawHost: string): boolean {
  const host = rawHost.toLowerCase().replace(/^\[|\]$/g, '')
  if (host === 'localhost' || host.endsWith('.local') || host.endsWith('.home.arpa')) return true
  if (isTailscaleHost(host)) return true
  if (host.includes(':')) return host === '::1' || host.startsWith('fe80:') || host.startsWith('fc') || host.startsWith('fd')
  const labels = host.split('.')
  if (labels.length === 1) return true
  if (labels.length !== 4) return false
  const octets = labels.map((label) => (/^\d{1,3}$/.test(label) ? Number(label) : NaN))
  if (octets.some((value) => Number.isNaN(value) || value > 255)) return false
  const [first, second] = octets as [number, number, number, number]
  if (first === 10 || first === 127) return true
  if (first === 192 && second === 168) return true
  if (first === 169 && second === 254) return true
  if (first === 172 && second >= 16 && second <= 31) return true
  if (first === 100 && second >= 64 && second <= 127) return true
  return false
}

function serverAddressIssue(url: URL, address: string): string | undefined {
  const authority = /^https?:\/\/([^/?#\\]+)/i.exec(address.trim())?.[1]
  if (!url.hostname || !authority || /[\\\r\n\t]/.test(address.trim())) {
    return t('Укажи адрес сервера целиком, вместе с https://')
  }
  // URL убирает пустой userinfo из результата, а search и hash не различают пустую часть и её отсутствие.
  if (authority.includes('@') || /[?#]/.test(address)) {
    return t('Введите адрес сервера без логина, пароля, параметров и фрагмента.')
  }
  if (url.protocol === 'http:' && !isLocalNetworkHost(url.hostname)) {
    return t('Для публичного адреса нужен HTTPS. В домашней сети можно указать локальный адрес, например http://nas:4533.')
  }
}

export function serverTransportHint(server: string): string | undefined {
  try {
    const url = new URL(server.trim())
    if (url.protocol !== 'http:') return
    const issue = serverAddressIssue(url, server)
    if (issue) return issue
    if (isTailscaleHost(url.hostname)) {
      return t('Включите Tailscale на этом компьютере. Укажите порт и путь Navidrome, если они есть в адресе сервера.')
    }
  } catch {
    // Пока адрес не введён целиком, протокол и тип хоста ещё неизвестны.
  }
}

export class Credentials {
  readonly server: URL
  readonly username: string
  readonly password: string

  constructor(server: string, username: string, password: string) {
    let url: URL
    try {
      url = new URL(server.trim())
    } catch {
      throw new MusicError(t('Укажи адрес сервера целиком, вместе с https://'), 'address')
    }
    const issue = serverAddressIssue(url, server)
    if (issue) throw new MusicError(issue, 'address')
    const login = username.trim()
    if (!login || !password) throw new MusicError(t('Введи логин и пароль.'), 'address')
    this.server = url
    this.username = login
    this.password = password
  }

  get isInsecure(): boolean {
    return this.server.protocol === 'http:'
  }

  /** Устойчивое имя пары «сервер и пользователь», без секретов. */
  get account(): string {
    return `${this.username}@${this.server.toString().replace(/\/$/, '')}`
  }
}

/** Очередь, сохранённая на сервере каким-то из устройств. */
export interface RemoteQueue {
  songs: Song[]
  acknowledgement: string
  currentId?: string
  currentIndex?: number
  /** Секунды от начала текущего трека. */
  position: number
  /** Когда сохранена, мс с 1970 года. */
  changed: number
  /** Каким приложением: у каждого клиента своё имя в параметре `c`. */
  changedBy: string
}

let volatileQueueSender: string | undefined
function queueSender() {
  const key = 'nocturne.queueInstallation'
  try {
    let id = localStorage.getItem(key)
    if (!id) { id = crypto.randomUUID(); localStorage.setItem(key, id) }
    return CLIENT_NAME + '-' + id
  } catch {
    return volatileQueueSender ??= CLIENT_NAME + '-' + crypto.randomUUID()
  }
}

export class NavidromeClient {
  readonly queueSender = queueSender()
  private nativeServer = false
  get isNavidrome() { return this.nativeServer }
  supportsListeningHistory = false
  private indexedQueue?: Promise<boolean>
  private supportsIndexedQueue() {
    return this.indexedQueue ??= this.request('getOpenSubsonicExtensions').then((r) =>
      Array.isArray(r.openSubsonicExtensions) && r.openSubsonicExtensions.some(
        (extension: {name?: string; versions?: number[]}) => extension.name === 'indexBasedQueue' && extension.versions?.includes(1)),
    ).catch((error: unknown) => {
      this.indexedQueue = undefined
      throw error
    })
  }

  /** Паузы перед повторами; в тестах их обнуляют, чтобы не ждать по-настоящему. */
  constructor(readonly credentials: Credentials, private readonly retryDelaysSeconds = [0.5, 2]) {}

  /** `repeated` — параметры, встречающиеся несколько раз, например songId в createPlaylist. */
  async url(
    endpoint: string,
    parameters: Record<string, string> = {},
    repeated: Array<[string, string]> = [],
    salt: string = crypto.randomUUID(),
  ): Promise<string> {
    const base = this.credentials.server
    const path = `${base.pathname.replace(/\/$/, '')}/rest/${endpoint}.view`
    const url = new URL(path, base.origin)
    const token = md5(this.credentials.password + salt)
    // Строку запроса собираем сами: URLSearchParams кодирует пробел как «+», и сервер потом не
    // отличит его от настоящего плюса в названии трека. encodeURIComponent даёт %20 и %2B.
    const query: string[] = []
    const add = (key: string, value: string) => query.push(`${encodeURIComponent(key)}=${encodeURIComponent(value)}`)
    add('u', this.credentials.username)
    add('t', token)
    add('s', salt)
    add('v', API_VERSION)
    add('c', endpoint === 'savePlayQueue' || endpoint === 'savePlayQueueByIndex' ? this.queueSender : CLIENT_NAME)
    add('f', 'json')
    for (const key of Object.keys(parameters).sort()) add(key, parameters[key]!)
    for (const [key, value] of repeated) add(key, value)
    url.search = query.join('&')
    return url.toString()
  }

  /** Subsonic отвечает 200 даже на ошибку, поэтому статус внутри тела важнее кода ответа. */
  static decode(text: string, endpoint?: string): Record<string, any> {
    const unexpected = () => new MusicError(t(endpoint === 'ping' ? 'Сервер ответил, но по этому пути нет ответа Navidrome. Проверьте путь к серверу.' : 'Сервер вернул неожиданный ответ.'))
    let parsed: any
    try {
      parsed = JSON.parse(text)
    } catch {
      throw unexpected()
    }
    const response = parsed?.['subsonic-response']
    if (!response || typeof response !== 'object') throw unexpected()
    if (response.status !== 'ok') {
      const code = response.error?.code
      if (endpoint === 'getSong' && code === 70) return {}
      if (endpoint === 'getOpenSubsonicExtensions' &&
          (code === 70 || /unknown (method|endpoint)|not implemented|unsupported (method|endpoint)/i.test(response.error?.message ?? ''))) {
        return { openSubsonicExtensions: [] }
      }
      throw code === 40
        ? new MusicError(t('Неверный логин или пароль.'), 'auth')
        : new MusicError(t('Ошибка Navidrome ({code}).', { code: code ?? '?' }))
    }
    return response
  }

  /**
   * Чтения идемпотентны, поэтому оборванную связь переспрашиваем с растущей паузой.
   * Ответ сервера (неверный пароль, 500) не повторяем: второй раз он будет таким же.
   */
  private async request(endpoint: string, parameters: Record<string, string> = {}, repeated: Array<[string, string]> = [], signal?: AbortSignal): Promise<ReturnType<typeof NavidromeClient.decode>> {
    for (let attempt = 0; ; attempt++) {
      try {
        const response = await fetch(await this.url(endpoint, parameters, repeated), { signal })
        if (!response.ok) {
          if (endpoint === 'ping') {
            if (response.status === 404) throw new MusicError(t('Сервер ответил, но по этому пути нет ответа Navidrome. Проверьте путь к серверу.'))
            if (response.status === 401 || response.status === 403)
              throw new MusicError(t('Сервер отклонил доступ. Проверьте логин, пароль и настройки доступа.'), 'auth')
          }
          const discovery = endpoint === 'getOpenSubsonicExtensions'
          if (discovery && [404, 405, 501].includes(response.status)) return { openSubsonicExtensions: [] }
          const temporary = response.status >= 500 || response.status === 408 || response.status === 429
          throw new MusicError(t('Сервер вернул HTTP {status}.', { status: response.status }), discovery && temporary ? 'network' : 'server')
        }
        return NavidromeClient.decode(await response.text(), endpoint)
      } catch (error) {
        if (signal?.aborted) throw new MusicError(t('Сервер не ответил вовремя. Проверьте сеть и порт сервера.'), 'network')
        if (error instanceof MusicError) throw error
        if (attempt >= this.retryDelaysSeconds.length || !(endpoint === 'ping' || endpoint.startsWith('get') || endpoint.startsWith('search'))) {
          if (endpoint === 'ping' && isTailscaleHost(this.credentials.server.hostname))
            throw new MusicError(t('Не удалось связаться с сервером. Проверьте Tailscale на обоих устройствах, имя сервера и порт.'), 'network')
          throw new MusicError(t('Не удалось связаться с сервером. Проверь сеть и адрес Navidrome.'), 'network')
        }
        await new Promise((resolve) => setTimeout(resolve, this.retryDelaysSeconds[attempt]! * 1000))
      }
    }
  }

  async ping(cancel?: AbortSignal) {
    const controller = new AbortController()
    const abort = () => controller.abort()
    if (cancel?.aborted) abort()
    cancel?.addEventListener('abort', abort, { once: true })
    const timer = setTimeout(abort, 10000)
    try {
      const result = await this.request('ping', {}, [], controller.signal)
      this.nativeServer = typeof result.type === 'string' && result.type.toLowerCase() === 'navidrome'
      const version = typeof result.serverVersion === 'string' ? /^(\d+)\.(\d+)/.exec(result.serverVersion) : undefined
      this.supportsListeningHistory = !!(this.nativeServer && version && (Number(version[1]) > 0 || Number(version[2]) >= 64))
    }
    finally { clearTimeout(timer); cancel?.removeEventListener('abort', abort) }
  }

  async albums(type = 'newest', offset = 0, size = 40): Promise<Album[]> {
    const response = await this.request('getAlbumList2', { type, size: String(size), offset: String(offset) })
    if (!response.albumList2) throw new MusicError(t('Сервер не прислал список альбомов.'))
    return response.albumList2.album ?? []
  }

  async songPage(offset: number, signal: AbortSignal): Promise<Song[]> {
    const result = await this.request('search3', { query: '', songOffset: String(offset), songCount: '500', albumCount: '0', artistCount: '0' }, [], signal)
    return result.searchResult3?.song ?? []
  }

  async song(id: string, signal?: AbortSignal): Promise<Song | undefined> {
    const result = await this.request('getSong', { id }, [], signal)
    if (result.song?.id === id && typeof result.song.title === 'string') return result.song
  }

  async albumSongs(id: string): Promise<Song[]> {
    const response = await this.request('getAlbum', { id })
    if (!response.album) throw new MusicError(t('Сервер вернул неожиданный ответ.'))
    return response.album.song ?? []
  }

  async artists(): Promise<Artist[]> {
    const response = await this.request('getArtists')
    return (response.artists?.index ?? []).flatMap((index: any) => index.artist ?? [])
  }

  async artist(id: string): Promise<{ artist?: Artist; albums: Album[] }> {
    const response = await this.request('getArtist', { id })
    return { artist: response.artist, albums: response.artist?.album ?? [] }
  }

  async playlists(): Promise<Playlist[]> {
    const response = await this.request('getPlaylists')
    return response.playlists?.playlist ?? []
  }

  async playlistSongs(id: string): Promise<Song[]> {
    const response = await this.request('getPlaylist', { id })
    return response.playlist?.entry ?? []
  }

  async starred(): Promise<{ songs: Song[]; albums: Album[]; artists: Artist[] }> {
    const response = await this.request('getStarred2')
    return {
      songs: response.starred2?.song ?? [],
      albums: response.starred2?.album ?? [],
      artists: response.starred2?.artist ?? [],
    }
  }

  async search(query: string, offsets?: { songs: number; albums: number; artists: number }): Promise<{ songs: Song[]; albums: Album[]; artists: Artist[] }> {
    const response = await this.request('search3', { query, songCount: '50', albumCount: '30', artistCount: '20',
      ...(offsets && { songOffset: String(offsets.songs), albumOffset: String(offsets.albums), artistOffset: String(offsets.artists) }) })
    return {
      songs: response.searchResult3?.song ?? [],
      albums: response.searchResult3?.album ?? [],
      artists: response.searchResult3?.artist ?? [],
    }
  }

  async recentlyAddedSongs(valid: () => boolean): Promise<Song[]> {
    const seen = new Set<string>()
    let latest: Song[] = []
    const size = 500
    for (let offset = 0; valid();) {
      const result = await this.request('search3', { query: '', songOffset: String(offset), songCount: String(size), albumCount: '0', artistCount: '0' })
      if (!result.searchResult3) throw new MusicError(t('Не удалось загрузить раздел.'))
      const songs: Song[] = result.searchResult3.song ?? []
      const fresh = songs.filter((song) => {
        if (seen.has(song.id)) return false
        seen.add(song.id)
        return true
      })
      // Сервер может игнорировать offset. Повтор страницы не должен вызывать бесконечный обход.
      if (!fresh.length) break
      latest = latest.concat(fresh.filter((song) => Number.isFinite(Date.parse(song.created ?? ''))))
        .sort((a, b) => Date.parse(b.created!) - Date.parse(a.created!) || a.id.localeCompare(b.id)).slice(0, 50)
      offset += songs.length
    }
    return latest
  }

  async setStarred(id: string, starred: boolean, kind: 'song' | 'album' = 'song') {
    await this.request(starred ? 'star' : 'unstar', { [kind === 'album' ? 'albumId' : 'id']: id })
  }

  /** Отметка о прослушивании: время начала в миллисекундах, как требует протокол. */
  async scrobble(id: string, startedAt: number) {
    await this.request('scrobble', { id, submission: 'true', time: String(startedAt) })
  }

  /** Предпочитаем синхронный текст OpenSubsonic; если его нет — старый простой запрос, как на iPhone. */
  async lyrics(song: Song): Promise<StructuredLyrics | undefined> {
    const list = await this.request('getLyricsBySongId', { id: song.id })
      .then((response) => (response.lyricsList?.structuredLyrics as StructuredLyrics[] | undefined) ?? [])
      .catch(() => [] as StructuredLyrics[])
    const best = list.find((one) => one.synced) ?? list[0]
    if (best && (best.line ?? []).length) return best
    const plain = await this.request('getLyrics', { artist: song.artist ?? '', title: song.title })
    const text = (plain.lyrics?.value as string | undefined) ?? ''
    if (!text.trim()) return undefined
    return { synced: false, line: text.split('\n').map((value) => ({ value })) }
  }

  // MARK: - Плейлисты

  /** Новый плейлист сразу с треками; возвращает его, чтобы открыть без перезагрузки списка. */
  async createPlaylist(name: string, songIds: string[] = []): Promise<Playlist | undefined> {
    const response = await this.request('createPlaylist', { name }, songIds.map((id) => ['songId', id]))
    return response.playlist
  }

  /**
   * Новый порядок или состав плейлиста целиком: createPlaylist с playlistId заменяет его треки.
   * Так перестановка — один запрос, а не удаление и добавление по одному.
   */
  async replacePlaylistSongs(id: string, songIds: string[]) {
    await this.request('createPlaylist', { playlistId: id }, songIds.map((songId) => ['songId', songId]))
  }

  async addToPlaylist(id: string, songIds: string[]) {
    await this.request('updatePlaylist', { playlistId: id }, songIds.map((songId) => ['songIdToAdd', songId]))
  }

  /** Индексы — позиции в плейлисте: один и тот же трек может стоять в нём дважды. */
  async removeFromPlaylist(id: string, indexes: number[]) {
    await this.request('updatePlaylist', { playlistId: id }, indexes.map((index) => ['songIndexToRemove', String(index)]))
  }

  async renamePlaylist(id: string, name: string) {
    await this.request('updatePlaylist', { playlistId: id, name })
  }

  async deletePlaylist(id: string) {
    await this.request('deletePlaylist', { id })
  }

  // MARK: - Оценки, похожее, сведения

  /** Оценка от 1 до 5; 0 снимает её. */
  async setRating(id: string, rating: number) {
    await this.request('setRating', { id, rating: String(Math.min(Math.max(Math.round(rating), 0), 5)) })
  }

  /** «Микс по треку»: похожие треки от Last.fm через Navidrome. */
  async similarSongs(id: string, count = 50): Promise<Song[]> {
    const response = await this.request('getSimilarSongs2', { id, count: String(count) })
    return response.similarSongs2?.song ?? []
  }

  async topSongs(artist: string, count = 10): Promise<Song[]> {
    const response = await this.request('getTopSongs', { artist, count: String(count) })
    return response.topSongs?.song ?? []
  }

  async artistInfo(id: string): Promise<ArtistInfo> {
    const response = await this.request('getArtistInfo2', { id, count: '12' })
    return response.artistInfo2 ?? {}
  }

  async albumNotes(id: string): Promise<string | undefined> {
    const response = await this.request('getAlbumInfo2', { id })
    return response.albumInfo?.notes
  }

  async genres(): Promise<Genre[]> {
    const response = await this.request('getGenres')
    const list: Genre[] = response.genres?.genre ?? []
    return list.sort((a, b) => (b.albumCount ?? 0) - (a.albumCount ?? 0))
  }

  async albumsByGenre(genre: string, offset = 0, size = 60): Promise<Album[]> {
    const response = await this.request('getAlbumList2', { type: 'byGenre', genre, size: String(size), offset: String(offset) })
    return response.albumList2?.album ?? []
  }

  /** Публичная ссылка Navidrome (нужно EnableSharing на сервере); её откроют без аккаунта. */
  async createShare(id: string): Promise<string | undefined> {
    const response = await this.request('createShare', { id })
    return response.shares?.share?.[0]?.url
  }

  async radioStations(): Promise<RadioStation[]> {
    const response = await this.request('getInternetRadioStations')
    return response.internetRadioStations?.internetRadioStation ?? []
  }

  // MARK: - Очередь на сервере

  /**
   * Очередь на сервере — общая для всех устройств: начал слушать на телефоне, продолжил здесь.
   * Позиция в миллисекундах, как требует протокол.
   */
  async savePlayQueue(songIds: string[], currentId: string | undefined, positionSeconds: number, currentIndex = songIds.indexOf(currentId ?? '')) {
    const parameters: Record<string, string> = { position: String(Math.max(0, Math.round(positionSeconds * 1000))) }
    const indexed = currentIndex >= 0 && currentIndex < songIds.length && await this.supportsIndexedQueue()
    if (indexed) parameters.currentIndex = String(currentIndex)
    else if (currentId) parameters.current = currentId
    await this.request(indexed ? 'savePlayQueueByIndex' : 'savePlayQueue', parameters, songIds.map((id) => ['id', id]))
  }

  async playQueue(): Promise<RemoteQueue | undefined> {
    const indexed = await this.supportsIndexedQueue()
    const response = await this.request(indexed ? 'getPlayQueueByIndex' : 'getPlayQueue')
    const queue = indexed ? response.playQueueByIndex : response.playQueue
    if (!queue?.entry?.length) return undefined
    const songs: Song[] = queue.entry
    const currentIndex = indexed && Number.isInteger(queue.currentIndex) && songs[queue.currentIndex] ? queue.currentIndex as number : undefined
    const currentId = indexed ? (currentIndex === undefined ? undefined : songs[currentIndex]!.id) : queue.current !== undefined ? String(queue.current) : undefined
    const fields = [queue.changedBy ?? '', currentIndex ?? currentId ?? '', Number(queue.position) || 0, songs.map(({ id }) => id)]
    const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(JSON.stringify(fields))))
    return {
      songs, currentIndex, currentId,
      acknowledgement: Array.from(digest, (byte) => byte.toString(16).padStart(2, '0')).join(''),
      position: (Number(queue.position) || 0) / 1000,
      changed: queue.changed ? Date.parse(queue.changed) : 0,
      changedBy: queue.changedBy ?? '',
    }
  }

  static readonly clientName = CLIENT_NAME

  stream(id: string, quality: StreamQuality = 'mp3High') {
    return this.url('stream', { id, ...streamParameters[quality] })
  }

  cover(id: string | undefined, size = 600) {
    return id ? this.url('getCoverArt', { id, size: String(size) }) : Promise.resolve(undefined)
  }
}
