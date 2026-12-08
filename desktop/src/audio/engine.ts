import { isWebTrack } from '../core/web-track'
import type { Song } from '../core/models'
import { replayGainVolume, type ReplayGainMode } from '../core/replaygain'
import { debugLog } from '../debug'
import { t } from '../i18n'
import { fullyPlayed, type PlaybackEvent } from '../core/playback-observations'
import { platformName } from '../native'

/** Те же полосы, что в приложении на iPhone, чтобы настройки звучали одинаково. */
export const EQ_BANDS = [60, 150, 400, 1000, 2400, 6000, 15000] as const

export interface EqSettings {
  enabled: boolean
  gains: number[]
}

export const EQ_PRESETS: Record<string, number[]> = {
  flat: [0, 0, 0, 0, 0, 0, 0],
  bass: [6, 4, 1.5, 0, 0, 0, 0],
  treble: [0, 0, 0, 0, 2, 4, 6],
  vocal: [-2, -1, 1, 3, 3, 1, 0],
  loudness: [5, 3, 0, -1, 0, 3, 5],
}

/** Один проигрыватель: играющий и подготовленный меняются местами, поэтому их два. */
class Deck {
  readonly element = new Audio()
  /** Чей трек уже загружен в элемент; адрес потока каждый раз новый, поэтому помним id. */
  song?: Song
  get songID() { return this.song?.id }
  sourceURL?: string
  resumeAt = 0
  /** Своя громкость в Web Audio: выравнивание ReplayGain и кроссфейд, до общего эквалайзера. */
  level?: GainNode
  /** Громкость этого трека после выравнивания. */
  trackVolume = 1

  /**
   * `shared` — элемент идёт через Web Audio (эквалайзер, фейды), и ему нужен CORS. Интернет-радио
   * CORS обычно не отдаёт: такой поток через Web Audio звучал бы тишиной, поэтому для него — свой
   * элемент мимо эквалайзера.
   */
  constructor(shared = true) {
    this.element.preload = 'auto'
    if (shared) this.element.crossOrigin = 'anonymous'
  }

  private request?: AbortController
  private objectURL?: string
  private asset?: string
  private failed = false
  ready?: Promise<boolean>

  get fetching() { return !!this.request }

  hold(song: Song, url: string, resumeAt = 0) {
    this.clearLocalSource()
    this.song = song
    this.sourceURL = url
    this.resumeAt = resumeAt
    if (platformName === 'linux' && url.startsWith('asset://localhost/')) {
      // WebKitGTK загружает asset: через Tauri, но GStreamer не открывает этот протокол как src аудио.
      if (this.element.hasAttribute('src')) {
        this.element.removeAttribute('src')
        this.element.load()
      }
      this.asset = url
      this.request = new AbortController()
      this.ready = this.loadLocalSource(url, this.request)
    } else {
      this.element.src = url
      this.element.load()
    }
  }

  private async loadLocalSource(url: string, request: AbortController): Promise<boolean> {
    try {
      const response = await fetch(url, { signal: request.signal })
      if (!response.ok) throw new Error(String(response.status))
      const blob = await response.blob()
      if (request.signal.aborted) return false
      this.objectURL = URL.createObjectURL(blob)
      this.element.src = this.objectURL
      this.element.load()
      return true
    } catch {
      if (!request.signal.aborted) this.discardFailedSource()
      return false
    } finally {
      if (this.request === request) this.request = undefined
    }
  }

  discardFailedSource() {
    if (!this.asset) return
    this.failed = true
    if (this.objectURL) URL.revokeObjectURL(this.objectURL)
    this.objectURL = undefined
  }

  readyForPlay() {
    if (this.failed && this.asset && this.song) this.hold(this.song, this.asset)
    return this.ready
  }

  private clearLocalSource() {
    this.request?.abort()
    this.request = undefined
    if (this.objectURL) URL.revokeObjectURL(this.objectURL)
    this.objectURL = undefined
    this.asset = undefined
    this.ready = undefined
    this.failed = false
  }

