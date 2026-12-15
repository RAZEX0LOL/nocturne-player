import { makeWebTrack, isWebTrack, probeWebTrack, WEB_DOWNLOAD_OWNER, type WebTrack } from '../core/web-track'
import { useSyncExternalStore } from 'react'
import { AudioEngine, EQ_PRESETS, type EqSettings } from '../audio/engine'
import { setLanguage, t, type Language } from '../i18n'
import { Credentials, NavidromeClient, type RemoteQueue, type StreamQuality } from '../core/client'
import {
  MusicError,
  type Album,
  type Artist,
  type ArtistInfo,
  type Genre,
  type LyricLine,
  type Playlist,
  type RadioStation,
  measuredCopyDuration, type Song,
  type StructuredLyrics,
} from '../core/models'
import { indexDeviceAlbums, type SavedDeviceAlbum } from '../core/device-albums'
import { platformName } from '../native'
import { PlaybackTrace, recordVersion } from '../core/playback-observations'
import { moveItems } from '../core/order'
import { lrclibLyrics } from '../core/lrc'
import { effectiveReplayGain } from '../core/replaygain'
import { fromNsp, toNsp, type Nsp, type SmartForm } from '../core/smart'
import { PlaybackQueue, playlistTracks, type Entry, type PlaylistTrack, type QueueState, type RepeatMode } from '../core/queue'
import type { ReplayGainMode } from '../core/replaygain'
import { recoverListening, claimListening, type ListeningSession, keepScrobble, orderedScrobbles, remainingScrobbles, type ScrobblePlay } from '../core/scrobbles'
import { chooseSource, isLocalId, offlinePreparation, type Availability } from '../core/source'
import * as platform from '../platform'
import { ListeningHistory, readYear, cachedServerYear, cacheServerYear } from './listening-history'
import { recapSeasonYear, yearSummary, DEVICE_HISTORY } from '../core/year-in-music'
import { fetchRecapTime, RecapGrant } from '../core/recap-clock'
import { fetchServerYear } from '../core/server-history'
import { AccountRepository, SessionEpoch } from './persistence'
import { forgetCredentials, hasSavedAccount, loadCredentials, saveCredentials } from './vault'

export interface Shelves {
  played: Album[]
  frequent: Album[]
  random: Album[]
  /** Карусели ещё не пришли с сервера — показываются заготовки. */
  loaded: boolean
}

export interface CoverPalette {
  coverArt: string
  accent: string
  colors: string[]
  base: string
}

/** Откуда акцент: система (Windows, Mac), обложка играющего трека, готовая палитра или свой. */
export type { AccentMode } from '../core/colors'

export type { ThemeMode } from '../core/colors'
import { isPersonalStyle, personalStyle, isSurfacePalette, type PersonalStyle } from '../core/colors'

export type ShelfId = 'played' | 'recent' | 'starred' | 'frequent' | 'random'

export const SHELVES: ShelfId[] = ['played', 'recent', 'starred', 'frequent', 'random']

/** Кнопки справа в панели плеера, которые можно спрятать. */
export type PlayerButton = 'speed' | 'sleep' | 'mini' | 'lyrics' | 'queue'
export const PLAYER_BUTTONS: PlayerButton[] = ['speed', 'sleep', 'mini', 'lyrics', 'queue']

export interface Settings extends PersonalStyle {
  savedStyle?: PersonalStyle
  /** Очередь кончилась — дальше играет похожая музыка (как радио по последнему треку). */
  prepareQueue: boolean
  downloadLimitMB: number
  autoplaySimilar: boolean
  /** Скорость воспроизведения, 0,5–2×. */
  playbackRate: number
  /** Свои пресеты эквалайзера: название → усиления полос. */
  eqPresets: Record<string, number[]>
  /** Фон полноэкранного плеера: живые пятна цветов обложки, только размытая обложка или однотонный. */
  playerBackground: 'living' | 'blur' | 'solid'
  playerArtwork: 'record' | 'cover'
  visualizerStyle: 'bars' | 'wave'
  /** Масштаб всего интерфейса: 0,9 — мельче, 1,25 — крупнее. */
  uiScale: number
  density: 'comfortable' | 'compact'
  /** Ширина обложки в сетках альбомов, точки. */
  cardSize: number
  /** Полки главной в выбранном порядке; не попавшие в список скрыты. */
  homeShelves: ShelfId[]
  /** Разделы бокового меню, которые человек скрыл. */
  hiddenSections: string[]
  /** Кнопки панели плеера, которые человек скрыл. */
  hiddenPlayerButtons: PlayerButton[]
  /** Текст песни: размер (1 — обычный) и выравнивание строк. */
  lyricsScale: number
  lyricsAlign: 'left' | 'center'
  /** Шрифт интерфейса: системный или скруглённый (SF Rounded — только на Mac). */
  fontStyle: 'system' | 'rounded'
  /** Искать текст в LRCLIB, если у Navidrome его нет: названия треков уходят стороннему сервису. */
  lrclib: boolean
  /** Закрытие окна сворачивает в трей (Windows, Linux), музыка играет дальше. */
  closeToTray: boolean
  /** Сочетания клавиш, которые работают и когда окно не в фокусе. */
  globalShortcuts: boolean
  /** Полосы спектра под обложкой в полноэкранном плеере. */
  visualizer: boolean
  /** Показывать текущий трек в Discord через встроенное приложение. */
  discord: boolean
  quality: StreamQuality
  replayGain: ReplayGainMode
  fadeSeconds: number
  eq: EqSettings
  volume: number
  language: Language
}

/** Что открыто в основной области окна. */
export type View =
  | { kind: 'home' }
  | { kind: 'year' }
  | { kind: 'local'; albums?: boolean }
  | { kind: 'downloads' }
  | { kind: 'albums' }
  | { kind: 'album'; album: Album }
  | { kind: 'deviceAlbum'; album: Album }
  | { kind: 'artists' }
  | { kind: 'artist'; artist: Artist }
  | { kind: 'playlists' }
  | { kind: 'genres' }
  | { kind: 'genre'; genre: string }
  | { kind: 'radio' }
  /** Редактор умного плейлиста: без id — новый. */
  | { kind: 'smart'; id?: string }
  | { kind: 'playlist'; playlist: Playlist; focusTrack?: PlaylistTrack }
  | { kind: 'favorites' }
  | { kind: 'search' }

interface SavedPlaylist { playlist: Playlist; songs: Song[] }
interface DeviceCollection { favorites: string[]; lists: Record<string, SavedPlaylist>; albums?: SavedDeviceAlbum[] }
const deviceRepository = new AccountRepository(localStorage, 'device')
interface AlbumCheck { checkedAt?: number; added: string[]; failed?: boolean }

export interface SearchResults {
  nextPage?: { songs: number; albums: number; artists: number }
  status?: 'loading' | 'failed'
  query: string
  songs: Song[]
  albums: Album[]
  artists: Artist[]
}

export interface State {
  status: 'connecting' | 'signed-out' | 'ready'
  client?: NavidromeClient
  /** Сервер сохранён, но сейчас недоступен: работаем с тем, что есть на диске. */
  offline: boolean
  /** Человек пользуется только своей музыкой, сервер не подключён вовсе. */
  networkAvailable: boolean
  serverless: boolean
  error?: string
  notice?: string
  view: View
  history: View[]
  recapYear?: number
  confirmedRecapYear?: number
  recapCheck: 'checking' | 'unavailable' | 'closed'
  recent: Album[]
  newestSongs: Song[]
  newestCheckedAt?: number
  newestFailed?: boolean
  newestChecking?: boolean
  catalogCheckedAt?: number
  catalogRefresh: 'idle' | 'checking' | 'failed'
  /** Карусели главной: недавно слушал, часто слушаю, случайные. Недавно добавленные — это `recent`. */
  shelves: Shelves
  /** Цвета обложки текущего трека: живой фон плеера и акцент «из обложки». */
  palette?: CoverPalette
  albums: Album[]
  albumsComplete: boolean
  artists: Artist[]
  playlists: Playlist[]
  savedPlaylists: Record<string, SavedPlaylist>
  webTracks: Record<string, WebTrack>
  deviceCollection: DeviceCollection
  albumChecks: Record<string, AlbumCheck>
  /** Оценки, поставленные в этом сеансе: поверх userRating из списков, чтобы звёзды менялись сразу. */
  ratings: Record<string, number>
  genres: Genre[]
  genreAlbums: Record<string, Album[]>
  radio: RadioStation[]
  /** Страница исполнителя: популярные треки и сведения Last.fm. */
  artistExtras: Record<string, { top: Song[]; info: ArtistInfo }>
  albumNotes: Record<string, string>
  /** Какие плейлисты умные (собираются сервером по правилам); null — сервер не Navidrome. */
  smartIds: Set<string> | null
  /** Очередь с другого устройства, которую можно продолжить здесь. */
  remoteQueue?: RemoteQueue
  starred: Song[]
  starredAlbums?: Album[]
  starredIds: Set<string>
  /** Треки альбомов и плейлистов по их id; альбомы артиста — по id артиста. */
  songs: Record<string, Song[]>
  artistAlbums: Record<string, Album[]>
  search?: SearchResults
  /** Своя музыка из папки на компьютере. */
  local: Song[]
  musicFolder?: string
  /** Скачанные с сервера треки: id → путь к файлу. */
  downloads: Record<string, string>
  downloadedSongs: Song[]
  /** Обложки, лежащие рядом с загрузками: id обложки → файл на диске. */
  coverFiles: Record<string, string>
  downloading: Record<string, true>
  activeDownload?: Song
  downloadWait?: 'network' | 'space' | 'disabled'
  failedDownloads: string[]
  failedImportSources: string[]
  importing: boolean
  /** Над окном держат файлы из проводника. */
  dragging: boolean
  queue?: PlaybackQueue
  /** Меняется на каждую правку очереди: сама очередь мутабельна, и React иначе не заметит изменений. */
  queueVersion: number
  playing: boolean
  buffering: boolean
  position: number
  duration: number
  /** Когда плеер сам встанет на паузу: момент по таймеру сна или конец текущего трека. */
  sleepAt?: number
  sleepAtTrackEnd: boolean
  lyrics?: Lyrics
  /** Вышедшая версия: показывается предложением обновиться, пока человек его не закроет. */
  update?: platform.PendingUpdate
  settings: Settings
}

/** Текст песни: грузится по требованию, поэтому вместе с ним хранится и состояние загрузки. */
export interface Lyrics {
  songID: string
  state: 'loading' | 'ready' | 'failed'
  synced: boolean
  lines: LyricLine[]
}

const SETTINGS_KEY = 'nocturne.settings'
const QUEUE_KEY = 'nocturne.queue'
const SLEEP_FADE_SECONDS = 30
const SERVERLESS_KEY = 'nocturne.serverless'
const STARTED_KEY = 'nocturne.started'
const PAGE = 60

const defaultSettings: Settings = {
  prepareQueue: false,
  downloadLimitMB: 0,
  autoplaySimilar: true,
  playbackRate: 1,
  eqPresets: {},
  theme: 'dark',
  surfacePalette: 'original',
  highContrast: false,
  playerBackground: 'living',
  playerArtwork: 'record',
  visualizerStyle: 'bars',
  uiScale: 1,
  density: 'comfortable',
  cardSize: 176,
  homeShelves: [...SHELVES],
  hiddenSections: [],
  hiddenPlayerButtons: [],
  lyricsScale: 1,
  lyricsAlign: 'left',
  corners: 'normal',
  fontStyle: 'system',
  accentColor: '#f472b6',
  lrclib: false,
  closeToTray: false,
  globalShortcuts: true,
  visualizer: true,
  discord: false,
  accent: 'indigo',
  quality: 'mp3High',
  replayGain: 'off',
  fadeSeconds: 0,
  eq: { enabled: false, gains: [...EQ_PRESETS.flat!] },
  volume: 1,
  language: 'auto',
}

interface QueueSnapshot {
  queueState?: QueueState
  account: string
  natural: Song[]
  currentId?: string
  shuffle: boolean
  repeat: RepeatMode
  position: number
  /** Начало и отметка текущего прослушивания: перезапуск продолжает его, а не начинает новое. */
  startedAt?: number
  scrobbled?: boolean
  listening?: ListeningSession
}

/**
 * Маленький стор поверх useSyncExternalStore: состояние плеера живёт вне React,
 * потому что аудиодвижок обновляет позицию по нескольку раз в секунду.
 */
interface DownloadJob { failed?: boolean; song: Song; quality: StreamQuality; automatic: boolean; playlistOnly?: boolean }
type Catalog = Pick<State, 'newestSongs' | 'newestCheckedAt' | 'recent' | 'catalogCheckedAt' | 'shelves' | 'albums' | 'artists' | 'playlists' | 'starred' | 'starredAlbums' | 'songs' | 'artistAlbums' | 'genres'>

class Store {
  private epoch = new SessionEpoch()
  private connectAttempt = 0
  private deferredResume?: { entry: Entry; position: number }
  private currentSource?: { entryId: string; source: string }
  private loadAttempt = 0
  private listening?: ListeningSession
  private readonly historyLog = new ListeningHistory()
  private flushing = false
  private runningDownloads = false
  private repairingDownload?: string
  private measuredCopies = new Map<string, platform.DownloadedTrack>()
  private readonly playbackTrace = new PlaybackTrace()
  private streamDurations = new Map<string, [string, number]>()
  private diskDownloads: platform.DownloadedTrack[] = []
  private viewListeners = new Set<() => void>()
  private transportListeners = new Set<() => void>()
  private transport = { position: 0, duration: 0 }
  private viewState?: State
  private catalogTimer?: ReturnType<typeof setTimeout>
  private catalogRequest?: Promise<void>
  private favoriteAlbumRevision = 0
  private pendingFavoriteAlbums = new Set<string>()
  private albumRevision = 0
  private albumPage?: object
  private collectionRequests = new Map<string, object>()
  private playlistWrites = new Map<string, Promise<boolean>>()
  private searchRevision = 0
  private searchIds = new Set<string>()
  artistFilter = ''

  private repository(account = this.queueOwner) { return account ? new AccountRepository(localStorage, account) : undefined }

