import { useEffect, useState } from 'react'
import { coverUrl, store, useStore } from '../state/store'
import { isDesktop } from '../platform'
import { Cover } from './Cover'
import { Icon } from './Icon'
import { Lyrics } from './LyricsPanel'
import { UpcomingList } from './QueuePanel'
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
  const { queue, settings, playing, playlists, savedPlaylists, starredIds, offline, client } = useStore()
  const song = queue?.current?.song
  const cover = useBigCover(song?.coverArt)
  const [side, setSide] = useState<Side>(() => window.matchMedia('(min-width: 1100px)').matches ? 'queue' : 'player')
  const [fullscreen, setFullscreen] = useState(false)

  const origin = queue?.current?.origin
  const playlist = origin && (playlists.find((one) => one.id === origin.playlistId) ?? savedPlaylists[origin.playlistId]?.playlist)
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

  return (
    <div className="now-playing fixed inset-0 z-30 flex flex-col text-white" role="dialog" aria-label={t('Сейчас играет')}>
      <LivingBackground cover={cover} />
      {settings.visualizer && (
        <Visualizer style={settings.visualizerStyle} className="pointer-events-none absolute inset-x-0 bottom-0 h-40 w-full opacity-40" />
      )}

      <header data-tauri-drag-region className="relative flex items-center gap-2 px-5 pb-2 pt-4">
        <span className="titlebar-space w-16" data-tauri-drag-region />
        <button onClick={onClose} className="icon-btn text-white/80 hover:text-white" title={t('Свернуть плеер')} aria-label={t('Свернуть плеер')}>
          <Icon name="chevronDown" size={18} />
        </button>
        <div className="flex-1" data-tauri-drag-region />
        <div className="flex rounded-full bg-white/10 p-1 backdrop-blur" role="tablist">
          {(['player', 'lyrics', 'queue'] as Side[]).map((value) => (
            <button
              key={value}
              role="tab"
              aria-selected={shown === value}
              onClick={() => setSide(value)}
              className={`rounded-full px-4 py-1 text-sm transition-colors ${shown === value ? 'bg-white/20 text-white' : 'text-white/70 hover:text-white'}`}
            >
              {value === 'lyrics' ? t('Текст') : value === 'queue' ? t('Очередь') : t('Плеер')}
            </button>
          ))}
        </div>
        <div className="flex-1" data-tauri-drag-region />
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

      <div className={`stage-body relative min-h-0 flex-1 ${shown === 'player' ? '' : 'with-panel'}`}>
        <div className="stage-main">
          <div className="stage-turntable">
            <div className={`stage-art ${settings.playerArtwork === 'cover' ? 'stage-cover' : 'stage-record'}`} aria-hidden="true">
              <div className="stage-label" style={{ animationPlayState: playing ? 'running' : 'paused' }}>
                {cover ? <img src={cover} alt="" draggable={false} /> : <Cover id={song.coverArt} size={300} fluid rounded="" />}
              </div>
            </div>
            <div className="stage-art-options" role="group" aria-label={t('Оформление плеера')}>
              {(['record', 'cover'] as const).map((mode) =>
                <button key={mode} aria-pressed={settings.playerArtwork === mode} onClick={() => store.update({ playerArtwork: mode })}>
                  {mode === 'record' ? t('Пластинка') : t('Обложка')}
                </button>)}
            </div>
          </div>
          <section className="stage-notes">
            {song.album && <button className="stage-album" disabled={!song.albumId} onClick={() => { onClose(); store.openAlbumOf(song) }}>
              <Icon name="album" size={14} /><span>{song.album}</span>{song.albumId && <Icon name="chevronRight" size={13} />}
            </button>}
            <div className="stage-heading">
              <h1 className="stage-title">{song.title}</h1>
              {client && !offline && !song.id.startsWith('local:') && !song.streamUrl &&
                <button className="stage-heart icon-btn" aria-pressed={starredIds.has(song.id)} aria-label={starredIds.has(song.id) ? t('Убрать из избранного') : t('В избранное')} onClick={() => void store.toggleStar(song)}>
                  <Icon name={starredIds.has(song.id) ? 'heartFilled' : 'heart'} />
                </button>}
            </div>
            <button disabled={!song.artistId} className="stage-artist" onClick={() => { onClose(); store.openArtistOf(song) }}>
              {song.artist ?? t('Неизвестный исполнитель')}
            </button>
            {playlist && origin && <button className="stage-source" onClick={() => { onClose(); store.open({ kind: 'playlist', playlist, focusTrack: { ...origin } }) }}>
              <Icon name="playlist" size={14} /><span>{t('Вернуться в плейлист «{name}»', { name: playlist.name })}</span>
            </button>}
            <StageTimeline />
            <Transport large />
            <div className="stage-volume">
              <Icon name={settings.volume === 0 ? 'mute' : 'volume'} size={14} />
              <Slider value={settings.volume} max={1} step={0.01} onChange={(volume) => store.update({ volume })} label={t('Громкость')} className="slider-on-dark w-32" />
            </div>
            {next && shown !== 'queue' && <button className="stage-next" onClick={() => setSide('queue')}>
              <small>{t('Дальше')}</small><strong>{next.song.title}</strong><Icon name="chevronRight" size={16} />
            </button>}
          </section>
        </div>
        {shown !== 'player' && <aside className={`stage-side ${shown === 'lyrics' ? 'lyrics-fade' : ''}`} aria-label={shown === 'lyrics' ? t('Текст') : t('Очередь')}>
          <h2>{shown === 'lyrics' ? t('Текст') : t('Очередь')}</h2>
          {shown === 'lyrics' ? <Lyrics large /> : <>
            <div className="stage-queue-current">
              <Cover id={song.coverArt} size={42} />
              <div className="min-w-0"><small>{t('Сейчас играет')}</small><strong className="block truncate">{song.title}</strong></div>
            </div>
            <UpcomingList onDark />
          </>}
        </aside>}
      </div>
    </div>
  )
}
