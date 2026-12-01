import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import brandIcon from '../src-tauri/icons/64x64.png'
import { store, useStore, type View } from './state/store'
import { Connect } from './ui/Connect'
import { Icon, type IconName } from './ui/Icon'
import { InfoBar } from './ui/InfoBar'
import { Player, type Panel } from './ui/Player'
import { NowPlaying } from './ui/NowPlaying'
import { openMiniPlayer } from './shell'
import { LyricsPanel } from './ui/LyricsPanel'
import { QueuePanel } from './ui/QueuePanel'
import { SettingsView } from './ui/SettingsView'
import { SidebarPlaylists } from './ui/SidebarPlaylists'
import { DialogHost } from './ui/Dialogs'
import { DragGhost } from './ui/DragGhost'
import { SmartEditor } from './ui/SmartEditor'
import { CommandPalette } from './ui/CommandPalette'
import {
  DownloadsView,
  LocalView,
  AlbumsView,
  AlbumView,
  ArtistsView,
  ArtistView,
  FavoritesView,
  GenresView,
  GenreView,
  HomeView,
  RadioView,
  PlaylistsView,
  PlaylistView,
  SearchView,
} from './ui/Views'
import { t } from './i18n'
import { modKey } from './native'

interface Section {
  view: View
  /** Русское название как ключ: перевод берётся при показе, иначе смена языка не доходит до меню. */
  label: string
  icon: IconName
}

const HOME: Section = { view: { kind: 'home' }, label: 'Главная', icon: 'home' }
const SEARCH: Section = { view: { kind: 'search' }, label: 'Поиск', icon: 'search' }
const LOCAL: Section = { view: { kind: 'local' }, label: 'На компьютере', icon: 'computer' }
const DOWNLOADS: Section = { view: { kind: 'downloads' }, label: 'Загрузки', icon: 'download' }
const SERVER: Section[] = [
  { view: { kind: 'albums' }, label: 'Альбомы', icon: 'album' },
  { view: { kind: 'artists' }, label: 'Артисты', icon: 'artist' },
  { view: { kind: 'playlists' }, label: 'Плейлисты', icon: 'playlist' },
  { view: { kind: 'favorites' }, label: 'Избранное', icon: 'heart' },
  { view: { kind: 'genres' }, label: 'Жанры', icon: 'genre' },
  { view: { kind: 'radio' }, label: 'Радио', icon: 'radio' },
]

/** Без сервера — только своя музыка; без связи — то, что на диске; иначе всё. */
function sectionsFor(serverless: boolean, offline: boolean): Section[] {
  if (serverless) return [LOCAL, SEARCH]
  if (offline) return [HOME, LOCAL, DOWNLOADS, SEARCH, ...SERVER.filter((section) => section.view.kind === 'playlists')]
  return [HOME, SEARCH, LOCAL, DOWNLOADS, ...SERVER]
}

/** Раздел, к которому относится открытая страница: по нему подсвечивается пункт меню. */
const sectionOf: Record<View['kind'], View['kind']> = {
  home: 'home',
  local: 'local',
  downloads: 'downloads',
  search: 'search',
  albums: 'albums',
  album: 'albums',
  deviceAlbum: 'local',
  artists: 'artists',
  artist: 'artists',
  playlists: 'playlists',
  playlist: 'playlists',
  favorites: 'favorites',
  genres: 'genres',
  genre: 'genres',
  radio: 'radio',
  smart: 'playlists',
}

function Content({ view, onQueue }: { view: View; onQueue: () => void }) {
  switch (view.kind) {
    case 'home': return <HomeView onQueue={onQueue} />
    case 'local': return <LocalView />
    case 'downloads': return <DownloadsView />
    case 'search': return <SearchView />
    case 'albums': return <AlbumsView />
    case 'album': return <AlbumView album={view.album} />
    case 'deviceAlbum': return <AlbumView album={view.album} device />
    case 'artists': return <ArtistsView />
    case 'artist': return <ArtistView artist={view.artist} />
    case 'playlists': return <PlaylistsView />
    case 'playlist': return <PlaylistView playlist={view.playlist} focusTrack={view.focusTrack} />
    case 'favorites': return <FavoritesView />
    case 'genres': return <GenresView />
    case 'genre': return <GenreView genre={view.genre} />
    case 'radio': return <RadioView />
    case 'smart': return <SmartEditor id={view.id} />
  }
}

function isTyping(target: EventTarget | null) {
  const element = target as HTMLElement | null
  return element?.isContentEditable || element?.tagName === 'INPUT' || element?.tagName === 'SELECT' || element?.tagName === 'TEXTAREA'
}

