import { useEffect, useRef, useState, type PointerEvent } from 'react'
import { coverUrl, store, useStore } from '../state/store'
import { appVersion, isDesktop, openSoundSettings } from '../platform'
import { Cover, SongArtwork, albumArtworkLabel } from './Cover'
import { Icon } from './Icon'
import { Lyrics } from './LyricsPanel'
import { UpcomingList } from './QueuePanel'
import { isMac, isWindows } from '../native'
import { SpeedButton } from './Player'
import { Slider } from './Slider'
import { Visualizer } from './Visualizer'
import { StageTimeline, Transport } from './Transport'
import { t } from '../i18n'

type Side = 'player' | 'lyrics' | 'queue'

/** Большая обложка играющего трека: та же, что в списках, но в высоком разрешении для фона. */
function useBigCover(id: string | undefined) {
  const { client, offline } = useStore()
  const [url, setUrl] = useState<string>()
  useEffect(() => {
    let cancelled = false
    setUrl(undefined)
    void coverUrl(id, offline ? undefined : client, 1200).then((address) => !cancelled && setUrl(address))
    return () => {
      cancelled = true
    }
  }, [id, client, offline])
  return url
}

/**
 * Живой фон: размытая обложка и три медленно плывущих пятна её цветов. Цвета считает Rust
 * (см. palette.rs), без них остаётся одна размытая обложка — тоже красиво.
 */
function LivingBackground({ cover }: { cover?: string }) {
  const { palette, settings } = useStore()
  const style = settings.playerBackground
  // «Однотонный» — один глубокий цвет обложки, «размытая обложка» — без плывущих пятен.
  const colors = style === 'living' && palette?.colors.length ? palette.colors : []
  const base = palette?.base ?? 'var(--layer)'
  return (
    <div className="pointer-events-none absolute inset-0 overflow-hidden" style={{ background: base }} aria-hidden>
      {cover && style !== 'solid' && (
        <img src={cover} alt="" draggable={false} className="absolute inset-0 h-full w-full scale-125 object-cover opacity-60 blur-[80px] saturate-150" />
      )}
      {colors.map((color, index) => (
        <div key={`${color}-${index}`} className={`blob blob-${index}`} style={{ background: color }} />
      ))}
      <div className="stage-scrim absolute inset-0" />
    </div>
  )
}

/**
 * Полноэкранный плеер «Сейчас играет»: крупная обложка, управление и текст песни на живом фоне
 * из цветов обложки. Открывается по клику на обложку в нижней панели, закрывается Esc.
 */