  private activate(client?: NavidromeClient) {
    this.saveQueue()
    this.persistCatalog()
    clearTimeout(this.catalogTimer)
    this.epoch.next()
    this.catalogRequest = undefined
    this.pendingFavoriteAlbums.clear()
    this.albumRevision += 1
    this.albumPage = undefined
    this.collectionRequests.clear()
    this.newestRequest = undefined
    this.newestAttempt = 0
    this.playlistWrites.clear()
    this.artistFilter = ''
    clearTimeout(this.queueSyncTimer)
    this.historyLog.finish()
    this.engine.reset()
    this.deferredResume = undefined
    this.currentSource = undefined
    this.listening = undefined
    this.palettes.clear()
    this.measuredCopies.clear()
    this.streamDurations = new Map(client ? this.repository(client.credentials.account)?.read<[string, [string, number]][]>('streamDurations') ?? [] : [])
    this.diskDownloads = []
    this.patch({ client, serverless: !client, queue: undefined, remoteQueue: undefined, palette: undefined, lyrics: undefined,
      position: 0, duration: 0, songs: {}, artistAlbums: {}, artistExtras: {}, albumNotes: {}, genreAlbums: {},
      albums: [], albumsComplete: false, artists: [], playlists: [], genres: [], ratings: {}, smartIds: new Set(),
      recent: [], newestSongs: [], newestCheckedAt: undefined, newestFailed: false, newestChecking: false, catalogCheckedAt: undefined, catalogRefresh: 'idle', shelves: { played: [], frequent: [], random: [], loaded: false }, starred: [], starredAlbums: undefined, starredIds: new Set(),
      downloads: {}, downloadedSongs: [], coverFiles: {}, downloading: {}, failedDownloads: [], downloadWait: undefined, activeDownload: undefined, search: undefined })
    const device = deviceRepository.read<DeviceCollection>('localCollections') ?? { favorites: [], lists: {} }
    const yearLists = this.repository()?.read<DeviceCollection['lists']>('yearLists') ?? {}
    this.patch({
      deviceCollection: { ...device, lists: { ...device.lists, ...yearLists } },
      savedPlaylists: this.repository()?.read<Record<string, SavedPlaylist>>('savedPlaylists') ?? {},
      albumChecks: this.repository()?.read<Record<string, AlbumCheck>>('albumChecks') ?? {},
    })
    const catalog = this.repository()?.read<Catalog>('catalog')
    if (catalog) this.patch({ ...catalog, starredIds: new Set(catalog.starred.map((song) => song.id)) })
    // У старых сборок отметка бралась с часов компьютера и могла опережать сервер.
    this.seenQueue = this.repository()?.read<Pick<RemoteQueue, 'changed' | 'acknowledgement'>>('queueSeen')
    this.remoteCheckedAt = -Infinity
    this.remoteReading = undefined
    this.writingQueue = undefined
    this.queueRetryDelay = 4000
  }

  private persistCatalog() {
    const { recent, shelves, albums, artists, playlists, starred, starredAlbums, songs, artistAlbums, genres } = this.state
    this.repository()?.write('catalog', { recent, newestSongs: this.state.newestSongs, newestCheckedAt: this.state.newestCheckedAt, catalogCheckedAt: this.state.catalogCheckedAt, shelves, albums, artists, playlists, starred, starredAlbums,
      songs: Object.fromEntries(Object.entries(songs).slice(-200)), artistAlbums, genres })
  }

  private state: State = {
    status: 'connecting',
    offline: false,
    networkAvailable: navigator.onLine,
    serverless: false,
    view: { kind: 'home' },
    history: [],
    recapYear: recapSeasonYear(),
    recapCheck: 'checking',
    recent: [],
    newestSongs: [],
    catalogRefresh: 'idle',
    shelves: { played: [], frequent: [], random: [], loaded: false },
    albums: [],
    albumsComplete: false,
    artists: [],
    playlists: [],
    savedPlaylists: {},
    webTracks: deviceRepository.read<Record<string, WebTrack>>('webTracks') ?? {},
    deviceCollection: deviceRepository.read<DeviceCollection>('localCollections') ?? { favorites: [], lists: {} },
    albumChecks: {},
    ratings: {},
    genres: [],
    genreAlbums: {},
    radio: [],
    smartIds: new Set(),
    artistExtras: {},
    albumNotes: {},
    starred: [],
    starredIds: new Set(),
    songs: {},
    artistAlbums: {},
    local: [],
    downloads: {},
    downloadedSongs: [],
    coverFiles: {},
    downloading: {},
    failedDownloads: [],
    failedImportSources: [],
    importing: false,
    dragging: false,
    queueVersion: 0,
    playing: false,
    buffering: false,
    position: 0,
    duration: 0,
    sleepAtTrackEnd: false,
    settings: readSettings(),
  }

  private listeners = new Set<() => void>()
  private engine = new AudioEngine()
  deviceLibrary = indexDeviceAlbums(this.state.deviceCollection.albums ?? [], this.state.local)
  private webCopies = new Map<string, platform.DownloadedTrack>()
  private webDownloadTasks = new Set<string>()
  private webRevision = 0
  private localPaths = new Map<string, string>()
  /** Время начала прослушивания: по нему отправляется отметка, как требует протокол. */
  private startedAt = 0
  private scrobbled = false
  private lastSavedSecond = -1
  private sleepTimer?: ReturnType<typeof setTimeout>

  constructor() {
    this.engine.onEvent = (event, position, mediaError) => this.playbackTrace.record(event, {position, mediaError})
    this.engine.onContext = context => this.playbackTrace.record('audio-context', {context})
    navigator.mediaDevices?.addEventListener?.('devicechange', () => this.playbackTrace.record('output-devices'))
    this.engine.onNaturalEnd = (song, url, seconds) => {
      if (!this.state.client || isLocalId(song.id) || isRadio(song) || new URL(url).searchParams.get('format') !== 'raw') return
      const version = recordVersion(song)
      if (!version) return
      this.streamDurations.delete(song.id)
      if (this.streamDurations.size >= 5000) this.streamDurations.delete(this.streamDurations.keys().next().value!)
      this.streamDurations.set(song.id, [version, seconds])
      this.repository()?.write('streamDurations', [...this.streamDurations])
      this.patch({queueVersion: this.state.queueVersion + 1})
    }
    this.engine.onEnded = () => void this.advance(true)
    // Кроссфейд или стык без паузы: следующий трек уже звучит, очередь догоняет его.
    this.engine.onAdvance = () => void this.advance(true)
    this.engine.canAdvance = (songID) => {
      const queue = this.state.queue
      if (!queue || this.state.sleepAtTrackEnd) return false
      const next = queue.nextPosition(true)
      return next !== null && queue.items[next]?.song.id === songID
    }
    this.engine.onTimeUpdate = (position, duration) => {
      this.historyLog.sample(position, duration, this.engine.playing && !this.state.buffering, this.state.settings.playbackRate)
      this.patch({ position, duration })
      // Прослушивание засчитывается после половины трека или четырёх минут — как у Navidrome.
      if (!this.scrobbled && duration > 30 && position >= Math.min(duration / 2, 240)) void this.scrobble()
      // Позицию сохраняем раз в несколько секунд, чтобы после перезапуска продолжить с того же места.
      const second = Math.floor(position / 5)
      if (second !== this.lastSavedSecond) {
        this.lastSavedSecond = second
        this.saveQueue()
        // На сервер — реже: раз в полминуты хватает, чтобы продолжить на другом устройстве.
        if (second % 6 === 0) this.scheduleQueueSync(0)
      }
      updatePositionState(position, duration)
    }
    this.engine.onStateChange = (playing, buffering) => {
      this.historyLog.sample(this.engine.position, this.engine.duration, playing && !buffering, this.state.settings.playbackRate)
      this.patch({ playing, buffering })
      // Поставили на паузу — самое время сохранить место: дальше, скорее всего, другое устройство.
      if (!playing && !buffering) this.scheduleQueueSync(500)
      if ('mediaSession' in navigator) navigator.mediaSession.playbackState = playing ? 'playing' : 'paused'
    }
    this.engine.onError = (message) => {
      this.historyLog.sample(this.engine.position, this.engine.duration, false, this.state.settings.playbackRate)
      this.patch({ error: message })
    }
    window.addEventListener('pagehide', () => {
      this.historyLog.sample(this.engine.position, this.engine.duration, false, this.state.settings.playbackRate)
    })
    this.applySettings()
    if (platform.isDesktop()) setInterval(() => { void this.processDownloads(); void this.prepareOffline() }, 30_000)
    window.addEventListener('online', () => { this.patch({ networkAvailable: true }); void this.reconnect() })
    window.addEventListener('offline', () => this.patch({ networkAvailable: false }))
    this.installMediaKeys()
    // Вернулись к окну — может, за это время слушали на телефоне.
    if (typeof document !== 'undefined')
      document.addEventListener('visibilitychange', () => document.visibilityState === 'visible' && void this.checkRemoteQueue(true))
  }

  subscribe = (listener: () => void) => {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }

  subscribeView = (listener: () => void) => { this.viewListeners.add(listener); return () => this.viewListeners.delete(listener) }
  subscribeTransport = (listener: () => void) => { this.transportListeners.add(listener); return () => this.transportListeners.delete(listener) }
  transportSnapshot = () => this.transport
  viewSnapshot = () => this.viewState ?? this.state
  snapshot = () => this.state

  private patch(change: Partial<State>) {
    if (change.local || (change.deviceCollection && change.deviceCollection.albums !== this.state.deviceCollection.albums)) {
      this.deviceLibrary = indexDeviceAlbums(change.deviceCollection?.albums ?? this.state.deviceCollection.albums ?? [], change.local ?? this.state.local)
    }
    // Что считается доступным, меняется только вместе с диском или связью.
    if ('downloads' in change || 'local' in change || 'offline' in change || 'client' in change) this.availability = undefined
    this.state = { ...this.state, ...change }
    if ('position' in change || 'duration' in change) {
      this.transport = { position: this.state.position, duration: this.state.duration }
      this.transportListeners.forEach((listener) => listener())
    }
    if (Object.keys(change).some((key) => key !== 'position' && key !== 'duration')) {
      this.viewState = this.state
      this.viewListeners.forEach((listener) => listener())
    }
    if (['recent', 'newestSongs', 'catalogCheckedAt', 'shelves', 'albums', 'artists', 'playlists', 'starred', 'starredAlbums', 'songs', 'artistAlbums', 'genres'].some((key) => key in change)) {
      clearTimeout(this.catalogTimer)
      this.catalogTimer = setTimeout(() => this.persistCatalog(), 200)
    }
    this.listeners.forEach((listener) => listener())
  }

  private touchQueue() {
    this.patch({ queueVersion: this.state.queueVersion + 1 })
    this.saveQueue()
    this.scheduleQueueSync()
    // Очередь поменялась — следующим может оказаться другой трек: готовим именно его.
    void this.prepareNext()
  }

  // MARK: - Очередь на сервере

  private queueSyncTimer?: ReturnType<typeof setTimeout>
  private seenQueue?: Pick<RemoteQueue, 'changed' | 'acknowledgement'>
  private remoteCheckedAt = -Infinity
  private remoteReading?: Promise<void>
  private writingQueue?: NavidromeClient
  private queueRetryDelay = 4000

  private scheduleQueueSync(delay = 4000) {
    if (!this.state.client || !this.online || this.state.serverless || this.state.remoteQueue) return
    clearTimeout(this.queueSyncTimer)
    this.queueSyncTimer = setTimeout(() => void this.pushQueue(), delay)
  }

  private markQueueSynced({ changed, acknowledgement }: RemoteQueue) {
    if (!Number.isFinite(changed) || (this.seenQueue && changed < this.seenQueue.changed)) return
    this.seenQueue = { changed, acknowledgement }
    this.repository()?.write('queueSeen', this.seenQueue)
  }

  /** На сервер уходят только треки с сервера: свои файлы и радио другим устройствам не сыграть. */
  private async pushQueue() {
    const client = this.state.client
    if (!client || !this.online || this.state.remoteQueue) return
    if (this.writingQueue === client) return this.scheduleQueueSync(1000)
    const song = this.state.queue?.current?.song
    if (!song || isLocalId(song.id) || isRadio(song)) return
    await this.checkRemoteQueue()
    const { queue } = this.state
    if (!queue || this.state.client !== client || this.state.remoteQueue || !this.online) return
    if (this.writingQueue === client) return this.scheduleQueueSync(1000)
    const entries = queue.items.filter(({ song }) => !isLocalId(song.id) && !isRadio(song))
    const index = entries.findIndex((entry) => entry === queue.current)
    if (index < 0) return
    this.writingQueue = client
    try {
      await client.savePlayQueue(entries.map(({ song }) => song.id), entries[index]!.song.id, this.engine.position, index)
      if (this.state.client === client) {
        this.queueRetryDelay = 4000
        await this.checkRemoteQueue(true)
      }
    } catch (error) {
      // Трек на паузе не вызовет следующего таймера позиции. Повторяем запись после восстановления сети.
      if (this.state.client === client && error instanceof MusicError && error.kind === 'network') {
        this.scheduleQueueSync(this.queueRetryDelay)
        this.queueRetryDelay = Math.min(60_000, this.queueRetryDelay * 2)
      }
    } finally {
      if (this.writingQueue === client) this.writingQueue = undefined
    }
  }

  /**
   * Очередь, которую сохранило другое устройство позже нас, предлагается продолжить — не
   * подменяется молча: человек мог как раз слушать здесь что-то своё.
   */
  async checkRemoteQueue(force = false) {
    if (this.remoteReading) return this.remoteReading
    if (!this.state.client || !this.online || (!force && performance.now() - this.remoteCheckedAt < 15_000)) return
    const current = this.epoch.capture()
    this.remoteCheckedAt = performance.now()
    this.remoteReading = this.readRemoteQueue(this.state.client)
    try { await this.remoteReading } finally { if (current()) this.remoteReading = undefined }
  }

  private async readRemoteQueue(client: NavidromeClient) {
    const validSession = this.epoch.capture()
    try {
      const remote = await client.playQueue()
      if (!validSession() || !remote || !Number.isFinite(remote.changed)) return
      const seen = this.seenQueue
      if (seen && (remote.changed < seen.changed || (remote.changed === seen.changed && remote.acknowledgement === seen.acknowledgement))) return
      if (remote.changedBy === client.queueSender) return this.markQueueSynced(remote)
      const local = this.state.queue?.current?.song
      const entries = this.state.queue?.items.filter(({ song }) => !isLocalId(song.id) && !isRadio(song))
      const sameOrder = entries?.length === remote.songs.length && entries.every((entry, i) => entry.song.id === remote.songs[i]?.id)
      const sameOccurrence = remote.currentIndex === undefined || entries?.[remote.currentIndex] === this.state.queue?.current
      const sameSpot = sameOrder && sameOccurrence && local?.id === remote.currentId && Math.abs(this.engine.position - remote.position) < 10
      if (sameSpot) return this.markQueueSynced(remote)
      clearTimeout(this.queueSyncTimer)
      this.patch({ remoteQueue: remote })
    } catch {
      // Сервер без поддержки getPlayQueue или нет связи — предлагать нечего.
    }
  }

  async acceptRemoteQueue() {
    const remote = this.state.remoteQueue
    if (!remote) return
    this.patch({ remoteQueue: undefined })
    this.markQueueSynced(remote)
    const playable = remote.songs.filter((song) => this.isPlayable(song))
    if (!playable.length) return
    const selected = remote.currentIndex === undefined ? remote.songs.find((song) => song.id === remote.currentId) : remote.songs[remote.currentIndex]
    const index = Math.max(selected ? playable.indexOf(selected) : -1, 0)
    this.patch({ queue: new PlaybackQueue(playable, index, false) })
    this.touchQueue()
    await this.startCurrent(true, playable[index] === selected ? remote.position : 0)
  }

  dismissRemoteQueue() {
    const remote = this.state.remoteQueue
    if (remote) this.markQueueSynced(remote)
    this.patch({ remoteQueue: undefined })
  }

  // MARK: - Подключение

  private restoring?: Promise<void>

  restore() {
    this.restoring ??= this.restoreSession().finally(() => { this.restoring = undefined })
    return this.restoring
  }

