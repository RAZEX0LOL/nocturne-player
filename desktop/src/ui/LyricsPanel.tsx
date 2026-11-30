import { useEffect, useRef, type CSSProperties } from 'react'
import { store, useStore, useTransport } from '../state/store'
import { Icon } from './Icon'
import { t } from '../i18n'

/**
 * Текст песни. Синхронизированный текст подсвечивает текущую строку и сам едет за ней,
 * а по строке можно перемотать — как в приложении на iPhone. Крупный вариант — для
 * полноэкранного плеера: строки как в «Музыке» Apple, прошедшие и будущие приглушены.
 */
export function Lyrics({ large = false }: { large?: boolean }) {
  const { queue, lyrics, settings } = useStore()
  const { position } = useTransport()
  const song = queue?.current?.song
  const container = useRef<HTMLDivElement>(null)

  useEffect(() => {
    void store.loadLyrics()
  }, [song?.id])

  const mine = lyrics?.songID === song?.id ? lyrics : undefined
  const lines = mine?.lines ?? []
  const synced = mine?.synced === true
  const now = position * 1000
  const active = synced ? lines.reduce((found, line, index) => ((line.start ?? Infinity) <= now ? index : found), -1) : -1

  // Активную строку держим в виду: иначе текст надо листать руками.
  useEffect(() => {
    if (active < 0) return
    const line = container.current?.querySelector<HTMLElement>(`[data-line="${active}"]`)
    const scroller = line?.closest<HTMLElement>('[data-lyrics-scroll]')
    if (!line || !scroller) return
    const behavior = window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth'
    const bounds = scroller.getBoundingClientRect()
    const zoom = scroller.offsetHeight ? bounds.height / scroller.offsetHeight : 1
    const top = (line.getBoundingClientRect().top - bounds.top) / zoom + scroller.scrollTop
    scroller.scrollTo({ top: top - (scroller.clientHeight - line.offsetHeight) / 2, behavior })
  }, [active, song?.id, settings.lyricsScale])

  const hint = large ? 'text-lg text-white/60' : 'text-sm text-secondary'
  if (!song) return <p className={hint}>{t('Ничего не играет.')}</p>
  if (lyrics?.songID !== song.id || lyrics.state === 'loading') return <p className={hint}>{t('Загружаем текст…')}</p>
  if (lyrics.state === 'failed')
    return (
      <div className="space-y-2">
        <p className={hint}>{t('Не удалось загрузить текст.')}</p>
        <button onClick={() => void store.loadLyrics()} className="btn">
          {t('Попробовать снова')}
        </button>
      </div>
    )
  // LRCLIB выключен — предлагаем включить прямо здесь, а не прятать это в настройках.
  const offerLrclib = !settings.lrclib && (
    <div className={large ? 'flex flex-col items-center gap-3' : 'space-y-2'}>
      <p className={large ? 'max-w-sm text-sm text-white/50' : 'text-xs text-secondary'}>
        {t('Navidrome не нашёл текст. Можно поискать в открытой базе lrclib.net — туда уйдут название и исполнитель.')}
      </p>
      <button
        className="btn"
        onClick={() => {
          store.update({ lrclib: true })
          void store.loadLyrics(true)
        }}
      >
        {t('Искать в LRCLIB')}
      </button>
    </div>
  )
  if (!lines.length)
    return large ? (
      <div className="flex min-h-full flex-col items-center justify-center gap-3 py-4 text-center text-white/80">
        <Icon name="lyrics" size={36} />
        <p className="text-lg">{t('Для этого трека нет текста')}</p>
        {offerLrclib}
      </div>
    ) : (
      <div className="space-y-3">
        <p className={hint}>{t('Navidrome не нашёл текст для этого трека.')}</p>
        {offerLrclib}
      </div>
    )

  return (
    <div ref={container} className={`song-lyrics ${large ? 'song-lyrics-large' : ''} ${synced ? 'is-synced' : ''}`}
      style={{ '--lyrics-scale': settings.lyricsScale, textAlign: settings.lyricsAlign } as CSSProperties}>
      {lines.map((line, index) => synced && line.start !== undefined && line.value?.trim()
        ? <button key={index} type="button" className="lyric-line" data-line={index} aria-current={active === index ? 'time' : undefined}
            onClick={() => store.seek(line.start! / 1000)}>{line.value}</button>
        : <p key={index} className="lyric-line" data-line={index}>{line.value || '\u00a0'}</p>)}
    </div>
  )
}

export function LyricsPanel({ onClose }: { onClose: () => void }) {
  const { queue } = useStore()
  const song = queue?.current?.song
  return (
    <aside className="content-layer flex w-80 shrink-0 flex-col border-l border-stroke">
      <div className="flex items-center justify-between px-4 py-3">
        <h2 className="truncate text-base font-semibold">{song?.title ?? t('Текст песни')}</h2>
        <button onClick={onClose} className="icon-btn shrink-0" title={t('Скрыть')} aria-label={t('Скрыть')}>
          <Icon name="close" size={12} />
        </button>
      </div>
      <div data-lyrics-scroll className="flex-1 overflow-y-auto px-4 pb-6">
        <Lyrics />
      </div>
    </aside>
  )
}