  release() {
    this.song = undefined
    this.sourceURL = undefined
    this.resumeAt = 0
    this.element.pause()
    this.element.removeAttribute('src')
    this.element.load()
    this.clearLocalSource()
  }
}

/** Кривая равной мощности: в середине кроссфейда громкость не проваливается, как при линейной. */
export function crossfadeCurve(points: number, fadeIn: boolean, from = 1): Float32Array<ArrayBuffer> {
  const curve = new Float32Array(new ArrayBuffer(points * 4))
  for (let index = 0; index < points; index++) {
    const progress = index / (points - 1)
    curve[index] = from * (fadeIn ? Math.sin((progress * Math.PI) / 2) : Math.cos((progress * Math.PI) / 2))
  }
  return curve
}

/**
 * Когда начинать следующий трек: с кроссфейдом — за его длительность до конца (не больше трети
 * трека); встык — в самый конец, а стык сглаживается микрокроссфейдом, чтобы не было щелчка.
 */
export function transitionPlan(fadeSeconds: number, duration: number, remaining: number) {
  if (fadeSeconds > 0) {
    const lead = Math.min(fadeSeconds, duration / 3)
    return remaining <= lead ? { delay: 0, overlap: Math.max(remaining, 0.05) } : undefined
  }
  // «Часы» тикают раз в 40 мс — точнее не попасть. Поэтому, когда до конца остаётся меньше
  // четверти секунды, ставим таймер ровно на момент окончания минус длину микрокроссфейда.
  if (remaining > AudioEngine.GAPLESS_WINDOW) return undefined
  return { delay: Math.max(remaining - AudioEngine.SEAM, 0), overlap: AudioEngine.SEAM }
}

/**
 * Звук: обычный <audio> как источник, дальше цепочка Web Audio —
 * у каждого элемента своя громкость (ReplayGain и кроссфейд), потом общий эквалайзер из семи фильтров.
 *
 * Элементов два: пока играет один, следующий трек уже качается во второй. Ближе к концу трека
 * второй элемент запускается заранее — с кроссфейдом или встык, без паузы между треками.
 */
export class AudioEngine {
  private decks = [new Deck(), new Deck(), new Deck(false)]
  private active = 0
  private context?: AudioContext
  private filters: BiquadFilterNode[] = []
  private analyser?: AnalyserNode
  private fadeSeconds = 0
  /** Идёт переход: уходящий элемент ещё звучит (затихает), новый уже играет. */
  private transition?: { from: number; timer: ReturnType<typeof setTimeout> }
  private startingTransition?: { deck: Deck }
  private clock?: ReturnType<typeof setInterval>

  /** За сколько секунд до конца ставить точный таймер стыка. */
  static readonly GAPLESS_WINDOW = 0.25
  /** Микрокроссфейд на стыке без паузы: убирает щелчок, на слух не заметен. */
  static readonly SEAM = 0.03
  private seamTimer?: ReturnType<typeof setTimeout>
  private static readonly TICK_MS = 40
  private volume = 1
  private eq: EqSettings = { enabled: false, gains: [...EQ_PRESETS.flat!] }
  /** Пауза поставлена нами (кнопкой, клавишей, концом очереди), а не движком окна. */
  private pausedOnPurpose = true

  onEvent?: (event: PlaybackEvent, position?: number, mediaError?: number) => void
  onContext?: (state: AudioContextState) => void
  onNaturalEnd?: (song: Song, url: string, duration: number) => void
  onEnded?: () => void
  /**
   * Переход начался раньше конца трека: следующий уже звучит. Плеер должен сдвинуть очередь
   * и вызвать load() с этим же треком — элемент при этом не перезапускается.
   */
  onAdvance?: () => void
  /** Можно ли переходить к подготовленному треку сейчас (не стоит ли таймер сна «в конце трека»). */
  canAdvance?: (songID: string) => boolean
  onTimeUpdate?: (position: number, duration: number) => void
  onStateChange?: (playing: boolean, buffering: boolean) => void
  onError?: (message: string) => void

  constructor() {
    this.decks.forEach((deck, index) => this.listen(deck, index))
    // Сквозные тесты смотрят на элементы напрямую; в сборку это не попадает.
    if (import.meta.env.DEV) (window as any).__engine = this
    document.addEventListener('visibilitychange', () => debugLog(`page ${document.visibilityState}`))
  }