export function App() {
  const { status, error, notice, view, history, serverless, offline, dragging, settings } = useStore()
  const [settingsOpen, setSettingsOpen] = useState(false)
  const [panel, setPanel] = useState<Panel>(null)
  const [nowPlaying, setNowPlaying] = useState(false)
  const [palette, setPalette] = useState(false)
  const main = useRef<HTMLElement>(null)
  const positions = useRef(new WeakMap<View, { top: number; width: number; anchor?: string; offset?: number }>())
  const remember = (element?: Element | null) => {
    if (!main.current || settingsOpen) return
    const anchor = element?.closest<HTMLElement>('[data-nav-anchor]')
    const previous = positions.current.get(view)
    positions.current.set(view, {
      top: main.current.scrollTop, width: main.current.clientWidth,
      anchor: anchor?.dataset.navAnchor ?? previous?.anchor,
      offset: anchor ? anchor.getBoundingClientRect().top - main.current.getBoundingClientRect().top : previous?.offset,
    })
  }

  useEffect(() => {
    void store.restore()
    // При запуске и потом раз в 6 часов: приложение с музыкой часто не закрывают неделями.
    void store.checkForUpdate()
    const timer = setInterval(() => void store.checkForUpdate(), 6 * 60 * 60 * 1000)
    return () => clearInterval(timer)
  }, [])

  // Переход на любую страницу (из палитры, меню трека, мини-плеера) закрывает настройки:
  // иначе страница открылась бы под ними, невидимой.
  useEffect(() => {
    setSettingsOpen(false)
    setNowPlaying(false)
  }, [view])

  useLayoutEffect(() => {
    const area = main.current
    if (!area) return
    const saved = settingsOpen ? undefined : positions.current.get(view)
    area.scrollTop = saved?.top ?? 0
    if (saved?.anchor) {
      const anchor = area.querySelector<HTMLElement>(`[data-nav-anchor="${CSS.escape(saved.anchor)}"]`)
      if (anchor) {
        anchor.focus({ preventScroll: true })
        if (saved.offset !== undefined && saved.width !== area.clientWidth) area.scrollTop += anchor.getBoundingClientRect().top - area.getBoundingClientRect().top - saved.offset
      }
    }
  }, [view, settingsOpen, status])

  const goBack = () => {
    if (settingsOpen) setSettingsOpen(false)
    else store.back()
  }

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      const mod = event.metaKey || event.ctrlKey
      // Escape закрывает настройки и боковую панель — и из поля ввода тоже.
      if (event.key === 'Escape') {
        if (nowPlaying) setNowPlaying(false)
        else if (settingsOpen) setSettingsOpen(false)
        else if (panel) setPanel(null)
        return
      }
      // ⌘K / Ctrl+K — командная палитра, работает и из полей ввода.
      if (mod && event.key.toLowerCase() === 'k') {
        event.preventDefault()
        // Уже открыта — открываем заново с пустой строкой, а не дописываем к прежнему запросу.
        setPalette(false)
        setTimeout(() => setPalette(true), 0)
        return
      }
      if (mod && event.key.toLowerCase() === 'f') {
        event.preventDefault()
        setSettingsOpen(false)
        store.section({ kind: 'search' })
        return
      }
      if (isTyping(event.target)) return
      const volume = store.snapshot().settings.volume
      // Пробел — пауза; Ctrl+←/→ — соседний трек, Ctrl+↑/↓ — громкость;
      // Alt+← и Backspace — назад, как в проводнике.
      if (event.code === 'Space') {
        if (event.defaultPrevented || (event.target as HTMLElement)?.closest('button, a[href], [role="button"], summary')) return
        event.preventDefault()
        store.toggle()
      } else if (mod && event.key === 'ArrowRight') {
        event.preventDefault()
        void store.advance()
      } else if (mod && event.key === 'ArrowLeft') {
        event.preventDefault()
        void store.previous()
      } else if (mod && event.key === 'ArrowUp') {
        event.preventDefault()
        store.update({ volume: Math.min(1, volume + 0.05) })
      } else if (mod && event.key === 'ArrowDown') {
        event.preventDefault()
        store.update({ volume: Math.max(0, volume - 0.05) })
      } else if ((event.altKey && event.key === 'ArrowLeft') || event.key === 'Backspace') {
        event.preventDefault()
        goBack()
      } else if (mod && event.key === ',') {
        event.preventDefault()
        setSettingsOpen(true)
      }
    }
    // Боковая кнопка мыши «назад» — привычка каждого, у кого мышь с боковыми кнопками.
    const onMouse = (event: MouseEvent) => {
      if (event.button !== 3) return
      event.preventDefault()
      goBack()
    }
    window.addEventListener('keydown', onKey)
    window.addEventListener('mouseup', onMouse)
    return () => {
      window.removeEventListener('keydown', onKey)
      window.removeEventListener('mouseup', onMouse)
    }
  })

  if (status === 'connecting') {
    return <div className="grid h-full place-items-center text-secondary">{t('Загружаю…')}</div>
  }
  if (status === 'signed-out')
    return (
      <div className="flex h-full flex-col">
        <div className="min-h-0 flex-1">
          <Connect />
        </div>
        <UpdateBanner />
      </div>
    )

  const active = settingsOpen ? undefined : sectionOf[view.kind]
  const canGoBack = settingsOpen || history.length > 0
  const shortcuts = sectionsFor(serverless, offline).filter(({ view }) => !['home', 'search'].includes(view.kind) && !settings.hiddenSections.includes(view.kind))
  const libraryLanding = shortcuts.find(({ view }) => view.kind === 'albums')?.view ?? shortcuts[0]?.view ?? LOCAL.view

  return (
    <div className="flex h-full flex-col">
      <header className="room-mast" data-tauri-drag-region>
        <nav className="room-topnav" aria-label={t('Навигация')} data-tauri-drag-region>
          <div className="room-brand-slot" data-tauri-drag-region>
            <button className="room-brand" aria-label="Nocturne Player" onClick={() => store.section(serverless ? LOCAL.view : HOME.view)}>
              <img className="room-brand-mark" src={brandIcon} alt="" width={25} height={25} />
              <span>Nocturne <b>Player</b></span>
            </button>
          </div>
          <div className="room-primary">
            {!serverless && !settings.hiddenSections.includes('home') && <button aria-current={active === 'home' ? 'page' : undefined} onClick={() => store.section(HOME.view)}>
              <Icon name="home" size={16} /><span>{t('Главная')}</span>
            </button>}
            <button aria-current={active && active !== 'home' && active !== 'search' ? 'page' : undefined} onClick={() => store.section(libraryLanding)}>
              <Icon name="album" size={16} /><span>{t('Медиатека')}</span>
            </button>
            {!settings.hiddenSections.includes('search') && <button aria-current={active === 'search' ? 'page' : undefined} onClick={() => store.section(SEARCH.view)}>
              <Icon name="search" size={16} /><span>{t('Поиск')}</span><kbd>{modKey}F</kbd>
            </button>}
          </div>
          <div className="room-tools" data-tauri-drag-region>
            <button className="room-queue-toggle" aria-pressed={panel === 'queue'} aria-label={t('Открыть очередь')} onClick={() => setPanel(panel === 'queue' ? null : 'queue')}>
              <Icon name="queue" size={17} /><span>{t('Очередь')}</span>
            </button>
            <button className="icon-btn" title={t('Настройки')} aria-label={t('Настройки')} aria-current={settingsOpen ? 'page' : undefined} onClick={() => setSettingsOpen(!settingsOpen)}><Icon name="settings" size={17} /><span className="sr-only">{t('Настройки')}</span></button>
          </div>
        </nav>
        <nav className="room-shortcuts" aria-label={t('Разделы медиатеки')}>
          <button onClick={goBack} disabled={!canGoBack} className="icon-btn" title={t('Назад')} aria-label={t('Назад')}><Icon name="back" size={15} /></button>
          <div className="room-sections">
            {shortcuts.map((section) => <button key={section.view.kind} className="room-section" aria-label={t(section.label)} title={t(section.label)}
              aria-current={active === section.view.kind ? 'page' : undefined} onClick={() => store.section(section.view)}>
              <Icon name={section.icon} size={14} /><span>{t(section.label)}</span>
            </button>)}
            {!serverless && !offline && <SidebarPlaylists whenDragging={view.kind === 'home'} onNavigate={() => setSettingsOpen(false)} />}
          </div>
          {!serverless && <button onClick={() => void (offline ? store.reconnect() : store.refresh())} className="icon-btn" aria-label={offline ? t('Проверить связь') : t('Обновить')} title={offline ? t('Проверить связь') : t('Обновить')}>
            <Icon name="refresh" size={15} /><span className="sr-only">{offline ? t('Проверить связь') : t('Обновить')}</span>
          </button>}
        </nav>
      </header>
      <div className="workspace flex min-h-0 flex-1">
        <main ref={main} onScroll={() => remember()} onClickCapture={(event) => remember(event.target as Element)}
          onKeyDownCapture={(event) => { if (event.key === 'Enter' || event.key === ' ') remember(event.target as Element) }}
          className="content-layer relative min-w-0 flex-1 overflow-y-auto">
          <div
            key={settingsOpen ? 'settings' : JSON.stringify(view)}
            className="page-enter mx-auto max-w-[1400px] space-y-4 px-9 pb-8 pt-7"
          >
            {settingsOpen ? <SettingsView /> : <Content view={view} onQueue={() => setPanel('queue')} />}
          </div>
        </main>

        {panel === 'queue' && <QueuePanel onClose={() => setPanel(null)} />}
        {panel === 'lyrics' && <LyricsPanel onClose={() => setPanel(null)} />}
      </div>

      {error && (
        <div className="px-3 pb-2">
          <InfoBar severity="error" title={t('Ошибка')} message={error} onClose={() => store.dismissError()} />
        </div>
      )}
      {notice && (
        <div className="flyout pointer-events-none fixed left-1/2 top-4 z-30 -translate-x-1/2 px-4 py-2.5 text-sm">{notice}</div>
      )}
      <UpdateBanner />
      <RemoteQueueBanner />

      <Player panel={panel} onPanel={setPanel} onExpand={() => setNowPlaying(true)} onMini={() => void openMiniPlayer()} />
      {nowPlaying && <NowPlaying onClose={() => setNowPlaying(false)} onMini={() => void openMiniPlayer()} />}
      {dragging && <DropOverlay />}
      {palette && (
        <CommandPalette
          onClose={() => setPalette(false)}
          onNowPlaying={() => setNowPlaying(true)}
          onMini={() => void openMiniPlayer()}
          onSettings={() => setSettingsOpen(true)}
        />
      )}
      <DragGhost />
      <DialogHost />
    </div>
  )
}