  private async restoreSession() {
    const saved = await loadCredentials()
    if (!saved) {
      const previous = hasSavedAccount() || localStorage.getItem(STARTED_KEY) || localStorage.getItem(SERVERLESS_KEY)
        || deviceRepository.read('localCollections') || Object.keys(this.state.webTracks).length
      if (previous || (await platform.localLibrary().catch(() => undefined))?.tracks.length) await this.useOnDevice()
      else this.patch({ status: 'signed-out' })
      return
    }
    let client: NavidromeClient
    try {
      client = new NavidromeClient(new Credentials(saved.server, saved.username, saved.password))
    } catch {
      return this.useOnDevice()
    }
    localStorage.setItem(STARTED_KEY, '1')
    // Недоступный сервер — не повод выкидывать на экран входа: работаем с тем, что на диске.
    this.activate(client)
    this.patch({ status: 'ready' })
    await this.loadOnDisk()
    await this.restoreQueue()
    await this.reconnect()
    void this.checkRemoteQueue()
  }

  /**
   * Новая версия приложения. Сама по себе проверка молчит: не вышла или сервер обновлений
   * недоступен — человеку об этом знать незачем, он не просил. По кнопке (manual) — отвечает.
   */
  async checkForUpdate(manual = false) {
    try {
      const update = await platform.checkForUpdate()
      if (update) this.patch({ update })
      else if (manual) this.showNotice(t('Установлена последняя версия'))
    } catch (error) {
      // Сервер обновлений недоступен — приложение от этого работать не перестаёт.
      if (manual) this.patch({ error: `${t('Не удалось проверить обновления.')} ${String(error)}` })
    }
  }

  async installUpdate() {
    const update = this.state.update
    if (!update) return
    this.showNotice(t('Загружаю обновление…'))
    try {
      await update.install()
    } catch (error) {
      // Причину показываем рядом: без неё «не удалось» не говорит ничего ни человеку, ни отчёту.
      this.patch({ update: undefined, error: `${t('Не удалось установить обновление.')} ${String(error)}` })
    }
  }

  dismissUpdate() {
    this.patch({ update: undefined })
  }