export function NowPlaying({ onClose, onMini }: { onClose: () => void; onMini: () => void }) {
  const { queue, settings, playing, playlists, savedPlaylists, deviceCollection, offline, client } = useStore()
  const song = queue?.current?.song
  const cover = useBigCover(song?.coverArt)
  const [side, setSide] = useState<Side>(() => window.matchMedia('(min-width: 1100px)').matches ? 'queue' : 'player')
  const [fullscreen, setFullscreen] = useState(false)
  const [outputMenu, setOutputMenu] = useState(false)
  const [version, setVersion] = useState<string>()
  useEffect(() => {
    if (outputMenu) void appVersion().then(setVersion).catch(() => {})
  }, [outputMenu])
  const [reportHint, setReportHint] = useState('')
  const [outputHint, setOutputHint] = useState(false)
  const outputTrigger = useRef<HTMLButtonElement>(null)
  const closeOutput = () => { setOutputMenu(false); setOutputHint(false); outputTrigger.current?.focus() }
  const closeButton = useRef<HTMLButtonElement>(null)
  const lastVolume = useRef(settings.volume || 1)
  const stage = useRef<HTMLDivElement>(null)
  const drag = useRef<{ id: number; x: number; y: number } | null>(null)
  const resetDrag = () => {
    drag.current = null
    stage.current?.style.removeProperty('--stage-pull')
  }
  function dragDistance(event: PointerEvent) {
    const start = drag.current
    if (!start || start.id !== event.pointerId) return 0
    const downward = event.clientY - start.y
    return downward > Math.abs(event.clientX - start.x) * 1.3 ? downward : 0
  }
  useEffect(() => {
    const previous = document.activeElement
    closeButton.current?.focus({ preventScroll: true })
    return () => {
      if (previous instanceof HTMLElement && previous.isConnected) previous.focus({ preventScroll: true })
    }
  }, [])

  const origin = queue?.current?.origin
  const playlist = origin && (deviceCollection.lists[origin.playlistId]?.playlist ?? playlists.find((one) => one.id === origin.playlistId) ?? savedPlaylists[origin.playlistId]?.playlist)
  const next = queue?.upcoming[0]
  const shown = side

  // Текст грузится сразу при открытии и смене трека, даже если открыта очередь: переключение
  // на вкладку «Текст» должно показать его без ожидания.
  useEffect(() => {
    void store.loadLyrics()
  }, [song?.id])

  const toggleFullscreen = async () => {
    if (!isDesktop()) return
    const { getCurrentWindow } = await import('@tauri-apps/api/window')
    const window = getCurrentWindow()
    const next = !(await window.isFullscreen())
    await window.setFullscreen(next)
    setFullscreen(next)
  }

  // Закрыли плеер — окно возвращается из полноэкранного режима.
  useEffect(
    () => () => {
      if (!isDesktop()) return
      void import('@tauri-apps/api/window').then(({ getCurrentWindow }) => getCurrentWindow().setFullscreen(false)).catch(() => {})
    },
    [],
  )

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'F11') {
        event.preventDefault()
        void toggleFullscreen()
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  })

  if (!song) return null
  const album = store.albumRoute(song)
  const albumName = album?.album.name || store.albumTag(song)
  const Art = album ? 'button' : 'div'
  const openAlbum = () => { onClose(); store.openAlbumOf(song) }

  return (
    <div ref={stage} className="now-playing fixed inset-0 z-30 flex flex-col text-white" role="dialog" aria-modal="true" aria-label={t('Сейчас играет')}
      onKeyDown={(event) => {
        if (event.key !== 'Tab') return
        const controls = [...event.currentTarget.querySelectorAll<HTMLElement>('button:enabled, input:enabled, select:enabled')]
          .filter((element) => element.tabIndex >= 0 && element.getClientRects().length > 0)
        const edge = event.shiftKey ? controls[0] : controls.at(-1)
        const wrap = event.shiftKey ? controls.at(-1) : controls[0]
        if (document.activeElement === edge && wrap) {
          event.preventDefault()
          wrap.focus({ preventScroll: true })
        }
      }}>
      <LivingBackground cover={cover} />
      {settings.visualizer && (
        <Visualizer style={settings.visualizerStyle} className="pointer-events-none absolute inset-x-0 bottom-0 h-40 w-full opacity-40" />
      )}

      <header className="stage-header"
        onPointerDown={(event) => {
          if (!event.isPrimary || event.button !== 0 || (event.target as Element).closest('button, [data-tauri-drag-region]')) return
          drag.current = { id: event.pointerId, x: event.clientX, y: event.clientY }
          event.currentTarget.setPointerCapture(event.pointerId)
        }}
        onPointerMove={(event) => {
          if (drag.current?.id !== event.pointerId) return
          const distance = dragDistance(event)
          stage.current?.style.setProperty('--stage-pull', `${Math.min(distance / 2, 54)}px`)
        }}
        onPointerUp={(event) => {
          const dismiss = dragDistance(event) >= 60
          resetDrag()
          if (dismiss) onClose()
        }}
        onPointerCancel={resetDrag} onLostPointerCapture={resetDrag}>
        <span className="titlebar-space w-16" data-tauri-drag-region />
        <button ref={closeButton} onClick={onClose} className="stage-close" aria-label={t('Свернуть плеер')}>
          <Icon name="chevronDown" size={18} /><span>{t('Свернуть плеер')}</span>
        </button>
        <div className="stage-grip" aria-hidden="true"><i /></div>
        <button onClick={onMini} className="icon-btn text-white/80 hover:text-white" title={t('Мини-плеер')} aria-label={t('Мини-плеер')}>
          <Icon name="miniPlayer" size={16} />
        </button>
        {isDesktop() && (
          <button
            onClick={() => void toggleFullscreen()}
            className="icon-btn text-white/80 hover:text-white"
            title={fullscreen ? t('Выйти из полноэкранного режима') : t('Во весь экран (F11)')}
            aria-label={fullscreen ? t('Выйти из полноэкранного режима') : t('Во весь экран (F11)')}
          >
            <Icon name={fullscreen ? 'collapse' : 'expand'} size={16} />
          </button>
        )}
      </header>

      <div data-side={shown} className={`stage-body relative min-h-0 flex-1 ${shown === 'player' ? '' : 'with-panel'}`}>
        <div id="stage-player" className="stage-main">
          <div className="stage-turntable">
            <Art className={`stage-art ${settings.playerArtwork === 'cover' ? 'stage-cover' : 'stage-record'}`} aria-hidden={album ? undefined : true}
              aria-label={album ? albumArtworkLabel(album.album.name) : undefined} title={album ? albumArtworkLabel(album.album.name) : undefined}
              onClick={album ? openAlbum : undefined}>
              <div className="stage-label" style={{ animationPlayState: playing ? 'running' : 'paused' }}>
                {cover ? <img src={cover} alt="" draggable={false} /> : <Cover id={song.coverArt} size={300} fluid rounded="" />}
              </div>
            </Art>
            <div className="stage-art-options" role="group" aria-label={t('Оформление плеера')}>
              {(['record', 'cover'] as const).map((mode) =>
                <button key={mode} aria-pressed={settings.playerArtwork === mode} onClick={() => store.update({ playerArtwork: mode })}>
                  {mode === 'record' ? t('Пластинка') : t('Обложка')}
                </button>)}
            </div>
          </div>
          <section className="stage-notes">
            {albumName && <button className="stage-album" disabled={!album} onClick={openAlbum}>
              <Icon name="album" size={14} /><span>{albumName}</span>{album && <Icon name="chevronRight" size={13} />}
            </button>}
            <div className="stage-heading">
              <h1 className="stage-title" title={song.title}>{song.title}</h1>
              {(song.id.startsWith('local:') || (client && !offline)) && !song.streamUrl &&
                <button className="stage-heart icon-btn" aria-pressed={store.isFavorite(song)} aria-label={store.isFavorite(song) ? t('Убрать из избранного') : t('В избранное')} onClick={() => void store.toggleStar(song)}>
                  <Icon name={store.isFavorite(song) ? 'heartFilled' : 'heart'} />
                </button>}
            </div>
            <button disabled={!song.artistId} title={song.artist} className="stage-artist" onClick={() => { onClose(); store.openArtistOf(song) }}>
              {song.artist ?? t('Неизвестный исполнитель')}
            </button>
            {playlist && origin && <button className="stage-source" onClick={() => { onClose(); store.open({ kind: 'playlist', playlist, focusTrack: { ...origin } }) }}>
              <Icon name="playlist" size={14} /><span>{t('Вернуться в плейлист «{name}»', { name: playlist.name })}</span>
            </button>}
            <StageTimeline />
            <Transport large />
            {next && shown !== 'queue' && <button className="stage-next" onClick={() => setSide('queue')}>
              <small>{t('Дальше')}</small><strong>{next.song.title}</strong><Icon name="chevronRight" size={16} />
            </button>}
          </section>
        </div>
        {shown !== 'player' && <aside id="stage-panel" className="stage-side" aria-label={shown === 'lyrics' ? t('Текст') : t('Очередь')}>
          <h2>{shown === 'lyrics' ? t('Текст') : t('Очередь')}</h2>
          <div key={shown} className="stage-side-content" data-lyrics-scroll={shown === 'lyrics' || undefined}>
          {shown === 'lyrics' ? <Lyrics large /> : <>
            <div className="stage-queue-current">
              <SongArtwork song={song} size={42} beforeOpen={onClose} />
              <div className="min-w-0"><small>{t('Сейчас играет')}</small><strong className="block truncate">{song.title}</strong></div>
            </div>
            <UpcomingList onDark onOpenAlbum={onClose} />
          </>}
          </div>
        </aside>}
      </div>
      <div className="stage-tools" role="group" aria-label={t('Управление плеером')}>
        <div className="stage-tabs" role="tablist" aria-label={t('Вид плеера')}>
          {(['player', 'lyrics', 'queue'] as const).map((value, index, tabs) =>
            <button key={value} role="tab" aria-selected={shown === value} tabIndex={shown === value ? 0 : -1}
              aria-controls={value === 'player' ? 'stage-player' : shown === value ? 'stage-panel' : undefined}
              onClick={() => setSide(value)} onKeyDown={(event) => {
                const offset = event.key === 'ArrowRight' ? 1 : event.key === 'ArrowLeft' ? -1 : 0
                if (!offset && event.key !== 'Home' && event.key !== 'End') return
                event.preventDefault()
                const to = event.key === 'Home' ? 0 : event.key === 'End' ? tabs.length - 1 : (index + offset + tabs.length) % tabs.length
                setSide(tabs[to]!)
                event.currentTarget.parentElement?.querySelectorAll('button')[to]?.focus()
              }}>
              <Icon name={value === 'lyrics' ? 'lyrics' : value === 'queue' ? 'queue' : 'album'} size={16} />
              <span>{value === 'lyrics' ? t('Текст') : value === 'queue' ? t('Очередь') : t('Плеер')}</span>
            </button>)}
        </div>
        <div className="stage-tools-playback">
          <SpeedButton expanded />
          <button ref={outputTrigger} className="stage-tool" aria-haspopup="dialog" aria-expanded={outputMenu} aria-controls={outputMenu ? 'stage-output-menu' : undefined}
            onClick={() => { setOutputHint(false); setOutputMenu(!outputMenu) }}>
            <Icon name="headphones" size={17} /><span>{t('Вывод звука')}</span>
          </button>
          <div className="stage-volume">
            <button aria-label={settings.volume ? t('Выключить звук') : t('Включить звук')} onClick={() => {
              if (settings.volume) lastVolume.current = settings.volume
              store.update({ volume: settings.volume ? 0 : lastVolume.current })
            }}><Icon name={settings.volume === 0 ? 'mute' : 'volume'} size={17} /></button>
            <Slider value={settings.volume} max={1} step={0.01} onChange={(volume) => store.update({ volume })} label={t('Громкость')} className="slider-on-dark" />
          </div>
        </div>
        {outputMenu && <div className="stage-output-hint" id="stage-output-menu" role="dialog" aria-label={t('Вывод звука')}
          onKeyDown={(event) => { if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); closeOutput() } }}>
          <button autoFocus className="btn" onClick={async () => { if (await openSoundSettings()) closeOutput(); else setOutputHint(true) }}>{t('Выбрать устройство в системе')}</button>
          {outputHint && <span role="status">{t(isMac ? 'Выберите устройство в Системных настройках → Звук → Выход.' : isWindows ? 'Выберите устройство в Параметрах → Система → Звук → Вывод.' : 'Выберите устройство в настройках звука или в регуляторе громкости PulseAudio.')}</span>}
          <button type="button" className="btn" onClick={() => { store.reportLostSound(song, version); setReportHint('') }}>{t('Пропал звук')}</button>
          {store.soundReport && <button className="btn" onClick={async () => {
            try { await navigator.clipboard.writeText(JSON.stringify(store.soundReport, null, 2)); setReportHint(t('Скопировано')) }
            catch { setReportHint(t('Не удалось скопировать отчёт.')) }
          }}>{t('Скопировать отчёт о звуке')}</button>}
          {reportHint && <span role="status">{reportHint}</span>}
          <button className="output-dismiss" onClick={closeOutput} aria-label={t('Закрыть')}><Icon name="close" size={14} /></button>
        </div>}
      </div>
    </div>
  )
}