  /** События интересны только от играющего элемента: второй в это время молча качает следующий трек. */
  private listen(deck: Deck, index: number) {
    const mine = () => this.deck === deck
    const element = deck.element
    element.addEventListener('loadedmetadata', () => {
      if (deck.resumeAt > 0) {
        element.currentTime = Number.isFinite(element.duration) ? Math.min(deck.resumeAt, element.duration) : deck.resumeAt
        deck.resumeAt = 0
      }
    })
    element.addEventListener('ended', () => {
      if (this.decks[index] !== deck || !element.ended) return
      if (deck.song && deck.sourceURL && fullyPlayed(element.played, element.duration)) this.onNaturalEnd?.(deck.song, deck.sourceURL, element.duration)
      // Уходящий элемент доиграл под новым — отпускаем его, переход закончен.
      if (this.transition?.from === index) return this.finishTransition()
      if (mine()) this.onEnded?.()
    })
    element.addEventListener('timeupdate', () => {
      if (!mine()) return
      this.onTimeUpdate?.(element.currentTime, element.duration || 0)
    })
    element.addEventListener('playing', () => {
      if (!mine()) return
      this.onStateChange?.(true, false)
      setTimeout(() => this.logLevel(), 1500)
    })
    element.addEventListener('pause', () => {
      if (!mine()) return
      // Движок окна может сам остановить звук — например, когда окно свернули. Музыка при этом
      // должна продолжаться, поэтому чужую паузу снимаем сразу же.
      if (!element.hasAttribute('src') || !element.paused) return
      if (!this.pausedOnPurpose && !element.ended) {
        debugLog('unexpected pause, resuming')
        void element.play().catch(() => this.onStateChange?.(false, false))
        return
      }
      this.onStateChange?.(false, false)
    })
    element.addEventListener('waiting', () => mine() && this.onStateChange?.(!element.paused, true))
    for (const name of ['play', 'playing', 'pause', 'waiting', 'stalled', 'suspend', 'ended', 'error'] as const) {
      element.addEventListener(name, () => {
        if (mine() && name !== 'suspend' && deck.songID) this.onEvent?.(name, Math.round(element.currentTime), element.error?.code)
        debugLog(`audio${index} ${name} t=${element.currentTime.toFixed(1)} ctx=${this.context?.state ?? '-'}`)
      })
    }
    element.addEventListener('error', () => {
      if (!element.error) return
      deck.discardFailedSource()
      if (!mine()) return
      this.onError?.(deck.songID && isWebTrack(deck.songID) ? t('Не удалось открыть аудиофайл. Проверьте ссылку и подключение к интернету.') : t('Не удалось воспроизвести трек. Проверь связь с сервером.'))
    })
  }

  private get deck() {
    return this.decks[this.active]!
  }

  /** Второй из двух обычных элементов; радио (третий) в смене треков не участвует. */
  private get spare() {
    return this.decks[this.active === 0 ? 1 : 0]!
  }

  private static readonly DIRECT = 2

  private get element() {
    return this.deck.element
  }