  /** Проверяет связь с сервером; при успехе подтягивает библиотеку и досылает отметки. */
  async reconnect() {
    const current = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (current()) this.patch(change) }
    const client = this.state.client
    if (!client) return
    try {
      await client.ping()
      if (!current()) return
      commit({ offline: false })
      await this.refresh()
      if (!current()) return
      void this.flushScrobbles()
      void this.processDownloads()
    } catch (error) {
      if (error instanceof MusicError && error.kind === 'auth') commit({ error: error.message })
      else commit({ offline: true })
    }
  }

  async connect(server: string, username: string, password: string, signal?: AbortSignal) {
    const attempt = ++this.connectAttempt
    const pending = () => !signal?.aborted && attempt === this.connectAttempt
    try {
      const client = new NavidromeClient(new Credentials(server, username, password))
      await client.ping(signal)
      if (!pending()) return
      if (!await saveCredentials(client.credentials.account, { server, username, password }, pending)) return
      localStorage.setItem(STARTED_KEY, '1')
      localStorage.removeItem(SERVERLESS_KEY)
      this.activate(client)
      const current = this.epoch.capture()
      this.patch({ status: 'ready', offline: false, error: undefined, view: { kind: 'home' }, history: [] })
      await this.loadOnDisk()
      if (!current()) return
      await this.restoreQueue()
      if (!current()) return
      await this.refresh()
      if (!current()) return
      void this.flushScrobbles()
      void this.processDownloads()
    } catch (error) {
      if (pending()) return error instanceof MusicError ? error.message : t('Не удалось подключиться.')
    }
  }

  /** Режим без сервера: только своя музыка с этого компьютера. */
  async useOnDevice() {
    localStorage.setItem(STARTED_KEY, '1')
    this.activate()
    this.patch({ status: 'ready', offline: false, error: undefined, view: { kind: 'home' }, history: [] })
    await this.loadOnDisk()
    await this.restoreQueue()
  }

  async disconnect() {
    this.connectAttempt += 1
    await forgetCredentials()
    localStorage.removeItem(QUEUE_KEY)
    await this.useOnDevice()
  }

  // MARK: - Навигация

  private recapGrant?: RecapGrant
  private recapRequest?: AbortController
  private recapTimer?: ReturnType<typeof setTimeout>

  private syncRecapHint() {
    // Календарь компьютера управляет только видимостью кнопки, никогда не доступом к данным.
    const recapYear = this.recapGrant?.year ?? recapSeasonYear()
    if (this.state.recapYear !== recapYear) this.patch({recapYear})
  }

  private expireRecap() {
    const hadOpenReport = this.state.view.kind === 'year' && this.state.confirmedRecapYear !== undefined
    clearTimeout(this.recapTimer)
    this.recapGrant = undefined
    const history = this.state.history.filter(view => view.kind !== 'year')
    const change: Partial<State> = {confirmedRecapYear: undefined, recapYear: recapSeasonYear(), history}
    if (hadOpenReport) change.view = history.pop() ?? {kind: 'home'}
    this.patch(change)
    if (change.view) void this.load(change.view)
  }

  async hasRecapAccess() {
    const grant = this.recapGrant
    if (!grant) return false
    const tick = await platform.recapTick().catch(() => undefined)
    if (grant !== this.recapGrant) return false
    const remaining = tick ? grant.remaining(tick) : 0
    if (remaining <= 0) {
      this.expireRecap()
      return false
    }
    // При пробуждении WebView может не получить focus. Локальная сверка не обращается в сеть.
    clearTimeout(this.recapTimer)
    this.recapTimer = setTimeout(() => { void this.hasRecapAccess() }, Math.min(remaining, 30_000))
    return true
  }

  async checkRecapTime() {
    const view = this.state.view
    if (view.kind !== 'year') return
    this.recapRequest?.abort()
    const request = new AbortController()
    this.recapRequest = request
    this.patch({recapCheck: 'checking', confirmedRecapYear: undefined})
    const active = () => this.state.view === view && this.recapRequest === request
    const timeout = setTimeout(() => request.abort(), 8000)
    try {
      if (await this.hasRecapAccess()) {
        if (active()) this.patch({confirmedRecapYear: this.recapGrant?.year})
        return
      }
      if (!active()) return
      const start = await platform.recapTick()
      if (!active()) return
      const serverTime = await fetchRecapTime(request.signal)
      const received = await platform.recapTick()
      if (!active()) return
      const grant = RecapGrant.fromResponse(serverTime, start, received)
      if (!grant) {
        this.patch({recapCheck: 'closed'})
        return
      }
      this.recapGrant = grant
      this.patch({confirmedRecapYear: grant.year, recapYear: grant.year})
      await this.hasRecapAccess()
    } catch {
      if (active()) this.patch({recapCheck: 'unavailable'})
    } finally {
      clearTimeout(timeout)
      if (this.recapRequest === request) this.recapRequest = undefined
    }
  }

  observeRecapSeason() {
    let timer: ReturnType<typeof setTimeout>
    const check = () => {
      clearTimeout(timer)
      this.syncRecapHint()
      void this.hasRecapAccess()
      const now = new Date()
      const midnight = new Date(now)
      midnight.setUTCHours(24, 0, 0, 0)
      timer = setTimeout(check, midnight.getTime() - now.getTime())
    }
    const freeze = () => {
      // У обычной вкладки нет системного таймера с учётом сна, при заморозке теряем подтверждение.
      if (!platform.isDesktop()) {
        this.recapRequest?.abort()
        if (this.recapGrant) this.expireRecap()
      }
    }
    check()
    window.addEventListener('focus', check)
    window.addEventListener('pageshow', check)
    window.addEventListener('pagehide', freeze)
    document.addEventListener('freeze', freeze)
    document.addEventListener('visibilitychange', check)
    return () => {
      clearTimeout(timer)
      clearTimeout(this.recapTimer)
      window.removeEventListener('focus', check)
      window.removeEventListener('pageshow', check)
      window.removeEventListener('pagehide', freeze)
      document.removeEventListener('freeze', freeze)
      document.removeEventListener('visibilitychange', check)
    }
  }

  open(view: View) {
    this.syncRecapHint()
    if (view.kind === 'year' && this.state.recapYear === undefined) return
    this.patch({ view, history: [...this.state.history, this.state.view].slice(-30) })
    void this.load(view)
  }

  /** Разделы бокового меню открываются заново, без истории «назад». */
  section(view: View) {
    this.syncRecapHint()
    if (view.kind === 'year' && this.state.recapYear === undefined) return
    this.patch({ view: { ...view }, history: [] })
    void this.load(view)
  }

  back() {
    const history = this.state.history.filter(view => view.kind !== 'year' || this.recapGrant)
    const view = history.pop()
    if (view) {
      this.patch({ view, history })
      void this.load(view)
    }
  }

  showLocalAlbums(albums: boolean) {
    if (this.state.view.kind === 'local') this.patch({ view: { kind: 'local', albums } })
  }

  private get online() {
    return !!this.state.client && !this.state.offline
  }

  private async load(view: View) {
    if (view.kind === 'year') return this.checkRecapTime()
    this.recapRequest?.abort()
    const current = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (current()) this.patch(change) }
    if (view.kind === 'local' || view.kind === 'downloads') return void this.loadOnDisk()
    const client = this.state.client
    if (!client || !this.online) return
    if (view.kind === 'home') return this.refresh()
    try {
      switch (view.kind) {
        case 'album':
          // Кэш нужен без сети; на сервере в старом альбоме уже могут быть новые треки.
          await this.checkAlbum(view.album.id)
          if (this.state.albumNotes[view.album.id] === undefined) {
            const notes = await client.albumNotes(view.album.id).catch(() => undefined)
            commit({ albumNotes: { ...this.state.albumNotes, [view.album.id]: notes ?? '' } })
          }
          break
        case 'playlist':
          if (!view.playlist.device) await this.readPlaylist(view.playlist)
          break
        case 'artist':
          {
            const { albums } = await client.artist(view.artist.id)
            commit({ artistAlbums: { ...this.state.artistAlbums, [view.artist.id]: albums } })
          }
          if (!this.state.artistExtras[view.artist.id]) {
            // Last.fm может быть не настроен на сервере — тогда страница просто без этих блоков.
            const [top, info] = await Promise.all([
              client.topSongs(view.artist.name).catch(() => []),
              client.artistInfo(view.artist.id).catch(() => ({})),
            ])
            commit({ artistExtras: { ...this.state.artistExtras, [view.artist.id]: { top, info } } })
          }
          break
        case 'albums':
          if (!this.state.albums.length) await this.moreAlbums()
          break
        case 'artists':
          commit({ artists: await client.artists() })
          break
        case 'playlists':
          commit({ playlists: await client.playlists() })
          break
        case 'genres':
          commit({ genres: await client.genres() })
          break
        case 'genre':
          commit({ genreAlbums: { ...this.state.genreAlbums, [view.genre]: await client.albumsByGenre(view.genre) } })
          break
        case 'radio':
          commit({ radio: await client.radioStations() })
          break
        default:
          break
      }
    } catch (error) {
      commit({ error: error instanceof MusicError ? error.message : t('Не удалось загрузить раздел.') })
    }
  }

  async checkAlbum(id: string, propagateFailure = false) {
    const client = this.state.client
    if (!client || !this.online) return
    const key = 'album:' + id
    const request = {}
    this.collectionRequests.set(key, request)
    try {
      const songs = await client.albumSongs(id)
      if (this.collectionRequests.get(key) !== request) return
      const previous = this.state.songs[id]
      const known = new Set(previous?.map((song) => song.id))
      const added = previous ? [...new Set(songs.filter((song) => !known.has(song.id)).map((song) => song.id))] : []
      this.putSongs(id, songs)
      const albumChecks = { ...this.state.albumChecks, [id]: { checkedAt: Date.now(), added } }
      this.repository()?.write('albumChecks', albumChecks)
      this.patch({ albumChecks })
    } catch (error) {
      if (this.collectionRequests.get(key) !== request) return
      this.patch({ albumChecks: { ...this.state.albumChecks, [id]: { ...this.state.albumChecks[id], added: [], failed: true } },
        error: error instanceof Error ? error.message : t('Не удалось загрузить раздел.') })
      if (propagateFailure) throw error
    } finally {
      if (this.collectionRequests.get(key) === request) this.collectionRequests.delete(key)
    }
  }

  private async readPlaylist(playlist: Playlist) {
    const client = this.state.client
    if (!client || !this.online) return
    const key = 'playlist:' + playlist.id
    const request = {}
    this.collectionRequests.set(key, request)
    try {
      const songs = await client.playlistSongs(playlist.id)
      if (this.collectionRequests.get(key) !== request) return
      this.putSongs(playlist.id, songs)
      if (this.state.savedPlaylists[playlist.id]) this.savePlaylist(playlist, songs)
    } finally {
      if (this.collectionRequests.get(key) === request) this.collectionRequests.delete(key)
    }
  }

  savePlaylist(playlist: Playlist, songs: Song[]) {
    const savedPlaylists = { ...this.state.savedPlaylists, [playlist.id]: { playlist, songs } }
    if (!this.repository()?.write('savedPlaylists', savedPlaylists)) return this.patch({ error: t('Не удалось сохранить плейлист на устройстве.') })
    this.patch({ savedPlaylists })
    this.trimPlaylistDownloads()
    void this.download(songs.filter((song) => !this.state.downloads[song.id]), false, true)
  }

  unpinPlaylist(id: string) {
    const { [id]: _removed, ...savedPlaylists } = this.state.savedPlaylists
    if (!this.repository()?.write('savedPlaylists', savedPlaylists)) return this.patch({ error: t('Не удалось сохранить плейлист на устройстве.') })
    // Файл мог быть скачан вручную или использоваться другой подборкой.
    this.patch({ savedPlaylists })
    this.trimPlaylistDownloads()
  }

  private trimPlaylistDownloads() {
    const repository = this.repository()!
    const protectedIds = this.protectedDownloads()
    const previous = repository.read<DownloadJob[]>('downloads') ?? []
    const jobs = previous.filter((job) => !job.playlistOnly || protectedIds.has(job.song.id))
    if (jobs.length !== previous.length && repository.write('downloads', jobs))
      this.patch({ downloading: Object.fromEntries(jobs.map((job) => [job.song.id, true as const])) })
  }

  private async syncSavedPlaylists() {
    const client = this.state.client
    for (const item of Object.values(this.state.savedPlaylists)) {
      if (this.state.client !== client || !this.online) return
      if (!this.state.savedPlaylists[item.playlist.id]) continue
      if (this.state.view.kind === 'playlist' && this.state.view.playlist.id === item.playlist.id) continue
      await this.readPlaylist(this.state.playlists.find((p) => p.id === item.playlist.id) ?? item.playlist).catch(() => {})
    }
  }

  private putSongs(id: string, songs: Song[]) {
    this.patch({ songs: { ...this.state.songs, [id]: songs } })
  }

  // MARK: - Библиотека сервера

  private newestRequest?: Promise<void>
  private newestAttempt = 0

  async refresh(forceRecent = false) {
    const client = this.state.client
    if (!client) return
    const current = this.epoch.capture()
    if (this.state.settings.homeShelves.includes('recent') && !this.newestRequest &&
        (forceRecent || Date.now() - Math.max(this.state.newestCheckedAt ?? 0, this.newestAttempt) > 5 * 60_000)) {
      this.newestAttempt = Date.now()
      this.patch({ newestChecking: true })
      this.newestRequest = client.recentlyAddedSongs(current).then((newestSongs) => {
        if (current()) this.patch({ newestSongs, newestCheckedAt: Date.now(), newestFailed: false })
      }).catch(() => { if (current()) this.patch({ newestFailed: true }) })
        .finally(() => { if (current()) { this.newestRequest = undefined; this.patch({ newestChecking: false }) } })
    }
    if (this.catalogRequest) return this.catalogRequest
    this.patch({ catalogRefresh: 'checking' })
    this.catalogRequest = this.refreshCatalog(client, current)
    try {
      await this.catalogRequest
    } finally {
      if (current()) this.catalogRequest = undefined
    }
  }

  private async refreshCatalog(client: NavidromeClient, current: () => boolean) {
    const commit = (change: Partial<State>) => { if (current()) this.patch(change) }
    const optional = async (request: Promise<Album[]>, shelf: 'played' | 'frequent' | 'random') => {
      try { const albums = await request; if (current()) commit({ shelves: { ...this.state.shelves, [shelf]: albums, loaded: true } }) } catch { /* Старая полка остаётся доступной. */ }
    }
    void client.playlists().then((playlists) => commit({ playlists })).catch(() => {})
    void this.loadSmartIds()
    void optional(client.albums('recent', 0, 24), 'played')
    void optional(client.albums('frequent', 0, 24), 'frequent')
    void optional(client.albums('random', 0, 24), 'random')
    const favoriteRevision = this.favoriteAlbumRevision
    void client.starred().then((starred) => commit({
      starred: starred.songs, starredIds: new Set(starred.songs.map((song) => song.id)),
      ...(favoriteRevision === this.favoriteAlbumRevision ? { starredAlbums: starred.albums } : {}),
    })).catch(() => {})
    try {
      const recent = await client.albums('newest', 0, 24)
      if (!current()) return
      commit({ recent, offline: false, error: undefined })
      // На главной с одним альбомом обновляется и его треклист: один и тот же ID ничего не говорит о новых записях.
      const view = this.state.view
      const homeAlbum = view.kind === 'home' && recent.length === 1 && this.state.settings.homeShelves.includes('recent')
        ? recent[0] : undefined
      await Promise.all([
        this.refreshAlbums(),
        this.syncSavedPlaylists(),
        homeAlbum && this.checkAlbum(homeAlbum.id, true),
        view.kind !== 'home' && this.load(view),
        view.kind === 'search' && this.state.search ? this.search(this.state.search.query) : undefined,
      ])
      commit({ catalogCheckedAt: Date.now(), catalogRefresh: 'idle' })
    } catch (error) {
      commit({ catalogRefresh: 'failed' })
      if (error instanceof MusicError && error.kind === 'auth') commit({ error: error.message })
      else if (error instanceof MusicError && error.kind === 'network') commit({ offline: true })
      else commit({ error: error instanceof Error ? error.message : t('Не удалось загрузить раздел.') })
    }
  }

  /** «Случайные альбомы» — новая подборка по кнопке, остальные карусели не трогаем. */
  async shuffleShelf() {
    const validSession = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (validSession()) this.patch(change) }
    const client = this.state.client
    if (!client || !this.online) return
    try {
      const random = await client.albums('random', 0, 24)
      commit({ shelves: { ...this.state.shelves, random } })
    } catch {
      // Подборка останется прежней — не беда.
    }
  }

  /** Альбом с карточки целиком, не открывая его страницу: кнопка «играть» поверх обложки. */
  async playAlbum(album: Album, shuffle = false) {
    const validSession = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (validSession()) this.patch(change) }
    const client = this.state.client
    let songs = this.state.songs[album.id]
    if (client && this.online) {
      try {
        songs = await client.albumSongs(album.id)
        if (validSession()) this.putSongs(album.id, songs)
      } catch (error) {
        return commit({ error: error instanceof MusicError ? error.message : t('Не удалось загрузить раздел.') })
      }
    }
    if (!songs?.length) return
    if (!validSession()) return
    const playable = songs.filter((song) => this.isPlayable(song))
    if (playable.length) await this.play(playable, shuffle ? Math.floor(Math.random() * playable.length) : 0, shuffle)
  }

  /** Все альбомы по алфавиту, порциями: большие библиотеки иначе грузились бы минуту. */
  async moreAlbums() {
    const current = this.epoch.capture()
    const client = this.state.client
    if (!client || this.albumPage || this.state.albumsComplete || !this.online) return
    const request = this.albumPage = {}
    const revision = this.albumRevision
    try {
      const page = await client.albums('alphabeticalByName', this.state.albums.length, PAGE)
      if (current() && revision === this.albumRevision)
        this.patch({ albums: [...this.state.albums, ...page], albumsComplete: page.length < PAGE })
    } catch (error) {
      if (current() && revision === this.albumRevision)
        this.patch({ error: error instanceof Error ? error.message : t('Не удалось загрузить раздел.') })
    } finally {
      if (this.albumPage === request) this.albumPage = undefined
    }
  }

  private async refreshAlbums() {
    const client = this.state.client
    const count = this.state.albums.length
    if (!client || !count) return
    const current = this.epoch.capture()
    const revision = ++this.albumRevision
    const request = this.albumPage = {}
    const albums: Album[] = []
    try {
      let complete = false
      // Offset старого списка после добавления альбома уже неверен. Заменяем весь загруженный
      // префикс одним обновлением, а до успеха оставляем старый каталог доступным.
      while (albums.length < count && !complete) {
        const page = await client.albums('alphabeticalByName', albums.length, PAGE)
        if (!current() || revision !== this.albumRevision) return
        albums.push(...page)
        complete = page.length < PAGE
      }
      this.patch({ albums, albumsComplete: complete })
    } finally {
      if (this.albumPage === request) this.albumPage = undefined
    }
  }

  matchingFiles(query: string) {
    const needle = query.trim().toLocaleLowerCase()
    return [...this.state.local, ...this.state.downloadedSongs].filter((song) =>
      [song.title, song.artist, song.album].some((field) => field?.toLocaleLowerCase().includes(needle)))
  }

  matchingDeviceAlbums(query: string) {
    const text = query.trim().toLocaleLowerCase()
    if (!text) return []
    const words = text.split(/\s+/)
    return [...this.deviceLibrary.albums.values()].map(group => group.album)
      .filter(album => words.every(word => album.name.toLocaleLowerCase().includes(word)))
  }

  visiblePlaylists() {
    const remote = this.state.offline ? Object.values(this.state.savedPlaylists).map((item) => item.playlist) : this.state.playlists
    return [...remote, ...Object.values(this.state.deviceCollection.lists).map((item) => item.playlist)]
  }

  private writeDeviceCollection(change: Partial<DeviceCollection>) {
    const deviceCollection = { ...this.state.deviceCollection, ...change }
    const lists = Object.fromEntries(Object.entries(deviceCollection.lists).filter(([id]) => !id.startsWith('year-account:')))
    if (!deviceRepository.write('localCollections', { ...deviceCollection, lists })) {
      this.patch({ error: t('Не удалось сохранить коллекцию на устройстве.') })
      return false
    }
    this.patch({ deviceCollection })
    return true
  }

  private writeDevicePlaylist(playlist: Playlist, songs: Song[]) {
    const stored = { playlist: { ...playlist, songCount: songs.length }, songs }
    const lists = { ...this.state.deviceCollection.lists, [playlist.id]: stored }
    return playlist.id.startsWith('year-account:') ? this.writeYearLists(lists) : this.writeDeviceCollection({ lists })
  }

  private writeYearLists(lists: DeviceCollection['lists']) {
    const scoped = Object.fromEntries(Object.entries(lists).filter(([id]) => id.startsWith('year-account:')))
    if (!this.repository()?.write('yearLists', scoped)) {
      this.patch({ error: t('Не удалось сохранить плейлист на устройстве.') })
      return false
    }
    this.patch({ deviceCollection: { ...this.state.deviceCollection, lists } })
    return true
  }

  createDeviceAlbum(name: string, selected: ReadonlySet<string>) {
    const title = name.trim()
    const songIds = this.state.local.filter(song => selected.has(song.id)).map(song => song.id)
    if (!title || !songIds.length) return
    const album = { id: 'device-album:' + crypto.randomUUID(), name: title, songIds }
    if (this.writeDeviceCollection({ albums: [...(this.state.deviceCollection.albums ?? []), album] })) {
      return this.deviceLibrary.albums.get(album.id)?.album
    }
  }

  deleteDeviceAlbum(id: string) {
    const albums = this.state.deviceCollection.albums ?? []
    if (!albums.some(album => album.id === id)) return
    if (this.writeDeviceCollection({ albums: albums.filter(album => album.id !== id) })) {
      this.section({ kind: 'local', albums: true })
    }
  }

  isFavorite(song: Song) {
    return isLocalId(song.id) ? this.state.deviceCollection.favorites.includes(song.id) : this.state.starredIds.has(song.id)
  }

  async search(query: string, debounce = false, more = false) {
    const current = this.epoch.capture()
    const revision = ++this.searchRevision
    const valid = () => current() && this.searchRevision === revision
    const text = query.trim()
    if (!text) return this.patch({ search: undefined })
    const previous = more && this.state.search?.query === text ? this.state.search : undefined
    const offsets = previous?.nextPage
    if (more && !offsets) return
    if (!more) this.searchIds.clear()
    const onDisk = this.matchingFiles(text)
    const local = { query: text, songs: onDisk, albums: [], artists: [] }
    const client = this.state.client
    this.patch({ search: { ...previous ?? local, status: this.online ? 'loading' : undefined } })
    if (!client || !this.online) return
    if (debounce) {
      await new Promise((resolve) => setTimeout(resolve, 250))
      if (!valid()) return
    }
    try {
      const page = await client.search(text, offsets)
      if (!valid()) return
      const append = <T extends { id: string }>(known: T[], fresh: T[]) => {
        const ids = new Set(known.map((item) => item.id))
        return [...known, ...fresh.filter((item) => {
          if (ids.has(item.id)) return false
          ids.add(item.id)
          return true
        })]
      }
      const songs = append(previous?.songs ?? onDisk, page.songs)
      const artists = append(previous?.artists ?? [], page.artists)
      const albums = append(previous?.albums ?? [], page.albums)
      // Сервер вправе уменьшить размер страницы. Сравниваем только серверные ID, независимо от копий на диске.
      const before = this.searchIds.size
      for (const kind of ['songs', 'albums', 'artists'] as const) {
        for (const item of page[kind]) this.searchIds.add(kind + ':' + item.id)
      }
      const moreAvailable = this.searchIds.size > before
      const nextPage = moreAvailable ? {
        songs: (offsets?.songs ?? 0) + page.songs.length,
        albums: (offsets?.albums ?? 0) + page.albums.length,
        artists: (offsets?.artists ?? 0) + page.artists.length,
      } : undefined
      this.patch({ search: { query: text, songs, albums, artists, nextPage } })
    } catch {
      if (valid()) this.patch({ search: { ...previous ?? local, status: 'failed' } })
    }
  }

  async toggleAlbumStar(album: Album) {
    const { client, offline, starredAlbums } = this.state
    if (!client || offline || !starredAlbums || this.pendingFavoriteAlbums.has(album.id)) return
    const current = this.epoch.capture()
    const adding = !starredAlbums.some((item) => item.id === album.id)
    this.pendingFavoriteAlbums.add(album.id)
    try {
      await client.setStarred(album.id, adding, 'album')
      if (!current()) return
      this.favoriteAlbumRevision++
      const others = (this.state.starredAlbums ?? []).filter((item) => item.id !== album.id)
      this.patch({ starredAlbums: adding ? [album, ...others] : others })
    } catch {
      if (current()) this.patch({ error: t('Не удалось изменить избранное.') })
    } finally {
      if (current()) this.pendingFavoriteAlbums.delete(album.id)
    }
  }

  async toggleStar(song: Song) {
    if (isLocalId(song.id)) {
      const current = this.state.deviceCollection.favorites
      this.writeDeviceCollection({ favorites: current.includes(song.id) ? current.filter((id) => id !== song.id) : [...current, song.id] })
      return
    }
    const validSession = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (validSession()) this.patch(change) }
    const client = this.state.client
    if (!client || isLocalId(song.id) || isRadio(song)) return
    const starred = !this.state.starredIds.has(song.id)
    const ids = new Set(this.state.starredIds)
    if (starred) ids.add(song.id)
    else ids.delete(song.id)
    // Сразу отражаем в интерфейсе; если сервер откажет — вернём как было.
    commit({
      starredIds: ids,
      starred: starred ? [song, ...this.state.starred] : this.state.starred.filter((one) => one.id !== song.id),
    })
    try {
      await client.setStarred(song.id, starred)
    } catch {
      await this.refresh()
      commit({ error: t('Не удалось изменить избранное.') })
    }
  }

  /** Оценка звёздами сразу в интерфейсе; не дошла до сервера — возвращается прежняя. */
  async setRating(songs: Song[], rating: number) {
    const validSession = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (validSession()) this.patch(change) }
    const client = this.state.client
    const targets = songs.filter((song) => !isLocalId(song.id))
    if (!client || !targets.length) return
    const previous = { ...this.state.ratings }
    commit({ ratings: { ...this.state.ratings, ...Object.fromEntries(targets.map((song) => [song.id, rating])) } })
    try {
      await Promise.all(targets.map((song) => client.setRating(song.id, rating)))
    } catch {
      commit({ ratings: previous, error: t('Не удалось поставить оценку.') })
    }
  }

  /** Спектр для визуализатора; звуковой движок наружу не отдаётся. */
  get spectrum() {
    return {
      size: this.engine.spectrumSize,
      sampleRate: this.engine.sampleRate,
      read: (into: Uint8Array<ArrayBuffer>) => this.engine.readSpectrum(into),
    }
  }

  ratingOf(song: Song) {
    return this.state.ratings[song.id] ?? song.userRating ?? 0
  }

  /** Плейлист целиком — из меню в боковой панели, не открывая его. */
  async playPlaylist(playlist: Playlist, shuffle = false) {
    const validSession = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (validSession()) this.patch(change) }
    const client = this.state.client
    let songs = this.playlistContents(playlist.id)
    if (!playlist.device && client && this.online) {
      try {
        songs = await client.playlistSongs(playlist.id)
        if (validSession()) this.putSongs(playlist.id, songs)
      } catch (error) {
        return commit({ error: error instanceof MusicError ? error.message : t('Не удалось загрузить раздел.') })
      }
    }
    if (songs && !this.online) songs = songs.filter((song) => this.isPlayable(song))
    if (!songs?.length) return this.showNotice(t('В плейлисте пока нет треков'))
    if (!validSession()) return
    await this.play(songs, shuffle ? Math.floor(Math.random() * songs.length) : 0, shuffle, playlistTracks(playlist.id, songs))
  }

  /** Радиостанция играет как трек без длительности: обложки и отметок о прослушивании у неё нет. */
  async playRadio(station: RadioStation) {
    await this.play([{ id: `radio:${station.id}`, title: station.name, artist: t('Интернет-радио'), streamUrl: station.streamUrl }], 0)
  }

  /** «Микс по треку»: сам трек и похожие на него, как кнопка «Похожие» на телефоне. */
  async playMix(song: Song) {
    const validSession = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (validSession()) this.patch(change) }
    const client = this.state.client
    if (!client || !this.online) return
    try {
      const similar = await client.similarSongs(song.id)
      if (!similar.length) return this.showNotice(t('Похожих треков не нашлось'))
      if (!validSession()) return
    await this.play([song, ...similar.filter((one) => one.id !== song.id)], 0)
    } catch (error) {
      commit({ error: error instanceof MusicError ? error.message : t('Не удалось собрать микс.') })
    }
  }

  /** Перейти к альбому трека: сведений об альбоме у трека немного, остальное догрузит страница. */
  albumRoute(song: Song): Extract<View, { kind: 'album' | 'deviceAlbum' }> | undefined {
    if (isLocalId(song.id)) {
      const groups = this.deviceLibrary.bySong.get(song.id)
      const group = groups?.find(item => item.album.id === song.deviceAlbumId) ?? groups?.[0]
      return group ? { kind: 'deviceAlbum', album: group.album } : undefined
    }
    if (!song.albumId || isRadio(song) || song.streamUrl) return
    if (!this.online && !this.state.songs[song.albumId]?.length && !this.state.downloadedSongs.some(copy => copy.albumId === song.albumId)) return
    return { kind: 'album', album: { id: song.albumId, name: song.album ?? '', artist: song.artist, artistId: song.artistId, coverArt: song.coverArt } }
  }

  albumTag(song: Song) {
    // У старой сохранённой очереди или плейлиста в копии метаданных могло остаться имя папки.
    return (this.deviceLibrary.tracks.get(song.id) ?? song).album
  }

  openAlbumOf(song: Song) {
    const route = this.albumRoute(song)
    if (route) this.open(route)
  }

  openArtistOf(song: Song) {
    if (!song.artistId) return
    this.open({ kind: 'artist', artist: { id: song.artistId, name: song.artist ?? '' } })
  }

  // MARK: - Плейлисты

  private async playlistAction(id: string | undefined, failure: string,
    write: (client: NavidromeClient) => Promise<() => void>) {
    const client = this.state.client
    if (!client || !this.online) return false
    const current = this.epoch.capture()
    const run = async () => {
      if (!current()) return false
      try {
        const apply = await write(client)
        if (!current()) return false
        // Открытие списка могло получить старый состав до подтверждённой записи.
        if (id) this.collectionRequests.delete('playlist:' + id)
        apply()
        // Другой клиент мог тоже изменить подборку. Подтверждённая локальная правка
        // остаётся доступна, если повторно получить полный состав уже не удалось.
        const pinned = id ? this.state.savedPlaylists[id] : undefined
        if (pinned) await this.readPlaylist(pinned.playlist).catch(() => {})
        if (!current()) return false
        const playlists = await client.playlists().catch(() => undefined)
        if (playlists && current()) this.patch({ playlists })
        return current()
      } catch (error) {
        if (current()) this.patch({ error: error instanceof MusicError ? error.message : failure, notice: undefined })
        return false
      }
    }
    if (!id) return run()
    const previous = this.playlistWrites.get(id)
    const pending = previous ? previous.then(run) : run()
    this.playlistWrites.set(id, pending)
    try { return await pending }
    finally { if (this.playlistWrites.get(id) === pending) this.playlistWrites.delete(id) }
  }

  private playlistContents(id: string) {
    return this.state.deviceCollection.lists[id]?.songs ?? this.state.songs[id] ?? this.state.savedPlaylists[id]?.songs
  }

  private confirmedPlaylist(playlist: Playlist, songs: Song[]) {
    this.putSongs(playlist.id, songs)
    const pinned = this.state.savedPlaylists[playlist.id]
    if (pinned) this.savePlaylist({ ...pinned.playlist, songCount: songs.length }, songs)
  }

  private checkPlaylistPositions(id: string, shown: Song[]) {
    const current = this.playlistContents(id)
    if (current?.length !== shown.length || shown.some((song, i) => song.id !== current[i]?.id))
      throw new MusicError(t('Состав плейлиста изменился. Повтори действие.'))
  }

  async createPlaylist(name: string, songs: Song[] = [], device = !this.online || (songs.length > 0 && songs.every((song) => isLocalId(song.id)))) {
    const title = name.trim()
    if (!title) return
    if (device) {
      const local = songs.filter((song) => isLocalId(song.id))
      const playlist: Playlist = { id: 'device-list:' + crypto.randomUUID(), name: title, songCount: local.length, device: true }
      if (!this.writeDevicePlaylist(playlist, local)) return
      this.showNotice(t('Плейлист «{name}» создан', { name: title }))
      return playlist
    }
    const known = new Set(this.state.playlists.map((item) => item.id))
    let created: Playlist | undefined
    const ok = await this.playlistAction(undefined, t('Не удалось создать плейлист.'), async (client) => {
      const result = await client.createPlaylist(title, songs.filter((song) => !isLocalId(song.id)).map((song) => song.id))
      return () => { created = result; this.showNotice(t('Плейлист «{name}» создан', { name: title })) }
    })
    if (!ok) return
    if (created) return created
    // Старые серверы возвращают пустой успех. Не выбираем неоднозначную подборку по одному имени.
    const candidates = this.state.playlists.filter((item) => !known.has(item.id) && item.name === title)
    return candidates.length === 1 ? candidates[0] : undefined
  }

  async addToPlaylist(playlist: Playlist, songs: Song[]) {
    if (playlist.device) {
      const list = this.state.deviceCollection.lists[playlist.id]
      const local = playlist.id.startsWith('year-account:') ? songs.filter(song => !isRadio(song)) : songs.filter((song) => isLocalId(song.id))
      if (list && local.length && this.writeDevicePlaylist(list.playlist, [...list.songs, ...local]))
        this.showNotice(t('Добавлено в «{name}»: {n}', { name: playlist.name, n: local.length }))
      return
    }
    const added = songs.filter((song) => !isLocalId(song.id))
    if (!added.length) return
    await this.playlistAction(playlist.id, t('Не удалось добавить в плейлист.'), async (client) => {
      const before = this.playlistContents(playlist.id)
      await client.addToPlaylist(playlist.id, added.map((song) => song.id))
      return () => {
        if (before) this.confirmedPlaylist(playlist, [...before, ...added])
        this.showNotice(t('Добавлено в «{name}»: {n}', { name: playlist.name, n: added.length }))
      }
    })
  }

  async removeFromPlaylist(playlist: Playlist, indexes: number[]) {
    const before = this.playlistContents(playlist.id)
    if (!before || !indexes.length) return
    const removed = new Set(indexes.filter((i) => Number.isInteger(i) && i >= 0 && i < before.length))
    if (!removed.size) return
    if (playlist.device) {
      const kept = before.map((_, i) => i).filter((i) => !removed.has(i))
      if (this.writeDevicePlaylist(playlist, kept.map((i) => before[i]!))) {
        this.state.queue?.updatePlaylistOrigins(playlist.id, before, kept)
        this.saveQueue()
      }
      return
    }
    await this.playlistAction(playlist.id, t('Не удалось изменить плейлист.'), async (client) => {
      this.checkPlaylistPositions(playlist.id, before)
      await client.removeFromPlaylist(playlist.id, [...removed])
      return () => {
        const indexes = before.map((_, index) => index).filter((index) => !removed.has(index))
        this.state.queue?.updatePlaylistOrigins(playlist.id, before, indexes)
        this.confirmedPlaylist(playlist, indexes.map((index) => before[index]!))
        this.saveQueue()
      }
    })
  }

  async reorderPlaylist(playlist: Playlist, from: number[], to: number) {
    const before = this.playlistContents(playlist.id)
    if (!before) return
    const reordered = moveItems(before, from, to)
    if (playlist.device) {
      if (this.writeDevicePlaylist(playlist, reordered)) {
        this.state.queue?.updatePlaylistOrigins(playlist.id, before, moveItems(before.map((_, i) => i), from, to))
        this.saveQueue()
      }
      return
    }
    await this.playlistAction(playlist.id, t('Не удалось изменить плейлист.'), async (client) => {
      this.checkPlaylistPositions(playlist.id, before)
      await client.replacePlaylistSongs(playlist.id, reordered.map((song) => song.id))
      return () => {
        this.state.queue?.updatePlaylistOrigins(playlist.id, before, moveItems(before.map((_, index) => index), from, to))
        this.confirmedPlaylist(playlist, reordered)
        this.saveQueue()
      }
    })
  }

  async renamePlaylist(playlist: Playlist, name: string) {
    const title = name.trim()
    if (!title || title === playlist.name) return
    if (playlist.device) {
      const saved = this.state.deviceCollection.lists[playlist.id]
      if (saved) this.writeDevicePlaylist({ ...saved.playlist, name: title }, saved.songs)
      return
    }
    await this.playlistAction(playlist.id, t('Не удалось переименовать плейлист.'), async (client) => {
      await client.renamePlaylist(playlist.id, title)
      return () => {
        const renamed = { ...playlist, name: title }
        const saved = this.state.savedPlaylists[playlist.id]
        if (saved) this.savePlaylist({ ...saved.playlist, name: title }, saved.songs)
        if (this.state.view.kind === 'playlist' && this.state.view.playlist.id === playlist.id)
          this.patch({ view: { kind: 'playlist', playlist: renamed } })
      }
    })
  }

  async deletePlaylist(playlist: Playlist) {
    if (playlist.device) {
      const { [playlist.id]: removed, ...lists } = this.state.deviceCollection.lists
      if (removed && (playlist.id.startsWith('year-account:') ? this.writeYearLists(lists) : this.writeDeviceCollection({ lists })) && this.state.view.kind === 'playlist' && this.state.view.playlist.id === playlist.id)
        this.section({ kind: 'playlists' })
      return
    }
    await this.playlistAction(playlist.id, t('Не удалось удалить плейлист.'), async (client) => {
      await client.deletePlaylist(playlist.id)
      return () => {
        if (this.state.savedPlaylists[playlist.id]) this.unpinPlaylist(playlist.id)
        const { [playlist.id]: _removed, ...songs } = this.state.songs
        this.patch({ songs, playlists: this.state.playlists.filter((one) => one.id !== playlist.id) })
        if (this.state.view.kind === 'playlist' && this.state.view.playlist.id === playlist.id) this.section({ kind: 'playlists' })
      }
    })
  }

  // MARK: - Умные плейлисты (собственный API Navidrome)

  private get navidromeLogin(): platform.NavidromeLogin | undefined {
    const credentials = this.state.client?.credentials
    if (!credentials || !this.state.client?.isNavidrome) return undefined
    return { server: credentials.server.toString(), username: credentials.username, password: credentials.password }
  }

  async yearInMusic(year: number, signal: AbortSignal, refreshServer = false) {
    const grant = this.recapGrant
    if (!await this.hasRecapAccess()) throw new DOMException('Recap season closed', 'AbortError')
    const current = this.epoch.capture()
    const assertCurrent = () => {
      signal.throwIfAborted()
      if (!current()) throw new DOMException('Account changed', 'AbortError')
      if (!grant || grant !== this.recapGrant || year > grant.year) throw new DOMException('Recap season closed', 'AbortError')
    }
    assertCurrent()
    const account = this.queueOwner ?? DEVICE_HISTORY
    const client = this.state.client
    const login = this.navidromeLogin
    const eligible = !!client?.supportsListeningHistory && !!login && this.online
    await this.historyLog.flush()
    const local = await readYear(account, year)
    let server = client ? await cachedServerYear(account, year) : undefined
    let unavailable = false
    assertCurrent()
    if (refreshServer && eligible) {
      const known = new Map<string, Song>()
      for (const song of [...server?.songs ?? [], ...this.state.newestSongs, ...this.state.starred, ...this.state.downloadedSongs,
          ...Object.values(this.state.songs).flat(), ...local.filter(play => play.scope === account).map(play => play.song)]) {
        known.set(song.id, song)
      }
      try {
        const fresh = await fetchServerYear(year, path => platform.navidromeApi(login, 'GET', path),
          id => client.song(id, signal), known, signal, offset => client.songPage(offset, signal))
        assertCurrent()
        server = fresh
        await cacheServerYear(account, year, fresh)
      } catch {
        assertCurrent()
        unavailable = true
      }
    }
    assertCurrent()
    if (!await this.hasRecapAccess()) throw new DOMException('Recap season closed', 'AbortError')
    assertCurrent()
    const metadata = new Map(server?.songs.map(song => [song.id, song]))
    return { ...yearSummary(year, account, local, server?.events ?? [], metadata), imported: !!server,
      unavailable, historyError: this.historyLog.failed }
  }

  savedYearPlaylist(year: number) {
    return this.state.deviceCollection.lists[(this.state.client ? 'year-account:' : 'year-device:') + year]?.playlist
  }

  async saveYearPlaylist(year: number, songs: Song[]) {
    const current = this.epoch.capture()
    if (!songs.length || !await this.hasRecapAccess() || !current() || !this.recapGrant || year > this.recapGrant.year) return
    const id = (this.state.client ? 'year-account:' : 'year-device:') + year
    const old = this.savedYearPlaylist(year)
    if (old) return this.open({ kind: 'playlist', playlist: old })
    const playlist = { id, name: t('Мой {year}', { year }), device: true }
    if (this.writeDevicePlaylist(playlist, songs)) this.open({ kind: 'playlist', playlist })
  }

  /** Какие из плейлистов умные: у них есть правила. Не Navidrome (Gonic, Airsonic) — null. */
  async loadSmartIds() {
    const validSession = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (validSession()) this.patch(change) }
    const login = this.navidromeLogin
    if (!login || !this.online) return
    try {
      const list = await platform.navidromeApi<Array<{ id: string; rules?: unknown }>>(login, 'GET', '/api/playlist')
      commit({ smartIds: new Set(list.filter((one) => one.rules).map((one) => one.id)) })
    } catch {
      commit({ smartIds: null })
    }
  }

  async loadSmartPlaylist(id: string): Promise<SmartForm> {
    const login = this.navidromeLogin
    if (!login) throw new MusicError(t('Нет подключения к серверу.'))
    const playlist = await platform.navidromeApi<{ name: string; rules?: Nsp | null }>(login, 'GET', `/api/playlist/${id}`)
    return fromNsp(playlist.name, playlist.rules)
  }

  /** Сохраняет правила; сервер сам пересоберёт треки. Возвращает id плейлиста. */
  async saveSmartPlaylist(form: SmartForm, id?: string): Promise<string | undefined> {
    const validSession = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (validSession()) this.patch(change) }
    const login = this.navidromeLogin
    const client = this.state.client
    if (!login || !client) return
    const title = form.name.trim()
    const proposed = toNsp(form)
    const source = form.original
    const nameOnly = !!source && (source.readOnly || JSON.stringify(proposed) === JSON.stringify(toNsp(fromNsp(source.name, source.rules))))
    try {
      let saved = id
      if (id && nameOnly) {
        if (title !== source?.name) await client.renamePlaylist(id, title)
      } else if (id) {
        // Отправляем актуальную видимость и не затираем правила, уже изменённые другим клиентом.
        const current = await platform.navidromeApi<{ rules: Nsp; public?: boolean }>(login, 'GET', `/api/playlist/${id}`)
        if (!source || JSON.stringify(source.rules) !== JSON.stringify(current.rules)) {
          commit({ error: t('Правила плейлиста изменились. Открой его заново.') })
          return
        }
        await platform.navidromeApi(login, 'PUT', `/api/playlist/${id}`, { name: title, rules: proposed, public: current.public })
      } else {
        saved = (await platform.navidromeApi<{ id: string }>(login, 'POST', '/api/playlist', { name: title, rules: proposed, public: false })).id
      }
      if (!saved || !validSession()) return
      commit({ playlists: await client.playlists().catch(() => this.state.playlists) })
      await this.loadSmartIds()
      // Старые треки плейлиста больше не верны — пусть страница возьмёт свежие.
      const { [saved]: _stale, ...songs } = this.state.songs
      commit({ songs })
      if (validSession()) this.showNotice(t('Умный плейлист «{name}» сохранён', { name: title }))
      return saved
    } catch {
      commit({ error: t('Не удалось сохранить умный плейлист. Он работает только с Navidrome.') })
    }
  }

  // MARK: - Своя музыка и загрузки

  durationOf(song: Song) {
    const copy = this.state.downloads[song.id] ? this.measuredCopies.get(song.id) : undefined
    const stream = this.streamDurations.get(song.id)
    const observed = stream && recordVersion(song) === stream[0] ? stream[1] : undefined
    return measuredCopyDuration(song, copy) ?? observed ?? song.duration
  }

  /** Перечитывает папку музыки и список загрузок: файлы могли добавить через проводник. */
  async loadOnDisk() {
    const current = this.epoch.capture()
    const account = this.state.client?.credentials.account
    const webRevision = this.webRevision
    try {
      const [library, downloaded, webCopies] = await Promise.all([
        platform.localLibrary(), account ? platform.downloads(account) : Promise.resolve([]),
        Object.keys(this.state.webTracks).length ? platform.downloads(WEB_DOWNLOAD_OWNER) : Promise.resolve([]),
      ])
      if (!current()) return
      if (webRevision === this.webRevision) {
        this.webCopies = new Map(webCopies.filter(copy => isWebTrack(copy.id)).map(copy => [copy.id, copy]))
        for (const track of Object.values(this.state.webTracks)) {
          if (!track.transfer || this.webDownloadTasks.has(track.song.id)) continue
          const copy = this.webCopies.get(track.song.id)
          const state = copy ? 'ready' : 'failed'
          if (state !== track.transfer.state) this.writeWebTrack({ ...track, saved: track.saved || !!copy,
            song: { ...track.song, duration: copy?.measuredDuration ?? track.song.duration }, transfer: { ...track.transfer, state } })
        }
      }
      this.measuredCopies = new Map(downloaded.map((copy) => [copy.id, copy]))
      this.diskDownloads = downloaded
      this.localPaths = new Map(library.tracks.map((track) => [track.id, track.path]))
      const local: Song[] = library.tracks
        .map((track) => ({
          id: track.id,
          title: track.title,
          artist: track.artist,
          album: track.album,
          track: track.track,
          duration: track.duration,
          suffix: track.path.split('.').pop()?.toLowerCase(), size: track.size,
          coverArt: track.cover ? `file:${track.cover}` : undefined,
        }))
        .sort(byAlbumThenTrack)
      const jobs = this.repository()?.read<DownloadJob[]>('downloads') ?? []
      this.patch({
        local: this.withWebSongs(local), failedDownloads: jobs.filter((job) => job.failed).map((job) => job.song.id),
        downloading: Object.fromEntries(jobs.map((job) => [job.song.id, true as const])),
        musicFolder: library.folder,
        downloads: Object.fromEntries(downloaded.map((item) => [item.id, item.path])),
        downloadedSongs: downloaded.map((item) => item.song).sort(byAlbumThenTrack),
        // Обложка ищется по её серверному id, поэтому весь скачанный альбом показывается без сети.
        coverFiles: Object.fromEntries(
          downloaded.flatMap((item) => (item.cover && item.song.coverArt ? [[item.song.coverArt, item.cover] as const] : [])),
        ),
      })
    } catch (error) {
      this.patch({ error: t('Не удалось прочитать папку музыки: {error}', { error: String(error) }) })
    }
  }

  private withWebSongs(physical: Song[], tracks = this.state.webTracks) {
    return [...physical.filter(song => !isWebTrack(song.id)), ...Object.values(tracks).filter(track => track.saved).map(track => track.song)]
      .sort(byAlbumThenTrack)
  }

  private writeWebTrack(track: WebTrack) {
    const tracks = { ...this.state.webTracks, [track.song.id]: track }
    if (!deviceRepository.write('webTracks', tracks)) return false
    this.webRevision++
    this.patch({ webTracks: tracks, local: this.withWebSongs(this.state.local, tracks) })
    return true
  }

  async addWebTrack(input: string, action: 'play' | 'queue' | 'download') {
    const parsed = await makeWebTrack(input)
    if (!parsed) return t('Введите прямую HTTP(S)-ссылку на аудиофайл.')
    let track = this.state.webTracks[parsed.song.id] ?? parsed
    if (action === 'download') return this.downloadWebTrack(track)
    if (!track.saved) {
      let duration: number
      try { duration = await probeWebTrack(track.url) }
      catch { return t('Не удалось открыть аудиофайл. Проверьте ссылку и подключение к интернету.') }
      track = { ...(this.state.webTracks[parsed.song.id] ?? track), saved: true, song: { ...track.song, duration } }
      if (!this.writeWebTrack(track)) return t('Не удалось сохранить изменения на устройстве.')
    }
    if (!this.isPlayable(track.song)) return t('Трек не скачан — недоступен без сети')
    if (action === 'play') await this.play([track.song], 0)
    else if (this.state.queue) this.append([track.song])
    else {
      this.patch({ queue: new PlaybackQueue([track.song], 0, false) })
      this.touchQueue()
      await this.startCurrent(false)
      this.showNotice(t('Добавлено в очередь'))
    }
  }

  async downloadWebTrack(track: WebTrack) {
    const id = track.song.id
    if (this.webCopies.has(id) || this.webDownloadTasks.has(id)) return
    const at = Date.now()
    if (!this.writeWebTrack({ ...track, transfer: { at, state: 'loading' } })) return t('Не удалось сохранить изменения на устройстве.')
    this.webDownloadTasks.add(id)
    try {
      const copy = await platform.downloadTrack(track.url, track.song, WEB_DOWNLOAD_OWNER)
      this.webCopies.set(id, copy)
      const latest = this.state.webTracks[id]!
      if (!this.writeWebTrack({ ...latest, saved: true, song: { ...latest.song, duration: copy.measuredDuration ?? latest.song.duration }, transfer: { at, state: 'ready' } })) return t('Не удалось сохранить изменения на устройстве.')
      this.showNotice(t('Доступно без сети'))
    } catch (error) {
      const expired = String(error).includes('web_link_expired')
      this.writeWebTrack({ ...this.state.webTracks[id]!, transfer: { at, state: 'failed', expired } })
      return t(expired ? 'Ссылка недоступна. Откройте источник и проверьте доступ к файлу.' : 'Не удалось скачать аудиофайл. Проверьте ссылку и повторите загрузку.')
    } finally { this.webDownloadTasks.delete(id) }
  }

  async discardWebTransfer(track: WebTrack) {
    if (track.transfer?.state !== 'failed' || this.webDownloadTasks.has(track.song.id)) return
    if (!track.saved) return this.removeWebTrack(track)
    try {
      await platform.removeDownload(track.song.id, WEB_DOWNLOAD_OWNER)
      this.writeWebTrack({ ...track, transfer: undefined })
    } catch { this.showNotice(t('Не удалось удалить загрузку.')) }
  }

  async removeWebTrack(track: WebTrack) {
    const id = track.song.id
    if (this.webDownloadTasks.has(id)) return
    try {
      if (this.webCopies.has(id) || track.transfer) await platform.removeDownload(id, WEB_DOWNLOAD_OWNER)
      this.webCopies.delete(id)
      const tracks = { ...this.state.webTracks }
      delete tracks[id]
      if (!deviceRepository.write('webTracks', tracks)) throw new Error()
      this.webRevision++
      this.patch({ webTracks: tracks, local: this.withWebSongs(this.state.local, tracks) })
    } catch { this.patch({ error: t('Не удалось сохранить изменения на устройстве.') }) }
  }

  async exportPlaylist(id: string) {
    const list = this.state.deviceCollection.lists[id]
    if (!list || !list.songs.length || this.state.importing) return
    const paths = list.songs.map(song => this.localPaths.get(song.id))
    if (paths.some(path => !path || !/\.(mp3|m4[ab]|aac|flac|wav|aiff?)$/i.test(path)))
      return this.showNotice(t('Для переноса нужны локальные аудиофайлы поддерживаемого формата.'))
    this.patch({importing: true})
    try {
      if (await platform.exportPlaylistPackage(list.playlist.name, paths as string[])) this.showNotice(t('Плейлист экспортирован'))
    } catch { this.patch({error: t('Не удалось сохранить файл плейлиста.')}) }
    finally { this.patch({importing: false}) }
  }

  async importPlaylist(confirm: (name: string, tracks: number) => Promise<boolean>) {
    if (this.state.importing) return
    this.patch({importing: true})
    try {
      const path = await platform.pickPlaylistPackage()
      if (!path) return
      const preview = await platform.previewPlaylistPackage(path)
      if (!await confirm(preview.name, preview.tracks)) return
      const { name, ids } = await platform.importPlaylistPackage(path)
      await this.loadOnDisk()
      const byId = new Map(this.state.local.map(song => [song.id, song]))
      const songs = ids.map(id => byId.get(id))
      if (songs.some(song => !song)) throw new Error('library_changed')
      const existing = Object.values(this.state.deviceCollection.lists).find(list => list.playlist.name === name &&
        list.songs.length === ids.length && list.songs.every((song,index) => song.id === ids[index]))
      const playlist = existing?.playlist ?? await this.createPlaylist(name, songs as Song[], true)
      if (playlist) this.open({kind:'playlist', playlist})
    } catch { this.patch({error: t('Не удалось импортировать плейлист. Проверьте файл и свободное место.')}) }
    finally { this.patch({importing: false}) }
  }

  async importMusic(kind: 'files' | 'folder') {
    await this.importPaths(await platform.pick(kind))
  }

  setDragging(dragging: boolean) {
    if (this.state.dragging !== dragging) this.patch({ dragging })
  }

  /** Файлы и папки — из диалога или перетащенные из проводника; не-аудио Rust пропустит сам. */
  async importPaths(paths: string[]) {
    if (!paths.length) return
    if (this.state.importing) return
    this.patch({ importing: true, failedImportSources: [] })
    try {
      const result = await platform.importItems(paths)
      await this.loadOnDisk()
      const summary = t('Добавлено: {added} · Уже есть: {skipped} · Ошибок: {failed}', { added: result.added, skipped: result.skipped, failed: result.failed.length })
      if (result.failed.length) this.patch({ error: summary + ' — ' + result.failed.join(', '), failedImportSources: paths })
      else this.showNotice(summary)
    } catch (error) {
      this.patch({ error: t('Не удалось добавить музыку: {error}', { error: String(error) }), failedImportSources: paths })
    } finally {
      this.patch({ importing: false })
    }
  }

  openMusicFolder() {
    if (this.state.musicFolder) void platform.openFolder(this.state.musicFolder)
  }

  async trashLocal(songs: Song[]) {
    const failures: string[] = []
    for (const song of songs) {
      const path = this.localPaths.get(song.id)
      if (!path) continue
      try {
        await platform.removeLocal(path)
        this.engine.forget(song.id)
      } catch (error) {
        failures.push(song.title + ' — ' + String(error))
      }
    }
    await this.loadOnDisk()
    if (failures.length) this.patch({ error: t('Не удалось переместить в корзину: {error}', { error: failures.join(', ') }) })
    else this.showNotice(t('Файлы перемещены в системную корзину'))
  }

  private protectedDownloads() {
    const ids = new Set(this.repository()?.read<string[]>('pinned') ?? [])
    for (const item of Object.values(this.state.savedPlaylists)) for (const song of item.songs) ids.add(song.id)
    return ids
  }

  /** Скачивает по одному: сервер домашний, и десяток параллельных потоков ему ни к чему. */
  isAutomatic(song: Song) {
    return this.diskDownloads.some((item) => item.id === song.id && item.automatic) && !this.protectedDownloads().has(song.id)
  }

  async download(songs: Song[], automatic = false, playlistOnly = false) {
    const repository = this.repository()
    if (!this.state.client || !repository) return
    const jobs = repository.read<DownloadJob[]>('downloads') ?? []
    for (const song of songs) {
      if (isLocalId(song.id)) continue
      const existing = jobs.find((job) => job.song.id === song.id)
      if (existing) {
        if (!automatic) {
          existing.playlistOnly = playlistOnly && (existing.automatic || !!existing.playlistOnly)
          existing.automatic = false
        }
        continue
      }
      if (this.state.downloads[song.id]) {
        if (!automatic) repository.write('pinned', [...new Set([...(repository.read<string[]>('pinned') ?? []), song.id])])
        continue
      }
      jobs.push({ song, quality: this.state.settings.quality, automatic, playlistOnly })
    }
    if (!repository.write('downloads', jobs)) return this.patch({ error: t('Не удалось сохранить очередь загрузок.') })
    this.patch({ downloading: Object.fromEntries(jobs.map((job) => [job.song.id, true as const])), downloadedSongs: [...this.state.downloadedSongs] })
    await this.processDownloads()
  }

  async processDownloads() {
    const client = this.state.client
    if (!client || !this.online || !platform.isDesktop() || this.runningDownloads) return
    const account = client.credentials.account
    const repository = this.repository(account)!
    this.runningDownloads = true
    if (this.state.downloadWait) this.patch({ downloadWait: undefined })
    const failed = new Set<string>()
    try {
      while (this.state.client === client && this.online) {
        const jobs = (repository.read<DownloadJob[]>('downloads') ?? []).filter((job) => !failed.has(job.song.id))
        const job = jobs.find((one) => !one.automatic) ?? jobs[0]
        if (!job) break
        if (job.automatic && (!this.state.settings.prepareQueue || !await platform.unmeteredNetwork())) {
          if (this.state.client === client) this.patch({ downloadWait: this.state.settings.prepareQueue ? 'network' : 'disabled' })
          break
        }
        if (this.state.client !== client) break
        const pins = this.protectedDownloads()
        const cached = this.diskDownloads.filter((one) => one.automatic && !pins.has(one.id))
        const total = this.diskDownloads.reduce((sum, one) => sum + (one.size ?? 0), 0)
        const cacheSize = cached.reduce((sum, one) => sum + (one.size ?? 0), 0)
        const available = job.automatic ? Math.min(256 * 1024 * 1024 - cacheSize, this.state.settings.downloadLimitMB > 0 ? this.state.settings.downloadLimitMB * 1024 * 1024 - total : Infinity) : this.state.settings.downloadLimitMB > 0 ? this.state.settings.downloadLimitMB * 1024 * 1024 - total : undefined
        if (available !== undefined && available <= 0) {
          this.patch({ downloadWait: 'space', ...(!job.automatic && { error: t('Достигнут лимит места для загрузок') }) })
          break
        }
        try {
          if (job.failed) {
            const stored = repository.read<DownloadJob[]>('downloads') ?? []
            repository.write('downloads', stored.map((item) => item.song.id === job.song.id ? { ...item, failed: false } : item))
          }
          this.patch({ activeDownload: job.song, failedDownloads: this.state.failedDownloads.filter((id) => id !== job.song.id) })
          const url = await client.stream(job.song.id, job.quality)
          const cover = job.song.coverArt ? await client.cover(job.song.coverArt, 600) : undefined
          await platform.downloadTrack(url, job.song, account, cover, job.automatic, available)
        } catch (error) {
          if (error === 'download_limit' || error === 'download_metered') {
            if (this.state.client === client) this.patch({ downloadWait: error === 'download_limit' ? 'space' : 'network' })
            break
          }
          if (!job.automatic && this.state.client === client) this.patch({ error: t('Не удалось скачать «{title}». Задание сохранено для повтора.', { title: job.song.title }) })
          const stored = repository.read<DownloadJob[]>('downloads') ?? []
          repository.write('downloads', stored.map((item) => item.song.id === job.song.id ? { ...item, failed: true } : item))
          failed.add(job.song.id)
          if (this.state.client === client) this.patch({ activeDownload: undefined, failedDownloads: [...new Set([...this.state.failedDownloads, job.song.id])] })
          continue
        }
        if (!repository.write('downloads', (repository.read<DownloadJob[]>('downloads') ?? []).filter((one) => one.song.id !== job.song.id))) break
        if (this.state.client !== client) break
        await this.loadOnDisk()
      }
    } finally {
      this.runningDownloads = false
      if (this.state.activeDownload && this.state.client === client) this.patch({ activeDownload: undefined })
      if (this.state.client !== client) void this.processDownloads()
    }
  }

  private async prepareOffline() {
    if (this.runningDownloads || !await platform.unmeteredNetwork()) return
    const queue = this.state.queue
    const client = this.state.client
    if (!queue || !client || !this.online || !this.state.settings.prepareQueue || !platform.isDesktop()) return
    const wanted = offlinePreparation(queue.upcoming.map((entry) => entry.song), true, true, true)
    const keep = new Set([queue.current?.song.id, ...wanted.map((song) => song.id)])
    const pins = this.protectedDownloads()
    for (const item of this.diskDownloads) {
      if (item.automatic && !pins.has(item.id) && !keep.has(item.id)) {
        this.engine.forget(item.id)
        await platform.removeDownload(item.id, client.credentials.account).catch(() => {})
      }
    }
    if (this.state.client !== client) return
    await this.loadOnDisk()
    await this.download(wanted, true)
  }

  async repairTrack(song: Song) {
    const client = this.state.client
    if (!client || !this.online || isLocalId(song.id) || this.runningDownloads || !platform.isDesktop()) {
      return this.showNotice(t('Для восстановления нужна сеть и свободная очередь загрузок.'))
    }
    const valid = this.epoch.capture()
    const attempt = this.loadAttempt
    const entry = this.state.queue?.current?.id
    this.runningDownloads = true
    this.repairingDownload = song.id
    this.patch({ downloading: { ...this.state.downloading, [song.id]: true } })
    try {
      const size = this.diskDownloads.filter((item) => item.id !== song.id).reduce((sum, item) => sum + (item.size ?? 0), 0)
      const available = this.state.settings.downloadLimitMB > 0 ? this.state.settings.downloadLimitMB * 1024 * 1024 - size : undefined
      if (available !== undefined && available <= 0) throw new Error('limit')
      const url = await client.stream(song.id, this.state.settings.quality)
      const cover = song.coverArt ? await client.cover(song.coverArt, 600) : undefined
      await platform.downloadTrack(url, song, client.credentials.account, cover, false, available)
      if (!valid()) return
      await this.loadOnDisk()
      if (entry && this.state.queue?.current?.id === entry && this.state.queue.current.song.id === song.id && attempt === this.loadAttempt) {
        const playing = this.state.playing
        this.engine.forget(song.id)
        await this.startCurrent(playing)
      }
      this.showNotice(t('Загрузка обновлена'))
    } catch {
      if (valid()) this.patch({ error: t('Не удалось обновить загрузку. Старая копия сохранена.') })
    } finally {
      this.repairingDownload = undefined
      this.runningDownloads = false
      if (valid()) {
        const { [song.id]: _removed, ...downloading } = this.state.downloading
        this.patch({ downloading })
      }
      void this.processDownloads()
    }
  }

  trackDiagnostics(song: Song) {
    const current = this.state.queue?.current?.song.id === song.id
    return {
      app: 'Nocturne Player', platform: 'Desktop', title: song.title,
      source: current && this.currentSource?.entryId === this.state.queue?.current?.id ? this.currentSource?.source : this.sourceOf(song.id), originalFormat: song.suffix,
      catalogDurationSeconds: song.duration,
      playerDurationSeconds: current && Number.isFinite(this.engine.duration) && this.engine.duration > 0 ? this.engine.duration : undefined,
      positionSeconds: current ? this.engine.position : undefined,
      playing: current ? this.state.playing : undefined,
      output: current ? this.engine.outputInfo(song.id) : undefined,
      replayGainMode: current ? this.state.settings.replayGain : undefined,
    }
  }

  get soundReport() { return deviceRepository.read<object>('soundReport') }

  reportLostSound(song: Song, version?: string) {
    if (this.state.queue?.current?.song.id !== song.id) return
    const {eq, fadeSeconds} = this.state.settings
    this.playbackTrace.record('restore', {eq: eq.enabled, fade: fadeSeconds, position: Math.round(this.engine.position)})
    const report = { platform: platformName, version, output: this.engine.outputInfo(song.id), events: this.playbackTrace.snapshot() }
    const saved = deviceRepository.write('soundReport', report)
    if (!this.restoreAudioOutput(song)) return this.showNotice(t('Восстановление недоступно. Запустите трек снова.'))
    this.showNotice(t(saved ? 'Восстановление звука запущено. Отчёт сохранён на устройстве.' : 'Восстановление звука запущено. Отчёт сохранить не удалось.'))
  }

  restoreAudioOutput(song: Song) {
    if (this.state.queue?.current?.song.id !== song.id || !this.engine.restoreOutput(song.id)) return false
    void this.prepareNext()
    return true
  }

  async removeDownload(song: Song) {
    if (this.repairingDownload === song.id) return
    if (Object.values(this.state.savedPlaylists).some((item) => item.songs.some((one) => one.id === song.id)))
      return this.showNotice(t('Сначала отключите хранение плейлиста с этим треком'))
    this.engine.forget(song.id)
    try {
      const account = this.state.client?.credentials.account
      if (!account) return
      await platform.removeDownload(song.id, account)
      const repository = this.repository(account)!
      repository.write('downloads', (repository.read<DownloadJob[]>('downloads') ?? []).filter((job) => job.song.id !== song.id))
      const { [song.id]: _removed, ...rest } = this.state.downloads
      this.patch({ downloads: rest, downloadedSongs: this.state.downloadedSongs.filter((one) => one.id !== song.id) })
      // Файл обложки ушёл вместе с треком; у альбома он мог остаться от других загрузок.
      await this.loadOnDisk()
    } catch (error) {
      this.patch({ error: t('Не удалось удалить загрузку: {error}', { error: String(error) }) })
    }
  }

  /** Можно ли сыграть трек прямо сейчас — по правилу из shared/cases/source.json. */
  localAudioPath(id: string) {
    return this.localPaths.get(id) ?? this.webCopies.get(id)?.path ?? this.state.downloads[id]
  }

  isPlayable(song: Song) {
    return this.sourceOf(song.id) !== 'unavailable'
  }

  private availability?: Availability

  private sourceOf(id: string) {
    if (isWebTrack(id)) {
      if (this.webCopies.has(id)) return 'download'
      return this.state.webTracks[id]?.saved && this.state.networkAvailable ? 'stream' : 'unavailable'
    }
    this.availability ??= {
      local: new Set(this.localPaths.keys()),
      downloaded: new Set(Object.keys(this.state.downloads)),
      online: this.online,
    }
    return chooseSource(id, this.availability)
  }

  // MARK: - Воспроизведение

  async play(songs: Song[], at: number, shuffle = false, origins?: (PlaylistTrack | undefined)[]) {
    // Без сети из списка играет только то, что лежит на диске.
    const chosen = songs[at]
    const playable = songs.filter((song) => this.isPlayable(song))
    if (!chosen || !this.isPlayable(chosen)) return this.showNotice(t('Трек не скачан — недоступен без сети'))
    const queue = new PlaybackQueue(playable, songs.slice(0, at).filter((song) => this.isPlayable(song)).length, shuffle, this.playableOrigins(songs, origins))
    this.patch({ queue })
    this.touchQueue()
    await this.startCurrent(true)
  }

  private playableOrigins(songs: Song[], origins?: (PlaylistTrack | undefined)[]) {
    return origins?.filter((_, index) => this.isPlayable(songs[index]!))
  }

  playNext(songs: Song[], origins?: (PlaylistTrack | undefined)[]) {
    const queue = this.state.queue
    const playable = songs.filter((song) => this.isPlayable(song))
    if (!playable.length) return
    if (!queue) return void this.play(playable, 0, false, this.playableOrigins(songs, origins))
    queue.insertNext(playable, this.playableOrigins(songs, origins))
    this.touchQueue()
    this.showNotice(playable.length === 1 ? t('Сыграет следующим') : t('Следующими: {n}', { n: playable.length }))
  }

  append(songs: Song[], origins?: (PlaylistTrack | undefined)[]) {
    const queue = this.state.queue
    const playable = songs.filter((song) => this.isPlayable(song))
    if (!playable.length) return
    if (!queue) return void this.play(playable, 0, false, this.playableOrigins(songs, origins))
    queue.append(playable, this.playableOrigins(songs, origins))
    this.touchQueue()
    this.showNotice(playable.length === 1 ? t('Добавлено в очередь') : t('В очередь: {n}', { n: playable.length }))
  }

  /** Треки, брошенные в очередь: встают на место вставки среди тех, что играют дальше. */
  insertIntoQueue(songs: Song[], at?: number, origins?: (PlaylistTrack | undefined)[]) {
    const queue = this.state.queue
    const playable = songs.filter((song) => this.isPlayable(song))
    if (!playable.length) return
    if (!queue) return void this.play(playable, 0, false, this.playableOrigins(songs, origins))
    const before = queue.upcoming.length
    queue.append(playable, this.playableOrigins(songs, origins))
    if (at !== undefined && at < before) {
      queue.moveUpcoming(playable.map((_, index) => before + index), at)
    }
    this.touchQueue()
    this.showNotice(playable.length === 1 ? t('Добавлено в очередь') : t('В очередь: {n}', { n: playable.length }))
  }

  /** Перетаскивание в очереди; позиции — среди тех, что играют дальше. */
  moveInQueue(from: number[], to: number) {
    // `to` — место среди всех строк, а moveUpcoming считает его уже без переносимых.
    this.state.queue?.moveUpcoming(from, to - from.filter((index) => index < to).length)
    this.touchQueue()
  }

  removeFromQueue(entryId: string) {
    this.state.queue?.remove(entryId)
    this.touchQueue()
  }

  private async sourceUrl(song: Song): Promise<string | undefined> {
    if (isRadio(song)) return this.online ? song.streamUrl : undefined
    switch (this.sourceOf(song.id)) {
      case 'local':
        return platform.fileSource(this.localPaths.get(song.id)!)
      case 'download':
        return platform.fileSource(this.webCopies.get(song.id)?.path ?? this.state.downloads[song.id]!)
      case 'stream':
        if (isWebTrack(song.id)) return this.state.webTracks[song.id]?.url
        return this.state.client!.stream(song.id, this.state.settings.quality)
      case 'unavailable':
        return undefined
    }
  }

  private async startCurrent(autoplay: boolean, from = 0, restoredListening?: ListeningSession) {
    const { queue } = this.state
    const entry = queue?.current
    if (!queue || !entry) return
    const song = entry.song
    if (this.deferredResume?.entry !== entry) this.deferredResume = undefined
    const current = this.epoch.capture()
    const attempt = ++this.loadAttempt
    const source = this.sourceOf(song.id)
    const url = await this.sourceUrl(song)
    if (!current() || attempt !== this.loadAttempt || this.state.queue !== queue) return
    if (!url) {
      this.engine.pause()
      return this.showNotice(t('Трек не скачан — недоступен без сети'))
    }
    this.startedAt = restoredListening?.startedAt ?? Date.now()
    this.scrobbled = restoredListening?.submitted ?? false
    this.listening = restoredListening ?? { account: this.queueOwner ?? 'on-device', songId: song.id, playId: crypto.randomUUID(), startedAt: this.startedAt, submitted: false }
    this.historyLog.start(this.listening, song)
    this.playbackTrace.record('track', {position: Math.round(from)})
    this.currentSource = { entryId: entry.id, source }
    await this.engine.load(url, song, this.replayGainFor(queue.position), autoplay, isWebTrack(song.id) && source === 'stream', from)
    if (!current() || this.state.queue !== queue || attempt !== this.loadAttempt) return
    this.deferredResume = undefined
    this.patch({ position: from, duration: Number.isFinite(this.engine.duration) && this.engine.duration > 0 ? this.engine.duration : song.duration ?? 0 })
    void this.updateNowPlaying(song)
    void this.loadPalette(song)
    void this.prepareNext()
    void this.prepareOffline()
    this.saveQueue()
  }

  /** Цвета обложки считаются один раз на обложку: альбом обычно играет подряд. */
  private palettes = new Map<string, CoverPalette | null>()

  private async loadPalette(song: Song) {
    const validSession = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (validSession()) this.patch(change) }
    const id = song.coverArt
    if (!id) return commit({ palette: undefined })
    if (this.state.palette?.coverArt === id) return
    let palette = this.palettes.get(id)
    if (palette === undefined) {
      const saved = id.startsWith('file:') ? id.slice('file:'.length) : this.state.coverFiles[id]
      const client = this.online ? this.state.client : undefined
      const found = saved
        ? await platform.coverPalette({ path: saved })
        : client
          ? await platform.coverPalette({ url: await client.cover(id, 300) })
          : undefined
      palette = found ? { coverArt: id, ...found } : null
      if (!validSession()) return
      this.palettes.set(id, palette)
    }
    // Пока цвета считались, мог заиграть другой трек — его цвета важнее.
    if (this.state.queue?.current?.song.coverArt !== id) return
    commit({ palette: palette ?? undefined })
  }

  /** Следующий трек скачивается заранее: переход между треками не должен ждать сети. */
  private async prepareNext() {
    const queue = this.state.queue
    if (!queue) return this.engine.clearPrepared()
    const next = queue.nextPosition(true)
    if (next === null) return this.engine.clearPrepared()
    const song = queue.items[next]?.song
    // Повтор одного трека и недоступные треки готовить не нужно: играть будет нечего или то же самое.
    if (!song || song.id === queue.current?.song.id || !this.isPlayable(song)) return this.engine.clearPrepared()
    const entry = queue.current
    const client = this.state.client
    const url = await this.sourceUrl(song)
    if (this.state.queue !== queue || queue.current !== entry || this.state.client !== client) return
    const latest = queue.nextPosition(true)
    if (latest === null || queue.items[latest]?.song.id !== song.id) return
    if (url) this.engine.prepare(url, song, this.replayGainFor(next), isWebTrack(song.id) && this.sourceOf(song.id) === 'stream')
  }

  /** Явные «играть» и «пауза» — для системных кнопок: им нужен не переключатель, а команда. */
  resume() {
    const entry = this.state.queue?.current
    if (!entry) return
    if (this.deferredResume?.entry === entry) {
      if (this.isPlayable(entry.song)) void this.startCurrent(true, this.deferredResume.position, this.listening)
      else this.showNotice(t('Трек не скачан — недоступен без сети'))
      return
    }
    void this.engine.play()
  }

  pause() {
    if (this.deferredResume) this.loadAttempt++
    this.engine.pause()
    // Явная пауза может прийти между периодическими сохранениями позиции.
    this.saveQueue()
  }

  toggle() {
    if (!this.state.queue?.current) return
    if (this.engine.playing) this.pause()
    else this.resume()
  }

  async advance(automatic = false) {
    const queue = this.state.queue
    if (!queue) return
    // Таймер «в конце трека»: дослушали — и тишина, следующий не начинаем.
    if (automatic && this.state.sleepAtTrackEnd) {
      this.patch({ sleepAtTrackEnd: false })
      this.engine.pause()
      return
    }
    // Пропускаем то, что стало недоступно (связь пропала, файл удалили), но не по кругу бесконечно.
    for (let attempt = 0; attempt < queue.items.length; attempt++) {
      let next = queue.nextPosition(automatic)
      // Очередь кончилась сама собой — с бесконечным воспроизведением дальше играет похожее.
      if (next === null && automatic && (await this.extendWithSimilar())) next = queue.nextPosition(automatic)
      if (next === null) {
        this.engine.pause()
        return
      }
      queue.jump(next)
      if (this.isPlayable(queue.current!.song)) break
      automatic = false
    }
    this.touchQueue()
    await this.startCurrent(true)
  }

  /** Дописывает в очередь похожие на последний трек, которых в ней ещё не было. true — дописало. */
  private async extendWithSimilar(): Promise<boolean> {
    const { queue, client, settings } = this.state
    const seed = queue?.current?.song
    if (!settings.autoplaySimilar || !queue || !client || !this.online || !seed || isLocalId(seed.id) || isRadio(seed)) return false
    try {
      const played = new Set(queue.items.map((entry) => entry.song.id))
      const fresh = (await client.similarSongs(seed.id, 40)).filter((song) => !played.has(song.id)).slice(0, 20)
      if (!fresh.length || this.state.queue !== queue || this.state.client !== client || queue.current?.song.id !== seed.id) return false
      queue.append(fresh)
      this.showNotice(t('Дальше — похожая музыка'))
      return true
    } catch {
      return false
    }
  }

  async previous() {
    const queue = this.state.queue
    if (!queue) return
    // Первые секунды трека «назад» означает «в начало», дальше — к предыдущему треку.
    if (this.engine.position > 3) return this.engine.seek(0)
    const previous = queue.previousPosition()
    if (previous === null) return this.engine.seek(0)
    queue.jump(previous)
    this.touchQueue()
    await this.startCurrent(true)
  }

  async select(position: number) {
    const queue = this.state.queue
    if (!queue) return
    queue.jump(position)
    this.touchQueue()
    await this.startCurrent(true)
  }

  seek(position: number) {
    this.historyLog.seek()
    const pending = this.deferredResume
    if (pending && pending.entry === this.state.queue?.current) {
      pending.position = position
      this.saveQueue()
    } else this.engine.seek(position)
    this.patch({ position })
  }

  setShuffle(enabled: boolean) {
    this.state.queue?.setShuffle(enabled)
    this.touchQueue()
  }

  cycleRepeat() {
    const queue = this.state.queue
    if (!queue) return
    const order: RepeatMode[] = ['off', 'all', 'one']
    queue.repeatMode = order[(order.indexOf(queue.repeatMode) + 1) % order.length]!
    this.touchQueue()
  }

  // MARK: - Таймер сна

  /** `null` выключает таймер, `0` означает «в конце этого трека». */
  setSleepTimer(minutes: number | null) {
    if (this.sleepTimer) clearTimeout(this.sleepTimer)
    this.sleepTimer = undefined
    this.patch({ sleepAt: undefined, sleepAtTrackEnd: minutes === 0 })
    if (!minutes || minutes <= 0) return
    const deadline = Date.now() + minutes * 60_000
    this.patch({ sleepAt: deadline })
    // Последние полминуты музыка плавно затихает — тишина не будит резким обрывом.
    const fade = Math.min(SLEEP_FADE_SECONDS, minutes * 60)
    this.sleepTimer = setTimeout(() => {
      this.sleepTimer = undefined
      void this.engine.fadeOutAndPause(fade).then(() => this.patch({ sleepAt: undefined }))
    }, deadline - Date.now() - fade * 1000)
  }

  // MARK: - Текст песни

  /** Текст берётся с сервера по требованию: без него плеер работает точно так же. */
  /** force — искать заново, даже если текст уже загружен (включили LRCLIB). */
  async loadLyrics(force = false) {
    const validSession = this.epoch.capture()
    const commit = (change: Partial<State>) => { if (validSession()) this.patch(change) }
    const song = this.state.queue?.current?.song
    if (!song) return
    if (!force && this.state.lyrics?.songID === song.id && this.state.lyrics.state !== 'failed') return
    const client = this.state.client
    if (isLocalId(song.id) || isRadio(song) || !client || !this.online) {
      commit({ lyrics: { songID: song.id, state: 'ready', synced: false, lines: [] } })
      return
    }
    commit({ lyrics: { songID: song.id, state: 'loading', synced: false, lines: [] } })
    try {
      // Сервер не ответил — это ошибка с кнопкой «Попробовать снова», если искать больше негде.
      let found: StructuredLyrics | undefined
      try {
        found = await client.lyrics(song)
      } catch (error) {
        if (!this.state.settings.lrclib) throw error
      }
      if (!found && this.state.settings.lrclib) found = await lrclibLyrics(song).catch(() => undefined)
      if (this.state.queue?.current?.song.id !== song.id) return
      commit({
        lyrics: { songID: song.id, state: 'ready', synced: found?.synced ?? false, lines: found?.line ?? [] },
      })
    } catch {
      if (this.state.queue?.current?.song.id !== song.id) return
      commit({ lyrics: { songID: song.id, state: 'failed', synced: false, lines: [] } })
    }
  }

  // MARK: - Отметки о прослушивании

  private async scrobble() {
    const song = this.state.queue?.current?.song
    const account = this.queueOwner
    if (!song || !account || isLocalId(song.id) || isRadio(song) || this.state.serverless || !this.listening) return
    const pending = claimListening(this.listening, account, this.state.duration, this.state.position)
    if (!pending) return
    const repository = this.repository(account)!
    const kept = keepScrobble(repository.read<ScrobblePlay[]>('scrobbles') ?? [], pending)
    if (!repository.write('scrobbles', kept)) { this.listening.submitted = false; return }
    this.scrobbled = true
    this.saveQueue()
    await this.flushScrobbles()
  }

  private async flushScrobbles() {
    const client = this.state.client
    if (!client || !this.online || this.flushing) return
    const repository = this.repository(client.credentials.account)!
    this.flushing = true
    try {
      for (const item of orderedScrobbles(repository.read<ScrobblePlay[]>('scrobbles') ?? [])) {
        if (this.state.client !== client || item.account !== client.credentials.account) break
        try { await client.scrobble(item.id, item.time) } catch { break }
        repository.write('scrobbles', remainingScrobbles(repository.read<ScrobblePlay[]>('scrobbles') ?? [], [item]))
      }
    } finally {
      this.flushing = false
      if (this.state.client !== client) void this.flushScrobbles()
    }
  }

  // MARK: - Сохранение очереди

  private get queueOwner() {
    return this.state.client?.credentials.account ?? (this.state.serverless ? 'on-device' : undefined)
  }

  private saveQueue() {
    const { queue } = this.state
    const owner = this.queueOwner
    if (!queue || !owner) return
    const pending = this.deferredResume
    const snapshot: QueueSnapshot = {
      account: owner,
      natural: queue.natural.map((entry) => entry.song),
      queueState: queue.snapshot(),
      currentId: queue.current?.song.id,
      shuffle: queue.shuffle,
      repeat: queue.repeatMode,
      position: pending && pending.entry === queue.current ? pending.position : this.engine.position,
      startedAt: this.startedAt,
      scrobbled: this.scrobbled,
      listening: this.listening,
    }
    try {
      this.repository()?.write('queue', snapshot)
    } catch {
      // Переполненное хранилище не должно ломать воспроизведение.
    }
  }

  /** Очередь возвращается на паузе, с того же места: включать звук самовольно при запуске нельзя. */
  private async restoreQueue() {
    const owner = this.queueOwner
    const raw = this.repository()?.read<QueueSnapshot>('queue') ?? localStorage.getItem(QUEUE_KEY)
    if (!owner || !raw) return
    try {
      const snapshot = (typeof raw === 'string' ? JSON.parse(raw) : raw) as QueueSnapshot
      if (snapshot.account !== owner || !snapshot.natural.length) return
      const index = Math.max(snapshot.natural.findIndex((song) => song.id === snapshot.currentId), 0)
      const queue = snapshot.queueState ? PlaybackQueue.restore(snapshot.queueState) : new PlaybackQueue(snapshot.natural, index, snapshot.shuffle)
      queue.repeatMode = snapshot.repeat
      const entry = queue.current
      if (!entry) return
      const listening = snapshot.listening ?? { account: owner, songId: entry.song.id, playId: crypto.randomUUID(), startedAt: snapshot.startedAt ?? Date.now(), submitted: snapshot.scrobbled ?? false }
      recoverListening(listening, this.repository()?.read<ScrobblePlay[]>('scrobbles') ?? [])
      this.listening = listening
      this.startedAt = listening.startedAt
      this.scrobbled = listening.submitted
      const position = Math.max(0, snapshot.position || 0)
      // Пока источник недоступен, позиция принадлежит записи очереди: пустой аудиоэлемент всегда показывает ноль.
      this.deferredResume = this.isPlayable(entry.song) ? undefined : { entry, position }
      this.patch({ queue, queueVersion: this.state.queueVersion + 1, position, duration: this.durationOf(entry.song) || 0 })
      if (!this.deferredResume) await this.startCurrent(false, position, listening)
    } catch {
      localStorage.removeItem(QUEUE_KEY)
    }
  }

  // MARK: - Системные медиаклавиши и «Сейчас играет»

  private installMediaKeys() {
    if (!('mediaSession' in navigator)) return
    const session = navigator.mediaSession
    const handlers: Array<[MediaSessionAction, MediaSessionActionHandler]> = [
      ['play', () => this.resume()],
      ['pause', () => this.pause()],
      ['previoustrack', () => void this.previous()],
      ['nexttrack', () => void this.advance()],
      ['seekto', (details) => details.seekTime !== undefined && this.seek(details.seekTime)],
    ]
    for (const [action, handler] of handlers) {
      try {
        session.setActionHandler(action, handler)
      } catch {
        // Движок окна может не поддерживать отдельное действие — остальные работают.
      }
    }
  }

  private async updateNowPlaying(song: Song) {
    if (!('mediaSession' in navigator) || typeof MediaMetadata === 'undefined') return
    const client = this.state.client
    const artwork = await coverUrl(song.coverArt, this.online ? client : undefined, 512)
    if (this.state.client !== client || this.state.queue?.current?.song.id !== song.id) return
    navigator.mediaSession.metadata = new MediaMetadata({
      title: song.title,
      artist: song.artist ?? '',
      album: song.album ?? '',
      artwork: artwork ? [{ src: artwork, sizes: '512x512' }] : [],
    })
  }

  // MARK: - Настройки

  update(change: Partial<Settings>) {
    const settings = { ...this.state.settings, ...change }
    if (change.eq || change.fadeSeconds !== undefined)
      this.playbackTrace.record('effects', {eq: settings.eq.enabled, fade: settings.fadeSeconds})
    localStorage.setItem(SETTINGS_KEY, JSON.stringify(settings))
    // Уведомления содержат уже переведённый текст. При смене языка убираем старую подсказку сразу.
    this.patch(change.language && change.language !== this.state.settings.language ? { settings, notice: undefined } : { settings })
    this.applySettings()
  }

  private applySettings() {
    const { eq, fadeSeconds, volume, language } = this.state.settings
    setLanguage(language)
    this.engine.setEq(eq)
    this.engine.setFadeSeconds(fadeSeconds)
    this.engine.setVolume(volume)
    this.engine.setRate(this.state.settings.playbackRate)
  }

  /** «Авто» выравнивания: по альбому, если альбом играет подряд, иначе по треку. */
  private replayGainFor(index: number) {
    const queue = this.state.queue
    if (!queue) return this.state.settings.replayGain
    return effectiveReplayGain(this.state.settings.replayGain, {
      songs: queue.items.map((entry) => entry.song),
      index,
      shuffled: queue.shuffle,
    })
  }

  // MARK: - Поделиться и пресеты эквалайзера

  /** Ссылка Navidrome на трек, альбом или плейлист — в буфер обмена. Её откроют и без аккаунта. */
  async share(id: string, title: string) {
    const client = this.state.client
    if (!client || !this.online) return
    try {
      const url = await client.createShare(id)
      if (!url) throw new Error('no url')
      await navigator.clipboard.writeText(url)
      this.showNotice(t('Ссылка на «{title}» скопирована', { title }))
    } catch {
      this.patch({ error: t('Не удалось создать ссылку. Включи «Поделиться» в настройках Navidrome (EnableSharing).') })
    }
  }

  saveEqPreset(name: string) {
    const title = name.trim()
    if (!title) return
    this.update({ eqPresets: { ...this.state.settings.eqPresets, [title]: [...this.state.settings.eq.gains] } })
    this.showNotice(t('Пресет «{name}» сохранён', { name: title }))
  }

  deleteEqPreset(name: string) {
    const { [name]: _removed, ...rest } = this.state.settings.eqPresets
    this.update({ eqPresets: rest })
  }

  showNotice(text: string) {
    this.patch({ notice: text })
    setTimeout(() => this.state.notice === text && this.patch({ notice: undefined }), 2500)
  }

  dismissError() {
    this.patch({ error: undefined })
  }
}