/** Подсказка поверх окна, пока над ним держат файлы из проводника. */
function DropOverlay() {
  return (
    <div className="pointer-events-none fixed inset-0 z-40 grid place-items-center bg-black/40 p-8">
      <div className="flyout flex flex-col items-center gap-3 px-10 py-8 text-center">
        <Icon name="add" size={32} className="text-accent-text" />
        <div className="section-title">{t('Отпусти, чтобы добавить')}</div>
        <div className="text-sm text-secondary">{t('Файлы и папки скопируются в папку музыки на компьютере.')}</div>
      </div>
    </div>
  )
}

/** Очередь с другого устройства: «Продолжить» подхватывает трек и место, где остановились там. */
function RemoteQueueBanner() {
  const { remoteQueue } = useStore()
  if (!remoteQueue) return null
  const song = remoteQueue.songs.find((one) => one.id === remoteQueue.currentId) ?? remoteQueue.songs[0]
  const at = remoteQueue.position
  const time = `${Math.floor(at / 60)}:${String(Math.floor(at % 60)).padStart(2, '0')}`
  return (
    <div className="px-3 pb-2">
      <InfoBar
        severity="info"
        title={
          remoteQueue.changedBy === 'Nocturne' || remoteQueue.changedBy === 'NocturneAndroid'
            ? t('Играло на телефоне')
            : remoteQueue.changedBy === 'NocturneDesktop'
              ? t('Играло на другом компьютере')
              : t('Играло на другом устройстве')
        }
        message={song ? t('«{title}» — {artist}, с {time}', { title: song.title, artist: song.artist ?? t('Неизвестный исполнитель'), time }) : undefined}
        onClose={() => store.dismissRemoteQueue()}
        action={
          <button onClick={() => void store.acceptRemoteQueue()} className="btn btn-accent">
            {t('Продолжить')}
          </button>
        }
      />
    </div>
  )
}

/** Предложение обновиться. Видно на любом экране: обновление не зависит от того, подключён ли сервер. */
function UpdateBanner() {
  const { update } = useStore()
  if (!update) return null
  return (
    <div className="px-3 pb-2">
      <InfoBar
        severity="info"
        title={t('Доступно обновление')}
        message={t('Вышла версия {version}', { version: update.version })}
        details={update.notes}
        onClose={() => store.dismissUpdate()}
        action={
          <button onClick={() => void store.installUpdate()} className="btn btn-accent">
            {t('Установить')}
          </button>
        }
      />
    </div>
  )
}