  /**
   * Граф Web Audio строится при первом запуске: до жеста пользователя браузер держит
   * AudioContext усыплённым, и создавать его раньше бессмысленно.
   */
  private ensureGraph() {
    if (this.context) return
    const context = new AudioContext()
    this.filters = EQ_BANDS.map((frequency, index) => {
      const filter = context.createBiquadFilter()
      filter.type = index === 0 ? 'lowshelf' : index === EQ_BANDS.length - 1 ? 'highshelf' : 'peaking'
      filter.frequency.value = frequency
      filter.Q.value = 1.1
      filter.gain.value = 0
      return filter
    })
    // Анализатор ничего не меняет в звуке: по нему отладочный журнал видит, что сигнал реально идёт,
    // а не тишина от источника, который Web Audio счёл чужим, — и по нему рисуется визуализатор.
    const analyser = context.createAnalyser()
    // Сильнее сглаживание между кадрами анализа (по умолчанию 0,8): визуализатор не дрожит.
    analyser.smoothingTimeConstant = 0.86
    this.analyser = analyser
    const chain: AudioNode[] = [...this.filters, analyser]
    chain.forEach((node, index) => chain[index + 1] && node.connect(chain[index + 1]!))
    analyser.connect(context.destination)
    // Оба элемента идут в один эквалайзер, но каждый — через свою громкость: на кроссфейде
    // один затихает, другой нарастает.
    for (const deck of this.decks.slice(0, AudioEngine.DIRECT)) {
      deck.level = context.createGain()
      deck.level.gain.value = deck.trackVolume
      context.createMediaElementSource(deck.element).connect(deck.level)
      deck.level.connect(this.filters[0]!)
    }
    context.onstatechange = () => {
      this.onContext?.(context.state)
      debugLog(`context ${context.state}`)
      if (!this.pausedOnPurpose && this.active !== AudioEngine.DIRECT && context.state !== 'running' && context.state !== 'closed') {
        void context.resume().catch(() => {})
      }
    }
    this.context = context
    this.applyEq()
  }

  async load(url: string, song: Song, mode: ReplayGainMode, autoplay: boolean, external = false, position = 0) {
    // Переход уже запустил этот трек заранее — он играет, трогать его не нужно.
    if (!position && this.transition && this.deck.songID === song.id && !this.element.paused) {
      this.deck.trackVolume = replayGainVolume(mode, song)
      return
    }
    this.finishTransition()
    this.pausedOnPurpose = true
    // Чужой сайт может отдавать музыку без CORS. В Web Audio такой поток был бы беззвучным.
    const direct = external || song.id.startsWith('radio:')
    if (direct || this.active === AudioEngine.DIRECT) {
      this.deck.release()
      this.active = direct ? AudioEngine.DIRECT : 0
      this.deck.hold(song, url)
    } else if (this.spare.songID === song.id) {
      // Трек уже скачан во второй элемент — играем его, а не начинаем загрузку заново.
      debugLog(`swap to prepared deck ${1 - this.active}`)
      this.deck.release()
      this.active = 1 - this.active
    } else {
      this.deck.hold(song, url)
    }
    this.deck.trackVolume = replayGainVolume(mode, song)
    this.setLevel(this.deck, this.deck.trackVolume)
    this.setVolume(this.volume)
    if (position > 0) this.seek(position)
    if (autoplay) await this.play()
    else if (this.deck.ready) await this.deck.ready
  }

  // MARK: - Переходы между треками

  /** Часы переходов идут, пока что-то играет: раз в 40 мс смотрят, сколько осталось до конца. */
  private startClock() {
    this.clock ??= setInterval(() => this.tick(), AudioEngine.TICK_MS)
  }

  private stopClock() {
    clearInterval(this.clock)
    this.clock = undefined
  }

  private tick() {
    const element = this.element
    if (this.context?.state !== 'running' || this.active === AudioEngine.DIRECT || element.paused || this.transition || this.startingTransition) return
    const duration = element.duration
    if (!Number.isFinite(duration) || duration <= 0) return
    const remaining = (duration - element.currentTime) / this.rate
    const spare = this.spare
    const ready = !!spare.songID && spare.element.readyState >= HTMLMediaElement.HAVE_FUTURE_DATA
    if (!ready || this.canAdvance?.(spare.songID!) === false || this.seamTimer) return
    const plan = transitionPlan(this.fadeSeconds, duration / this.rate, remaining)
    if (!plan) return
    if (plan.delay === 0) {
      void this.startTransition(plan.overlap)
      return
    }
    this.seamTimer = setTimeout(() => {
      this.seamTimer = undefined
      const secondsLeft = (element.duration - element.currentTime) / this.rate
      if (this.context?.state === 'running' && !element.paused && secondsLeft <= AudioEngine.GAPLESS_WINDOW &&
          spare.songID && this.canAdvance?.(spare.songID) !== false) void this.startTransition(plan.overlap)
    }, plan.delay * 1000)
  }