/** Обложка: своя — файл на диске, скачанная — файл рядом с треком, серверная — по подписанному адресу. */
export async function coverUrl(id: string | undefined, client: NavidromeClient | undefined, size: number) {
  if (!id) return undefined
  if (id.startsWith('file:')) return platform.fileSource(id.slice('file:'.length))
  const saved = store.snapshot().coverFiles[id]
  if (saved) return platform.fileSource(saved)
  return client?.cover(id, size)
}

export const isRadio = (song: Song) => song.id.startsWith('radio:')

function byAlbumThenTrack(a: Song, b: Song) {
  return (
    (a.album ?? '').localeCompare(b.album ?? '', 'ru') ||
    (a.track ?? 0) - (b.track ?? 0) ||
    a.title.localeCompare(b.title, 'ru')
  )
}


function updatePositionState(position: number, duration: number) {
  if (!('mediaSession' in navigator) || !Number.isFinite(duration) || duration <= 0) return
  try {
    navigator.mediaSession.setPositionState({ duration, position: Math.min(position, duration), playbackRate: 1 })
  } catch {
    // Не все движки знают setPositionState.
  }
}

function readSettings(): Settings {
  try {
    const saved = localStorage.getItem(SETTINGS_KEY)
    if (!saved) return defaultSettings
    const settings: Settings = { ...defaultSettings, ...JSON.parse(saved) }
    if (!isSurfacePalette(settings.surfacePalette)) settings.surfacePalette = 'original'
    settings.highContrast = settings.highContrast === true
    settings.savedStyle = isPersonalStyle(settings.savedStyle) ? personalStyle(settings.savedStyle) : undefined
    return settings
  } catch {
    return defaultSettings
  }
}

export const store = new Store()

export function useStore(): State {
  return useSyncExternalStore(store.subscribeView, store.viewSnapshot, store.viewSnapshot)
}

export function useTransport() {
  return useSyncExternalStore(store.subscribeTransport, store.transportSnapshot, store.transportSnapshot)
}