  /** Запускает подготовленный трек с кроссфейдом длиной `overlap` секунд (на стыке — микрокроссфейд). */
  private async startTransition(overlap: number) {
    const from = this.active
    const outgoing = this.deck
    const incoming = this.spare
    incoming.element.currentTime = 0
    this.setLevel(incoming, 0)
    const attempt = { deck: incoming }
    this.startingTransition = attempt
    try {
      await incoming.element.play()
    } catch {
      if (this.startingTransition === attempt) {
        this.startingTransition = undefined
        incoming.release()
      }
      return
    }
    if (this.startingTransition !== attempt) return
    this.startingTransition = undefined
    if (!incoming.songID || this.canAdvance?.(incoming.songID) === false) {
      incoming.element.pause()
      return
    }
    // Уходящий трек сохраняет громкость до подтверждения запуска следующего.
    overlap = Math.min(overlap, Math.max((outgoing.element.duration - outgoing.element.currentTime) / this.rate, AudioEngine.SEAM))
    debugLog(`transition ${overlap.toFixed(2)}s → deck ${1 - from}`)
    this.rampLevel(incoming, crossfadeCurve(64, true, incoming.trackVolume), overlap)
    this.rampLevel(outgoing, crossfadeCurve(64, false, outgoing.level?.gain.value ?? outgoing.trackVolume), overlap)
    this.active = 1 - from
    if (import.meta.env.DEV) (window as any).__transitions = [...((window as any).__transitions ?? []), { at: performance.now(), overlap, outgoingLeft: outgoing.element.duration - outgoing.element.currentTime }]
    // Уходящий отпускается, когда доиграет; таймер — на случай, если «ended» не придёт.
    const timer = setTimeout(() => this.finishTransition(), (overlap + 1.5) * 1000)
    this.transition = { from, timer }
    this.onAdvance?.()
  }

  private cancelTransitionStart() {
    clearTimeout(this.seamTimer)
    this.seamTimer = undefined
    this.startingTransition?.deck.element.pause()
    this.startingTransition = undefined
  }

  private finishTransition() {
    this.cancelTransitionStart()
    const transition = this.transition
    if (!transition) return
    this.transition = undefined
    clearTimeout(transition.timer)
    this.decks[transition.from]!.release()
    const pending = this.pendingPrepare
    this.pendingPrepare = undefined
    if (pending) this.prepare(pending.url, pending.song, pending.mode)
  }

  private setLevel(deck: Deck, value: number) {
    const level = deck.level
    if (!level || !this.context) return
    level.gain.cancelScheduledValues(0)
    level.gain.setValueAtTime(value, this.context.currentTime)
  }

  private rampLevel(deck: Deck, curve: Float32Array<ArrayBuffer>, seconds: number) {
    const level = deck.level
    if (!level || !this.context) return
    const now = this.context.currentTime
    level.gain.cancelScheduledValues(0)
    level.gain.setValueAtTime(curve[0]!, now)
    level.gain.setValueCurveAtTime(curve, now + 0.005, Math.max(seconds, 0.05))
  }

  /**
   * Отпускает файл трека, если он загружен в один из элементов: на Windows открытый файл
   * не удалить. Если это играющий трек, звук останавливается — его файл сейчас исчезнет.
   */
  forget(songID: string) {
    for (const deck of this.decks) {
      if (deck.songID !== songID) continue
      if (deck === this.startingTransition?.deck) this.cancelTransitionStart()
      if (deck === this.deck) this.pausedOnPurpose = true
      deck.release()
    }
  }

  /** Подготовка, отложенная до конца перехода: второй элемент ещё доигрывает уходящий трек. */
  private pendingPrepare?: { url: string; song: Song; mode: ReplayGainMode }

  /** Готовит следующий трек заранее; повторный вызов с тем же треком ничего не делает. */
  prepare(url: string, song: Song, mode: ReplayGainMode, external = false) {
    if (this.active === AudioEngine.DIRECT || external || song.id.startsWith('radio:')) return
    if (this.transition) {
      this.pendingPrepare = { url, song, mode }
      return
    }
    // Громкость по ReplayGain известна заранее — кроссфейд нарастает сразу к нужному уровню.
    this.spare.trackVolume = replayGainVolume(mode, song)
    if (this.spare.songID === song.id || this.deck.songID === song.id) return
    this.cancelTransitionStart()
    debugLog(`prepare next in deck ${1 - this.active}`)
    this.spare.hold(song, url)
  }

  clearPrepared() {
    this.cancelTransitionStart()
    this.pendingPrepare = undefined
    if (!this.transition && this.spare.songID) this.spare.release()
  }

  reset() {
    this.pendingPrepare = undefined
    this.pause()
    for (const deck of this.decks) {
      if (deck.songID) deck.release()
    }
    this.active = 0
  }

  outputInfo(songID: string) {
    if (this.deck.songID !== songID) return undefined
    const direct = this.active === AudioEngine.DIRECT
    return {
      route: 'system-default', path: direct ? 'direct' : 'web-audio',
      contextState: direct ? undefined : this.context?.state,
      playerVolume: this.element.muted ? 0 : this.element.volume,
      eqEnabled: !direct && this.eq.enabled, fadeSeconds: direct ? 0 : this.fadeSeconds,
    }
  }

  restoreOutput(songID: string) {
    const { sourceURL, trackVolume, song } = this.deck
    if (!song || song.id !== songID || !sourceURL) return false
    const autoplay = !this.pausedOnPurpose && !this.element.ended
    const direct = this.active === AudioEngine.DIRECT
    const position = songID.startsWith('radio:') ? 0 : this.position
    // Узел MediaElementSource связан с одним элементом навсегда. Для нового графа нужны новые элементы.
    const previousDecks = this.decks
    this.stopClock()
    this.pendingPrepare = undefined
    this.finishTransition()
    this.decks = [new Deck(), new Deck(), new Deck(false)]
    this.active = direct ? AudioEngine.DIRECT : 0
    previousDecks.forEach(deck => deck.release())
    if (this.context) {
      this.context.onstatechange = null
      void this.context.close().catch(() => {})
    }
    this.context = undefined
    this.filters = []
    this.analyser = undefined
    this.decks.forEach((deck, index) => this.listen(deck, index))
    this.setVolume(this.volume)
    this.setRate(this.rate)
    this.deck.trackVolume = trackVolume
    this.deck.hold(song, sourceURL, position)
    this.pausedOnPurpose = !autoplay
    if (autoplay) void this.play()
    return true
  }

  async play() {
    const deck = this.deck
    const songID = deck.songID
    const ready = deck.readyForPlay()
    this.pausedOnPurpose = false
    if (this.active === AudioEngine.DIRECT) this.stopClock()
    else {
      this.ensureGraph()
      this.startClock()
    }
    if (ready && deck.fetching) this.onStateChange?.(true, true)
    if (this.active !== AudioEngine.DIRECT && this.context && this.context.state !== 'running') {
      try { await this.context.resume() } catch {
        if (deck === this.deck && !this.pausedOnPurpose) this.onError?.(t('Не удалось начать воспроизведение.'))
        return
      }
    }
    const loaded = ready ? await ready : true
    if (this.pausedOnPurpose || deck !== this.deck || deck.songID !== songID || deck.ready !== ready) return
    if (!loaded) {
      this.onStateChange?.(false, false)
      this.onError?.(t('Не удалось открыть аудиофайл на компьютере.'))
      return
    }
    const element = deck.element
    try {
      await element.play()
    } catch (error) {
      // Браузер отменяет ещё не завершившийся play(), если пользователь уже нажал паузу или сменил источник.
      if (error instanceof DOMException && error.name === 'AbortError') return
      this.onError?.(t('Не удалось начать воспроизведение.'))
    }
  }

  pause() {
    this.pausedOnPurpose = true
    // Пауза посреди кроссфейда — уходящий трек больше не нужен, иначе он доиграл бы в тишине паузы.
    this.finishTransition()
    this.setLevel(this.deck, this.deck.trackVolume)
    this.stopClock()
    this.element.pause()
    if (this.deck.fetching) this.onStateChange?.(false, false)
  }

  seek(position: number) {
    if (!Number.isFinite(position)) return
    this.finishTransition()
    this.setLevel(this.deck, this.deck.trackVolume)
    if (this.element.readyState === HTMLMediaElement.HAVE_NOTHING) this.deck.resumeAt = position
    else this.element.currentTime = position
  }

  get position() {
    return this.deck.resumeAt || this.element.currentTime
  }

  get duration() {
    return this.element.duration || 0
  }

  get playing() {
    return !this.element.paused || (this.deck.fetching && !this.pausedOnPurpose)
  }

  private rate = 1

  /**
   * Скорость воспроизведения (аудиокниги, длинные миксы): 0,5–2×, высота тона сохраняется —
   * голос не становится «мультяшным». Действует на оба элемента, чтобы переход не сбрасывал её.
   */
  setRate(rate: number) {
    this.rate = Math.min(Math.max(rate, 0.5), 2)
    for (const deck of this.decks) {
      deck.element.preservesPitch = true
      deck.element.defaultPlaybackRate = this.rate
      deck.element.playbackRate = this.rate
    }
  }

  /**
   * Плавно убавляет звук до тишины за `seconds` и ставит паузу — таймер сна не обрывает музыку.
   * После паузы громкость трека возвращается: следующее «играть» звучит как обычно.
   */
  fadeOutAndPause(seconds: number): Promise<void> {
    const deck = this.deck
    if (this.element.paused) return Promise.resolve()
    if (this.active === AudioEngine.DIRECT || !deck.level) {
      // Внешний поток идёт мимо Web Audio — затухаем громкостью самого элемента.
      const element = this.element
      const start = element.volume
      const steps = Math.max(1, Math.round(seconds * 10))
      return new Promise((resolve) => {
        let step = 0
        const timer = setInterval(() => {
          step++
          element.volume = start * Math.cos(((step / steps) * Math.PI) / 2)
          if (step < steps) return
          clearInterval(timer)
          this.pause()
          element.volume = start
          resolve()
        }, 100)
      })
    }
    this.rampLevel(deck, crossfadeCurve(64, false, deck.level.gain.value), seconds)
    return new Promise((resolve) =>
      setTimeout(() => {
        this.pause()
        this.setLevel(deck, deck.trackVolume)
        resolve()
      }, seconds * 1000),
    )
  }

  /** Системная громкость окна; выравнивание по ReplayGain и кроссфейд живут отдельно, в узлах элементов. */
  setVolume(volume: number) {
    this.volume = Math.min(Math.max(volume, 0), 1)
    // Подготовленный элемент держим на той же громкости: иначе переход прозвучит скачком.
    for (const deck of this.decks) deck.element.volume = this.volume
  }

  setFadeSeconds(seconds: number) {
    this.fadeSeconds = Math.max(0, seconds)
  }

  setEq(settings: EqSettings) {
    this.eq = settings
    this.applyEq()
  }

  private applyEq() {
    this.filters.forEach((filter, index) => {
      filter.gain.value = this.eq.enabled ? this.eq.gains[index] ?? 0 : 0
    })
  }


  /**
   * Спектр на выходе эквалайзера для визуализатора: громкость по частотам, 0–255.
   * Внешний поток идёт мимо Web Audio, и для него спектра нет — тогда false.
   */
  readSpectrum(into: Uint8Array<ArrayBuffer>): boolean {
    if (!this.analyser || this.active === AudioEngine.DIRECT || this.element.paused) return false
    this.analyser.getByteFrequencyData(into)
    return true
  }

  get spectrumSize() {
    return this.analyser?.frequencyBinCount ?? 0
  }

  get sampleRate() {
    return this.context?.sampleRate ?? 44100
  }

  /** Уровень сигнала на выходе цепочки — только для отладочного журнала. */
  private logLevel() {
    const analyser = this.analyser
    if (!analyser || this.element.paused) return
    const samples = new Float32Array(analyser.fftSize)
    analyser.getFloatTimeDomainData(samples)
    const rms = Math.sqrt(samples.reduce((sum, value) => sum + value * value, 0) / samples.length)
    debugLog(`output level rms=${rms.toFixed(4)} src=${this.element.currentSrc.split(':')[0]}`)
  }
}
