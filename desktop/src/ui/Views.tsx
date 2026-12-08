import { WebTrackForm, WebDownloadHistory } from './WebTracks'
import { isWebTrack } from '../core/web-track'
import { playlistTrackIndex, playlistTracks, type PlaylistTrack } from '../core/queue'
import { useEffect, useMemo, useRef, useState } from 'react'
import type { Album, Artist, Playlist, Song } from '../core/models'
import { SHELVES, store, useStore, useTransport, type ShelfId } from '../state/store'
import { Cover, SongArtwork, albumArtworkLabel } from './Cover'
import { confirmAction } from './Dialogs'
import { SongList, formatTime } from './SongList'
import { Icon } from './Icon'
import { InfoBar } from './InfoBar'
import { AlbumCard, AlbumCardSkeleton, Shelf, SongListSkeleton } from './Shelf'
import { songMenu } from './SongList'
import { playlistMenu, newPlaylistMenu } from './SidebarPlaylists'
import { registerDrop, useDrag } from './drag'
import { popupMenu, type MenuEntry } from '../shell'
import { isMac, isWindows } from '../native'
import { formatLibraryDate, t } from '../i18n'

function Title({ children, action }: { children: React.ReactNode; action?: React.ReactNode }) {
  return (
    <div className="flex items-center justify-between">
      <h1 className="page-title">{children}</h1>
      {action}
    </div>
  )
}

function PlayButtons({ songs, downloadable = false, playlistId }: { songs: Song[]; downloadable?: boolean; playlistId?: string }) {
  const { client, offline, downloads, downloading } = useStore()
  if (!songs.length) return null
  const allOrigins = playlistId ? playlistTracks(playlistId, songs) : undefined
  const playable = songs.map((song, index) => ({ song, origin: allOrigins?.[index] })).filter(({ song }) => store.isPlayable(song))
  const play = (shuffle: boolean) => void store.play(playable.map((row) => row.song), shuffle ? Math.floor(Math.random() * playable.length) : 0, shuffle,
    allOrigins ? playable.map((row) => row.origin) : undefined)
  const missing = songs.filter((song) => !downloads[song.id])
  const busy = songs.some((song) => downloading[song.id])
  return (
    <div className="flex flex-wrap gap-2">
      <button disabled={!playable.length} onClick={() => play(false)} className="btn btn-accent">
        <Icon name="play" size={14} />
        {playable.length < songs.length ? t('Слушать доступные · {ready} из {total}', { ready: playable.length, total: songs.length }) : t('Слушать')}
      </button>
      <button disabled={!playable.length} onClick={() => play(true)} className="btn">
        <Icon name="shuffle" size={14} />
        {t('Перемешать')}
      </button>
      {downloadable && client && !offline && (
        <button
          onClick={() => void store.download(songs)}
          disabled={busy || !missing.length}
          className="btn"
          title={t('Скачать для прослушивания без сети')}
        >
          <Icon name={missing.length ? 'download' : 'check'} size={14} />
          {busy ? t('Скачиваю…') : missing.length ? t('Скачать') : t('Скачано')}
        </button>
      )}
    </div>
  )
}

export function AlbumGrid({ albums, loading = false, device = false }: { albums: Album[]; loading?: boolean; device?: boolean }) {
  return (
    <div className="collection-grid">
      {loading
        ? Array.from({ length: 12 }, (_, index) => <AlbumCardSkeleton key={index} />)
        : albums.map((album, index) => <AlbumCard key={`${album.id}-${index}`} album={album} device={device} />)}
    </div>
  )
}

export function OfflineBanner({ showCatalog = false }: { showCatalog?: boolean } = {}) {
  const { offline, catalogCheckedAt, recent } = useStore()
  if (!offline) return null
  return (
    <InfoBar
      severity="warning"
      title={t('Нет связи с сервером')}
      message={t('Играет то, что есть на компьютере и в загрузках.')}
      details={showCatalog && catalogCheckedAt ? t('Сохранённая версия от {time}', { time: formatLibraryDate(catalogCheckedAt) }) :
        showCatalog && recent.length ? t('Сохранённая медиатека') : undefined}
      action={
        <button onClick={() => void store.reconnect()} className="btn">
          {t('Повторить')}
        </button>
      }
    />
  )
}

function LibraryRefreshStatus({ albumFallback }: { albumFallback: boolean }) {
  const { catalogRefresh, catalogCheckedAt, newestChecking, newestFailed, newestCheckedAt, recent, offline } = useStore()
  const checking = newestChecking || (albumFallback && catalogRefresh === 'checking')
  const checkedAt = albumFallback ? catalogCheckedAt : newestCheckedAt
  const failed = albumFallback ? catalogRefresh === 'failed' : newestFailed
  let text = recent.length ? t('Сохранённая медиатека') : t('Ещё не обновлялось')
  if (checkedAt) {
    text = t(failed || offline ? 'Сохранённая версия от {time}' : 'Обновлено {time}', { time: formatLibraryDate(checkedAt) })
  }
  if (failed) text = [t('Не удалось обновить медиатеку'), text].join(' · ')
  if (checking) text = t('Обновление медиатеки…')
  return <div className="flex flex-wrap items-center gap-2 text-xs text-secondary">
    <span role="status">{text}</span>
    <button className="btn btn-subtle" disabled={checking} onClick={() => void (offline ? store.reconnect() : store.refresh(true))}>
      <Icon name="refresh" size={14} />{t('Обновить')}
    </button>
  </div>
}

function NewTracks({ fallback = [] }: { fallback?: Song[] }) {
  const { newestSongs, newestFailed, newestCheckedAt } = useStore()
  const [all, setAll] = useState(false)
  const songs = newestSongs.length ? newestSongs : fallback
  return <section className="space-y-2">
    <div className="flex items-center justify-between"><h2 className="section-title">{t('Недавно добавленные треки')}</h2>
      {songs.length > 5 && <button className="btn btn-subtle" aria-expanded={all} onClick={() => setAll(!all)}>{t(all ? 'Свернуть' : 'Все')}</button>}
    </div>
    <LibraryRefreshStatus albumFallback={!newestSongs.length && fallback.length > 0} />
    {!songs.length && newestCheckedAt && !newestFailed && <p className="text-sm text-secondary">{t('Нет треков с датой добавления.')}</p>}
    {songs.length > 0 && <SongList songs={all ? songs : songs.slice(0, 5)} />}
  </section>
}

function HomeQueue({ onQueue, limit }: { onQueue: () => void; limit: number }) {
  const { queue, serverless } = useStore()
  const first = (queue?.position ?? -1) + 1
  const count = (queue?.items.length ?? 0) - first
  const visible = queue?.items.slice(first, first + limit) ?? []
  return <aside className="home-upcoming">
    <div className="home-queue-title"><h2>{t('На очереди')}</h2><span>{count}</span></div>
    {!visible.length && <p className="home-queue-empty">{t('Дальше ничего нет')}</p>}
    {visible.map((entry, index) => <div key={entry.id} className="list-row home-queue-track">
      {index ? <span className="home-queue-number">{String(index + 1).padStart(2, '0')}</span> : <SongArtwork song={entry.song} size={48} />}
      <button className="home-queue-song" disabled={serverless && !store.isPlayable(entry.song)} onClick={() => void store.select(first + index)}>
        <span className="min-w-0 flex-1"><strong className="block truncate">{entry.song.title}</strong><small className="block truncate">{entry.song.artist}</small></span>
        <time>{formatTime(store.durationOf(entry.song))}</time>
      </button>
    </div>)}
    <button className="home-queue-link" onClick={onQueue}><Icon name="queue" size={14} />{t('Открыть очередь')}</button>
  </aside>
}

function FeaturedAlbum({ album, title, showRecent, onQueue }: { album: Album; title: string; showRecent: boolean; onQueue: () => void }) {
  const { songs, queue, playing } = useStore()
  const active = queue?.current?.song.albumId === album.id
  useEffect(() => {
    const state = store.snapshot()
    if (showRecent && !state.songs[album.id] && state.catalogRefresh !== 'checking') void store.checkAlbum(album.id)
  }, [album.id, showRecent])
  const latest = showRecent ? (songs[album.id] ?? []).filter((song) => song.created && Number.isFinite(Date.parse(song.created)))
    .sort((a, b) => Date.parse(b.created!) - Date.parse(a.created!)).slice(0, 5) : []
  return <section className="space-y-3">
    <div className="home-opening">
      <article className="featured-album">
        <button className="featured-art" aria-label={albumArtworkLabel(album.name)} data-nav-anchor={`hero:${album.id}`}
          onClick={() => store.open({ kind: 'album', album })}><Cover id={album.coverArt} size={600} fluid rounded="" /></button>
        <div className="featured-copy">
          <span className="featured-context"><Icon name="album" size={14} />{title}</span>
          <h1>{album.name}</h1>
          <p className="featured-credit">{[album.artist, album.year].filter(Boolean).join(' · ')}</p>
          <div className="featured-actions">
            <button className="btn btn-accent" aria-label={active ? (playing ? t('Пауза') : t('Продолжить')) : t('Слушать альбом {name}', { name: album.name })}
              onClick={() => active ? store.toggle() : void store.playAlbum(album)}>
              <Icon name={active && playing ? 'pause' : 'play'} size={16} />
              {active ? (playing ? t('Пауза') : t('Продолжить')) : t('Слушать')}
            </button>
            <button className="featured-link" data-nav-anchor={`album:${album.id}`} onClick={() => store.open({ kind: 'album', album })}>
              {t('Открыть альбом')}<Icon name="chevronRight" size={14} />
            </button>
          </div>
        </div>
      </article>
      <HomeQueue onQueue={onQueue} limit={4} />
    </div>
    {showRecent && <NewTracks fallback={latest} />}
  </section>
}

function ResumeTime({ song }: { song: Song }) {
  const { position, duration } = useTransport()
  const total = duration || store.durationOf(song) || 0
  return <p className="device-highlight-time">{formatTime(position)}{total > 0 && ` / ${formatTime(total)}`}</p>
}

function DeviceOverview({ onQueue }: { onQueue: () => void }) {
  const { local, queue, playing } = useStore()
  const current = queue?.current?.song
  const resuming = !!current && store.isPlayable(current)
  const song = resuming ? current : local.find(track => store.isPlayable(track))

  return <section className="device-overview">
    <h1 className="room-page-title">{t('Обзор')}</h1>
    <div className="home-opening">
      {song ? <article className="device-highlight">
        <SongArtwork song={song} size={112} />
        <div className="min-w-0 space-y-3">
          <span className="featured-context">{t(resuming ? (playing ? 'Сейчас играет' : 'На паузе') : 'Из медиатеки')}</span>
          <h2 className="device-highlight-title">{song.title}</h2>
          {song.artist && <p className="text-secondary">{song.artist}</p>}
          {resuming && <ResumeTime song={song} />}
          <button className="btn btn-accent" onClick={() => resuming ? store.toggle() : void store.play(local, local.indexOf(song), false)}>
            <Icon name={resuming && playing ? 'pause' : 'play'} size={16} />
            {t(resuming ? (playing ? 'Пауза' : 'Продолжить') : 'Послушать добавленное')}
          </button>
        </div>
      </article> : <article className="device-highlight">
        <div className="space-y-3">
          <h2 className="device-highlight-title">{t(local.length ? 'Музыка недоступна без сети' : 'Добавьте первый трек')}</h2>
          <p className="text-secondary">{t(local.length ? 'Подключитесь к интернету или добавьте аудиофайл с компьютера.' : 'Можно выбрать файлы, папку или ссылку на аудио.')}</p>
          <button className="btn btn-accent" onClick={() => store.open({ kind: 'local' })}><Icon name="add" size={16} />{t('Добавить музыку')}</button>
        </div>
      </article>}
      {resuming && <HomeQueue onQueue={onQueue} limit={2} />}
    </div>
  </section>
}

export function HomeView({ onQueue }: { onQueue: () => void }) {
  const { recent, starred, offline, serverless, local, downloadedSongs, shelves, settings, newestSongs } = useStore()
  if (serverless) return <DeviceOverview onQueue={onQueue} />
  if (offline) {
    const onDisk = [...local, ...downloadedSongs]
    return (
      <div className="space-y-6">
        <OfflineBanner showCatalog />
        {newestSongs.length > 0 && settings.homeShelves.includes('recent') && <NewTracks />}
        {settings.homeShelves.includes('recent') && <Shelf title={t('Недавно добавленные')} albums={recent} />}
        <Title action={<PlayButtons songs={onDisk} />}>{t('Доступно без сети')}</Title>
        {onDisk.length ? <SongList songs={onDisk} showAlbum /> : <LocalEmpty />}
      </div>
    )
  }
  const collections = { played: shelves.played, recent, frequent: shelves.frequent, random: shelves.random }
  const visibleAlbums = settings.homeShelves.flatMap((id) => id === 'starred' ? [] : collections[id])
  const singleAlbum = shelves.loaded && visibleAlbums.length && visibleAlbums.every((album) => album.id === visibleAlbums[0]!.id)
    ? visibleAlbums[0] : undefined
  const shownAlbums = new Set<string>()
  const featuredShelf = settings.homeShelves.find((id) => id !== 'starred' && collections[id].length)
  // При единственном альбоме оставляем одну обложку в первой включённой подборке.
  // Полки — в порядке из настроек «Оформление»; скрытые там на главной не показываются.
  // На стандартной главной последнее прослушивание уже представлено большой обложкой.
  // Пользовательский порядок полок остаётся в точности таким, как в настройках.
  const defaultOrder = SHELVES.length === settings.homeShelves.length && SHELVES.every((id, i) => settings.homeShelves[i] === id)
  const visibleShelves: ShelfId[] = !singleAlbum && featuredShelf === 'played' && defaultOrder
    ? ['recent', 'played', 'starred', 'frequent', 'random'] : settings.homeShelves
  const labels = { played: 'Недавно слушал', recent: 'Недавно добавленные', frequent: 'Часто слушаю', random: 'Случайные альбомы' }
  const shelf = (id: ShelfId) => {
    if (singleAlbum && id !== 'starred') {
      if (id !== featuredShelf) return null
      return <FeaturedAlbum key={id} onQueue={onQueue} album={singleAlbum} title={t(labels[id])} showRecent={settings.homeShelves.includes('recent')} />
    }
    if (shelves.loaded && id !== 'starred' && collections[id].length) {
      const order = JSON.stringify(collections[id].map((album) => album.id))
      if (shownAlbums.has(order)) return id === 'recent' ? <NewTracks key={id} /> : null
      shownAlbums.add(order)
    }
    const albumsFor = (shelf: Exclude<ShelfId, 'starred'>) => shelf === featuredShelf && !singleAlbum && shelves.loaded
      ? collections[shelf].slice(1) : collections[shelf]
    switch (id) {
      case 'played':
        return <Shelf key={id} title={t('Недавно слушал')} albums={albumsFor('played')} loading={!shelves.loaded} />
      case 'recent':
        return (
          <div key={id} className="space-y-2">
            <Shelf
              title={t('Недавно добавленные')}
              albums={albumsFor('recent')}
              loading={!shelves.loaded}
              action={
                <button onClick={() => store.section({ kind: 'albums' })} className="btn btn-subtle">
                  {t('Все альбомы')}
                </button>
              }
            />
            <NewTracks />
          </div>
        )
      case 'starred':
        return starred.length > 0 ? (
          <section key={id} className="space-y-2">
            <Title action={<button onClick={() => store.section({ kind: 'favorites' })} className="btn btn-subtle">{t('Все')}</button>}>
              <span className="section-title">{t('Любимые треки')}</span>
            </Title>
            <SongList songs={starred.slice(0, 5)} showAlbum />
          </section>
        ) : null
      case 'frequent':
        return <Shelf key={id} title={t('Часто слушаю')} albums={albumsFor('frequent')} loading={!shelves.loaded} />
      case 'random':
        return (
          <Shelf
            key={id}
            title={t('Случайные альбомы')}
            albums={albumsFor('random')}
            loading={!shelves.loaded}
            action={
              <button onClick={() => void store.shuffleShelf()} className="btn btn-subtle">
                <Icon name="shuffle" size={14} />
                {t('Другие')}
              </button>
            }
          />
        )
    }
  }
  return (
    <div className="room-overview space-y-8">
      {!singleAlbum && featuredShelf && featuredShelf !== 'starred' && shelves.loaded
        ? <FeaturedAlbum onQueue={onQueue} album={collections[featuredShelf][0]!} title={t(labels[featuredShelf])} showRecent={false} />
        : !singleAlbum && <h1 className="page-title">{greeting()}</h1>}
      {visibleShelves.map(shelf)}
    </div>
  )
}

/** Приветствие по времени суток — главная выглядит живой, а не как список разделов. */
function greeting() {
  const hour = new Date().getHours()
  if (hour < 5) return t('Доброй ночи')
  if (hour < 12) return t('Доброе утро')
  if (hour < 18) return t('Добрый день')
  return t('Добрый вечер')
}

export function AlbumsView() {
  const { albums, albumsComplete } = useStore()
  const sentinel = useRef<HTMLDivElement>(null)

  // Следующая порция подгружается, когда низ списка показался в окне.
  useEffect(() => {
    const target = sentinel.current
    if (!target || albumsComplete) return
    const observer = new IntersectionObserver((entries) => entries[0]?.isIntersecting && void store.moreAlbums(), { rootMargin: '400px' })
    observer.observe(target)
    return () => observer.disconnect()
  }, [albumsComplete, albums.length])

  return (
    <div className="collection-page">
      <h1 className="room-page-title">{t('Медиатека')}</h1>
      <header className="collection-heading"><h2>{t('Альбомы')}</h2>
        {!!albums.length && <span>{albums.length}{!albumsComplete && '+'}</span>}
      </header>
      <AlbumGrid albums={albums} loading={!albums.length && !albumsComplete} />
      {!albumsComplete && albums.length > 0 && <div ref={sentinel} className="h-8" />}
    </div>
  )
}

/** Описание альбома или биография из Last.fm: HTML со ссылкой «Read more» — показываем только текст. */
function plainText(html: string) {
  const text = new DOMParser().parseFromString(html, 'text/html').body.textContent ?? ''
  return text.replace(/Read more on Last\.fm\.?/i, '').trim()
}

function About({ html }: { html?: string }) {
  const [open, setOpen] = useState(false)
  const text = html ? plainText(html) : ''
  if (!text) return null
  return (
    <section className="card max-w-3xl space-y-2 p-5">
      <p className={`whitespace-pre-line text-sm leading-relaxed text-secondary ${open ? '' : 'line-clamp-4'}`}>{text}</p>
      {text.length > 320 && (
        <button onClick={() => setOpen(!open)} className="btn btn-subtle -ml-3 text-accent-text">
          {open ? t('Свернуть') : t('Читать дальше')}
        </button>
      )}
    </section>
  )
}

function totalTime(songs: Song[]) {
  let seconds = 0
  for (const song of songs) {
    const duration = store.durationOf(song)
    if (!duration || !Number.isFinite(duration) || duration < 0) return ''
    seconds += duration
  }
  if (seconds < 3600) return formatTime(seconds)
  const hours = Math.floor(seconds / 3600)
  const minutes = Math.floor(seconds / 60) % 60
  return `${hours}:${String(minutes).padStart(2, '0')}:${String(Math.floor(seconds) % 60).padStart(2, '0')}`
}

/** Кнопка «⋯» у заголовка: то же меню, что у выделенных треков, но для всего альбома или плейлиста. */
function MoreButton({ entries }: { entries: () => MenuEntry[] }) {
  return (
    <button onClick={() => void popupMenu(entries())} className="btn" title={t('Ещё')} aria-label={t('Ещё')}>
      <Icon name="more" size={14} />
    </button>
  )
}

export function AlbumView({ album, device = false }: { album: Album; device?: boolean }) {
  const { songs, albumNotes, client, offline, starredAlbums, albumChecks, downloadedSongs } = useStore()
  const check = albumChecks[album.id]
  const liked = starredAlbums?.some((item) => item.id === album.id)
  const group = device ? store.deviceLibrary.albums.get(album.id) : undefined
  const shown = group?.album ?? album
  const loaded = device ? group?.songs ?? [] : songs[album.id] ?? (offline ? downloadedSongs.filter(song => song.albumId === album.id) : undefined)
  const list = loaded ?? []
  return (
    <div className="space-y-6">
      <header className="album-hero">
        <div className="album-sleeve">
          <Cover id={shown.coverArt} size={360} fluid rounded="sleeve-art" />
        </div>
        <div className="album-details">
          <p className="album-kicker">{t('Альбом')}</p>
          <h1 className="album-title">{shown.name}</h1>
          <button
            onClick={() => album.artistId && store.open({ kind: 'artist', artist: { id: album.artistId, name: album.artist ?? '' } })}
            className="album-artist enabled:hover:underline"
            disabled={!album.artistId}
          >
            {shown.artist ?? t(device && list.some(song => song.artist) ? 'Разные исполнители' : 'Неизвестный исполнитель')}
          </button>
          <p className="album-metadata">
            {[album.year, album.genre, t('Треков: {n}', { n: loaded?.length ?? album.songCount ?? 0 }), list.length ? totalTime(list) : '']
              .filter(Boolean)
              .join(' · ')}
          </p>
          <div className="flex flex-wrap items-center gap-2 text-xs text-secondary">
            {!device && check?.checkedAt && <span>{t(check.failed || offline ? 'Сохранённая версия от {time}' : 'Проверено в {time}', {
              time: formatLibraryDate(check.checkedAt),
            })}</span>}
            {check?.added.length ? <button className="btn btn-subtle" onClick={() => {
              document.querySelector<HTMLElement>(`main [data-song-id="${CSS.escape(check.added[0]!)}"]`)?.scrollIntoView({ block: 'center' })
            }}>{t('Новые треки: {n}', { n: check.added.length })}</button> : null}
            {!device && client && !offline && <button className="btn btn-subtle" onClick={() => void store.checkAlbum(album.id)}>{t('Проверить обновления альбома')}</button>}
          </div>
          <div className="album-actions">
            <PlayButtons songs={list} downloadable={!device} />
            {device && <button className="btn" onClick={async () => {
              if (await confirmAction(t('Удалить «{name}»?', { name: shown.name }), t('Музыкальные файлы останутся на этом устройстве.'), { confirm: t('Удалить'), danger: true }))
                store.deleteDeviceAlbum(album.id)
            }}>{t('Удалить альбом')}</button>}
            {!device && client && !offline && starredAlbums && (
              <button className="btn album-heart" aria-pressed={liked}
                aria-label={liked ? t('Убрать альбом из избранного') : t('Добавить альбом в избранное')}
                title={liked ? t('Убрать альбом из избранного') : t('Добавить альбом в избранное')}
                onClick={() => void store.toggleAlbumStar(album)}>
                <Icon name={liked ? 'heartFilled' : 'heart'} size={16} />
              </button>
            )}
            {list.length > 0 && (
              <MoreButton
                entries={() => [
                  ...songMenu(list),
                  ...(!device && client && !offline ? ['separator' as const, { text: t('Поделиться ссылкой на альбом'), action: () => void store.share(album.id, album.name) }] : []),
                ]}
              />
            )}
          </div>
        </div>
      </header>
      <section className="album-tracks">
        <h2 className="section-title">{t('Треки')}</h2>
        {loaded ? <SongList songs={list} numbered={!device} browse /> : <SongListSkeleton />}
      </section>
      <About html={albumNotes[album.id]} />
    </div>
  )
}

export function ArtistsView() {
  const { artists } = useStore()
  const [filter, setFilter] = useState(store.artistFilter)
  const shown = filter ? artists.filter((artist) => artist.name.toLowerCase().includes(filter.toLowerCase())) : artists
  return (
    <div className="space-y-6">
      <Title
        action={
          <input
            value={filter}
            onChange={(event) => { store.artistFilter = event.target.value; setFilter(event.target.value) }}
            placeholder={t('Найти артиста')}
            className="field w-64"
          />
        }
      >
        {t('Артисты')}
      </Title>
      <ul className="grid grid-cols-[repeat(auto-fill,minmax(220px,1fr))] gap-2">
        {shown.map((artist) => (
          <li key={artist.id}>
            <ArtistRow artist={artist} />
          </li>
        ))}
      </ul>
    </div>
  )
}

function ArtistRow({ artist }: { artist: Artist }) {
  return (
    <button
      data-nav-anchor={`artist:${artist.id}`}
      onClick={() => store.open({ kind: 'artist', artist })}
      className="card list-row flex w-full items-center gap-3 p-2 text-left"
    >
      <Cover id={artist.coverArt} size={44} rounded="rounded-full" />
      <span className="min-w-0">
        <span className="block truncate text-sm font-medium">{artist.name}</span>
        <span className="block text-xs text-secondary">{t('Альбомов: {n}', { n: artist.albumCount ?? 0 })}</span>
      </span>
    </button>
  )
}

export function ArtistView({ artist }: { artist: Artist }) {
  const { artistAlbums, artistExtras } = useStore()
  const albums = artistAlbums[artist.id]
  const extras = artistExtras[artist.id]
  const similar = extras?.info.similarArtist ?? []
  return (
    <div className="space-y-8">
      <div className="flex items-end gap-6">
        <Cover id={artist.coverArt ?? albums?.[0]?.coverArt} size={160} rounded="rounded-full" />
        <div className="min-w-0 space-y-2">
          <p className="text-xs uppercase tracking-wider text-secondary">{t('Исполнитель')}</p>
          <h1 className="page-title">{artist.name}</h1>
          {albums && <p className="text-sm text-secondary">{t('Альбомов: {n}', { n: albums.length })}</p>}
          {extras && extras.top.length > 0 && <PlayButtons songs={extras.top} />}
        </div>
      </div>
      {extras && extras.top.length > 0 && (
        <section className="space-y-2">
          <h2 className="section-title">{t('Популярные треки')}</h2>
          <SongList songs={extras.top.slice(0, 10)} showAlbum />
        </section>
      )}
      <section className="space-y-2">
        <h2 className="section-title">{t('Альбомы')}</h2>
        <AlbumGrid albums={albums ?? []} loading={!albums} />
      </section>
      <About html={extras?.info.biography} />
      {similar.length > 0 && (
        <section className="space-y-2">
          <h2 className="section-title">{t('Похожие исполнители')}</h2>
          <ul className="grid grid-cols-[repeat(auto-fill,minmax(220px,1fr))] gap-2">
            {similar.map((one) => (
              <li key={one.id}>
                <ArtistRow artist={one} />
              </li>
            ))}
          </ul>
        </section>
      )}
    </div>
  )
}

export function PlaylistsView() {
  const { offline, serverless } = useStore()
  const playlists = store.visiblePlaylists()
  return (
    <div className="space-y-6">
      <Title
        action={
          <button onClick={() => void newPlaylistMenu()} className="btn btn-accent">
            <Icon name="add" size={14} />
            {t('Новый плейлист')}
          </button>
        }
      >
        {t('Плейлисты')}
      </Title>
      {!playlists.length && <p className="text-secondary">{t(offline || serverless ? 'Сохранённых плейлистов пока нет.' : 'Плейлистов на сервере пока нет.')}</p>}
      <ul className="grid grid-cols-[repeat(auto-fill,minmax(260px,1fr))] gap-2">
        {playlists.map((playlist) => (
          <li key={playlist.id}>
            <button
              data-nav-anchor={`playlist:${playlist.id}`}
              onClick={() => store.open({ kind: 'playlist', playlist })}
              onContextMenu={(event) => {
                event.preventDefault()
                if (!offline || playlist.device) void playlistMenu(playlist)
              }}
              className="card list-row flex w-full items-center gap-3 p-2 text-left"
            >
              <Cover id={playlist.coverArt} size={56} rounded="rounded-[var(--radius-control)]" />
              <span className="min-w-0">
                <span className="block truncate font-medium">{playlist.name}</span>
                <span className="block text-xs text-secondary">{t('Треков: {n}', { n: playlist.songCount ?? 0 })}{playlist.device && ' · ' + t('На этом устройстве')}</span>
              </span>
            </button>
          </li>
        ))}
      </ul>
    </div>
  )
}

export function PlaylistView({ playlist, focusTrack }: { playlist: Playlist; focusTrack?: PlaylistTrack }) {
  const { songs, playlists, smartIds, offline, savedPlaylists, downloads, deviceCollection } = useStore()
  const saved = savedPlaylists[playlist.id]
  const smart = smartIds?.has(playlist.id) ?? false
  const localList = deviceCollection.lists[playlist.id]
  const loaded = localList?.songs ?? (offline ? saved?.songs ?? songs[playlist.id] : songs[playlist.id] ?? saved?.songs)
  const list = loaded ?? []
  // Свежие сведения (название, число треков) — из общего списка: страница могла открыться до правки.
  const current = localList?.playlist ?? playlists.find((one) => one.id === playlist.id) ?? saved?.playlist ?? playlist
  const ready = list.filter((song) => downloads[song.id]).length
  return (
    <div className="space-y-6">
      <div className="flex gap-6">
        <Cover id={current.coverArt} size={180} />
        <div className="flex min-w-0 flex-col justify-end gap-2">
          <p className="text-xs uppercase tracking-wider text-secondary">{localList ? t('На этом устройстве') : smart ? t('Умный плейлист') : t('Плейлист')}</p>
          <h1 className="page-title">{current.name}</h1>
          <p className="text-sm text-secondary">
            {[t('Треков: {n}', { n: loaded?.length ?? current.songCount ?? 0 }), list.length ? totalTime(list) : ''].filter(Boolean).join(' · ')}
          </p>
          {saved && <p className="text-sm text-secondary" role="status">{t('Готово {ready} из {total}', { ready, total: list.length })}{offline && ready < list.length ? ' · ' + t('Ожидает подключения') : ''}</p>}
          <div className="flex flex-wrap gap-2 pt-2">
            <PlayButtons playlistId={playlist.id} songs={list} />
            {localList && list.length > 0 && <button className="btn" onClick={() => void store.exportPlaylist(playlist.id)}>{t('Экспортировать с файлами')}</button>}
            {loaded && !localList && (!offline || saved) && <button className="btn" aria-pressed={!!saved}
              onClick={() => saved ? store.unpinPlaylist(playlist.id) : store.savePlaylist(current, list)}>
              <Icon name={saved ? 'check' : 'download'} size={14} />{t('Хранить на устройстве')}
            </button>}
            {saved && ready < list.length && !offline && <button className="btn" onClick={() => store.savePlaylist(current, list)}>{t('Повторить')}</button>}
            {smart && !offline && (
              <button onClick={() => store.open({ kind: 'smart', id: current.id })} className="btn">
                <Icon name="smart" size={14} />
                {t('Правила')}
              </button>
            )}
            {(!offline || localList) && <button onClick={() => void playlistMenu(current)} className="btn" title={t('Ещё')} aria-label={t('Ещё')}>
              <Icon name="more" size={14} />
            </button>}
          </div>
        </div>
      </div>
      {loaded && focusTrack && playlistTrackIndex(focusTrack, list) < 0 &&
        <p role="status" className="text-sm text-secondary">{t('Трека больше нет в этом плейлисте')}</p>}
      {loaded ? (
        list.length && (smart || (offline && !localList)) ? (
          <SongList songs={list} showAlbum playlistId={playlist.id} focusTrack={focusTrack} />
        ) : list.length ? (
          <>
            <p className="text-xs text-secondary">{t('Порядок меняется перетаскиванием строк. Треки можно перетащить сюда из любого списка.')}</p>
            <SongList
              songs={list}
              showAlbum
              playlistId={playlist.id}
              focusTrack={focusTrack}
              listKey={`playlist:${playlist.id}`}
              onReorder={(from, to) => void store.reorderPlaylist(current, from, to)}
              onDropSongs={(dropped) => void store.addToPlaylist(current, dropped)}
              onRemove={(_, indexes) => void store.removeFromPlaylist(current, indexes)}
              removeLabel={t('Убрать из плейлиста')}
            />
          </>
        ) : smart ? (
          <p className="card p-6 text-secondary">{t('Под правила пока не подходит ни один трек.')}</p>
        ) : (
          <PlaylistEmpty playlist={current} />
        )
      ) : (
        <SongListSkeleton />
      )}
    </div>
  )
}

/** Пустой плейлист — сам цель для перетаскивания: сюда можно бросить треки из любого списка. */
function PlaylistEmpty({ playlist }: { playlist: Playlist }) {
  const drag = useDrag()
  const key = `playlist-empty:${playlist.id}`
  useEffect(() => registerDrop(key, (payload) => void store.addToPlaylist(playlist, payload.songs)), [key, playlist])
  return (
    <div data-drop={key} className={`card grid place-items-center gap-2 border border-dashed border-stroke p-10 text-center ${drag?.target === key ? 'drop-target' : ''}`}>
      <Icon name="playlistAdd" size={28} className="text-secondary" />
      <p className="font-medium">{t('Плейлист пуст')}</p>
      <p className="text-sm text-secondary">{t('Перетащи сюда треки или добавь их через меню «Добавить в плейлист».')}</p>
    </div>
  )
}

export function FavoritesView() {
  const { starred: remote, starredAlbums, deviceCollection, local } = useStore()
  const starred = useMemo(() => {
    const favorites = new Set(deviceCollection.favorites)
    return [...remote, ...local.filter((song) => favorites.has(song.id))]
  }, [remote, local, deviceCollection.favorites])
  return (
    <div className="space-y-6">
      <h1 className="page-title">{t('Избранное')}</h1>
      {!!starredAlbums?.length && <section className="space-y-2">
        <h2 className="section-title">{t('Альбомы')}</h2>
        <AlbumGrid albums={starredAlbums} />
      </section>}
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 className="section-title">{t('Любимые треки')}</h2>
        <PlayButtons songs={starred} />
      </div>
      <SongList songs={starred} showAlbum />
    </div>
  )
}

export function SearchView() {
  const { search, shelves, recent, local, serverless } = useStore()
  const [query, setQuery] = useState(search?.query ?? '')

  const terms = query.trim().toLocaleLowerCase().split(/\s+/)
  const lists = query.trim() ? store.visiblePlaylists().filter((playlist) => terms.every((term) => playlist.name.toLocaleLowerCase().includes(term))) : []
  const deviceAlbums = store.matchingDeviceAlbums(query)

  // Запрос уходит, когда человек перестал печатать, а не на каждую букву.
  useEffect(() => {
    void store.search(query, true)
  }, [query])

  return (
    <div className="search-page">
      <h1 className="room-page-title">{t('Поиск')}</h1>
      <div className="room-search-box">
        <Icon name="search" size={20} />

        <input
          autoFocus
          value={query}
          onChange={(event) => setQuery(event.target.value)}
          placeholder={t('Треки, альбомы, артисты, плейлисты')}
          aria-label={t('Треки, альбомы, артисты, плейлисты')}
          type="search"
        />

      </div>
      {!query.trim() && !serverless && (shelves.played.length || recent.length) > 0 && <section>
        <h2 className="section-title">{t(shelves.played.length ? 'Недавно слушал' : 'Недавно добавленные')}</h2>
        <AlbumGrid albums={(shelves.played.length ? shelves.played : recent).slice(0, 4)} />
      </section>}
      {!query.trim() && serverless && local.length > 0 && <section>
        <h2 className="section-title">{t('На компьютере')}</h2><SongList songs={local.slice(0, 6)} showAlbum />
      </section>}
      {search?.status === 'failed' && <p role="status" className="text-sm text-secondary">
        {t('Сервер недоступен')} <button className="btn btn-subtle" onClick={() => void store.search(query)}>{t('Повторить')}</button>
      </p>}
      {search && !search.status && !search.songs.length && !search.albums.length && !search.artists.length && !lists.length && !deviceAlbums.length && (
        <p className="text-sm text-secondary">{t('По запросу «{query}» ничего не нашлось.', { query: search.query })}</p>
      )}
      {lists.length > 0 && <section className="space-y-2"><h2 className="section-title">{t('Плейлисты')}</h2>
        {lists.map((playlist) => <button key={playlist.id} className="btn mr-2" onClick={() => store.open({ kind: 'playlist', playlist })}>
          <Icon name="playlist" size={16} />{playlist.name}
        </button>)}</section>}
      {deviceAlbums.length > 0 && <section className="space-y-3">
        <h2 className="section-title">{t('Альбомы на компьютере')}</h2>
        <AlbumGrid albums={deviceAlbums} device />
      </section>}
      {search?.artists.length ? (
        <section className="space-y-3">
          <h2 className="section-title">{t('Артисты')}</h2>
          <ul className="grid grid-cols-[repeat(auto-fill,minmax(220px,1fr))] gap-2">
            {search.artists.map((artist) => (
              <li key={artist.id}>
                <ArtistRow artist={artist} />
              </li>
            ))}
          </ul>
        </section>
      ) : null}
      {search?.albums.length ? (
        <section className="space-y-3">
          <h2 className="section-title">{t('Альбомы')}</h2>
          <AlbumGrid albums={search.albums} />
        </section>
      ) : null}
      {search?.songs.length ? (
        <section className="space-y-3">
          <h2 className="section-title">{t('Треки')}</h2>
          <SongList songs={search.songs} showAlbum />
        </section>
      ) : null}
      {search?.nextPage && <button className="btn" disabled={search.status === 'loading'} onClick={() => void store.search(query, false, true)}>{t('Показать ещё')}</button>}
    </div>
  )
}

export function GenresView() {
  const { genres } = useStore()
  return (
    <div className="space-y-6">
      <Title>{t('Жанры')}</Title>
      {!genres.length ? (
        <div className="grid grid-cols-[repeat(auto-fill,minmax(200px,1fr))] gap-2">
          {Array.from({ length: 12 }, (_, index) => (
            <div key={index} className="skeleton h-20 rounded-[var(--radius-card)]" />
          ))}
        </div>
      ) : (
        <ul className="grid grid-cols-[repeat(auto-fill,minmax(200px,1fr))] gap-2">
          {genres.map((genre, index) => (
            <li key={genre.value}>
              <button
                onClick={() => store.open({ kind: 'genre', genre: genre.value })}
                className="genre-tile list-row relative flex h-20 w-full flex-col justify-end overflow-hidden rounded-[var(--radius-card)] p-3 text-left"
                style={{ '--hue': `${(index * 47) % 360}` } as React.CSSProperties}
              >
                <span className="relative truncate font-semibold">{genre.value}</span>
                <span className="relative text-xs text-white/70">{t('Альбомов: {n}', { n: genre.albumCount ?? 0 })}</span>
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  )
}

export function GenreView({ genre }: { genre: string }) {
  const { genreAlbums } = useStore()
  const albums = genreAlbums[genre]
  return (
    <div className="space-y-6">
      <div>
        <p className="text-xs uppercase tracking-wider text-secondary">{t('Жанр')}</p>
        <h1 className="page-title">{genre}</h1>
      </div>
      <AlbumGrid albums={albums ?? []} loading={!albums} />
    </div>
  )
}

export function RadioView() {
  const { radio, queue, playing } = useStore()
  const current = queue?.current?.song.id
  return (
    <div className="space-y-6">
      <Title>{t('Радио')}</Title>
      {!radio.length ? (
        <div className="card p-6 text-sm text-secondary">
          <p className="font-medium text-primary">{t('Радиостанций пока нет')}</p>
          <p className="mt-2">{t('Добавь их в веб-интерфейсе Navidrome: «Радио» → «Создать». Они появятся здесь и на телефоне.')}</p>
        </div>
      ) : (
        <ul className="grid grid-cols-[repeat(auto-fill,minmax(260px,1fr))] gap-2">
          {radio.map((station) => {
            const on = current === `radio:${station.id}`
            return (
              <li key={station.id}>
                <button onClick={() => void store.playRadio(station)} className={`card list-row flex w-full items-center gap-3 p-3 text-left ${on ? 'is-current' : ''}`}>
                  <span className={`grid h-11 w-11 shrink-0 place-items-center rounded-full ${on ? 'btn-accent' : 'bg-surface-strong text-secondary'}`}>
                    <Icon name={on && playing ? 'volume' : 'radio'} size={18} />
                  </span>
                  <span className="min-w-0">
                    <span className={`block truncate font-medium ${on ? 'text-accent-text' : ''}`}>{station.name}</span>
                    <span className="block truncate text-xs text-secondary">{station.streamUrl.replace(/^https?:\/\//, '')}</span>
                  </span>
                </button>
              </li>
            )
          })}
        </ul>
      )}
    </div>
  )
}

function LocalEmpty() {
  const { musicFolder } = useStore()
  return (
    <div className="card p-6 text-sm text-secondary">
      <p className="font-medium text-primary">{t('На компьютере пока нет музыки')}</p>
      <p className="mt-2">
        {t('Добавь файлы или папку кнопками выше, перетащи их в окно или положи в папку')}{' '}
        {musicFolder ? <span className="text-primary">{musicFolder}</span> : t(isWindows ? 'Музыка\\Nocturne' : 'Музыка → Nocturne')} {t('— приложение найдёт их само.')}
        {t('Поддерживаются MP3, M4A, AAC, ALAC, FLAC, WAV, AIFF, OGG.')}
      </p>
    </div>
  )
}

function DeviceAlbumCreator({ songs, onClose }: { songs: Song[]; onClose: () => void }) {
  const [name, setName] = useState('')
  const [selected, setSelected] = useState(() => new Set<string>())
  const [query, setQuery] = useState('')
  const [limit, setLimit] = useState(100)
  const filter = query.trim().toLocaleLowerCase()
  const visible = filter ? songs.filter(song => [song.title, song.artist, song.album].some(value => value?.toLocaleLowerCase().includes(filter))) : songs
  const selectedCount = songs.reduce((count, song) => count + Number(selected.has(song.id)), 0)
  const allSelected = selectedCount === songs.length
  return <form className="card space-y-3 p-4" aria-label={t('Создать альбом')} onSubmit={event => {
    event.preventDefault()
    const album = store.createDeviceAlbum(name, selected)
    if (album) { onClose(); store.open({ kind: 'deviceAlbum', album }) }
  }}>
    <label className="block space-y-1">
      <span>{t('Название альбома')}</span>
      <input className="field w-full" autoFocus required value={name} onChange={event => setName(event.target.value)} />
    </label>
    <div className="flex flex-wrap items-center gap-3">
      <button type="button" className="btn" onClick={() => setSelected(allSelected ? new Set() : new Set(songs.map(song => song.id)))}>
        {t(allSelected ? 'Снять выбор' : 'Выбрать все')}
      </button>
      <span className="text-sm text-secondary" aria-live="polite">{t('Выбрано: {n}', { n: selectedCount })}</span>
    </div>
    {songs.length > 100 && <input className="field w-full" type="search" aria-label={t('Поиск в списке')} placeholder={t('Поиск в списке')}
      value={query} onChange={event => { setQuery(event.target.value); setLimit(100) }} />}
    <fieldset className="max-h-72 overflow-auto">
      <legend className="sr-only">{t('Треки')}</legend>
      {filter && !visible.length && <p className="text-sm text-secondary">{t('Ничего не нашлось')}</p>}
      {visible.slice(0, limit).map(song => <label key={song.id} className="flex cursor-pointer items-center gap-3 py-2">
        <input type="checkbox" checked={selected.has(song.id)} onChange={event => {
          const next = new Set(selected)
          if (event.target.checked) next.add(song.id)
          else next.delete(song.id)
          setSelected(next)
        }} />
        <span className="min-w-0"><span className="block truncate">{song.title}</span>
          {song.artist && <span className="block truncate text-xs text-secondary">{song.artist}</span>}
        </span>
      </label>)}
      {visible.length > limit && <button type="button" className="btn" onClick={() => setLimit(limit + 100)}>{t('Показать ещё')}</button>}
    </fieldset>
    <div className="flex gap-2">
      <button type="submit" className="btn btn-accent" disabled={!name.trim() || !selectedCount}>{t('Сохранить')}</button>
      <button type="button" className="btn" onClick={onClose}>{t('Отмена')}</button>
    </div>
  </form>
}

export function LocalView() {
  const { local, webTracks, importing, failedImportSources, view } = useStore()
  const [addingLink, setAddingLink] = useState(false)
  const linkButton = useRef<HTMLButtonElement>(null)
  const closeLink = () => { setAddingLink(false); requestAnimationFrame(() => linkButton.current?.focus()) }
  const showAlbums = view.kind === 'local' && view.albums
  const [creatingAlbum, setCreatingAlbum] = useState(false)
  const groups = store.deviceLibrary.albums
  const button = 'btn'
  const removeSelection = async (selection: Song[]) => {
    const files = selection.filter(song => !isWebTrack(song.id))
    const links = selection.map(song => webTracks[song.id]).filter(track => track !== undefined)
    const message = [
      files.length && t('Выбрано файлов: {n}. Их можно восстановить из системной корзины.', { n: files.length }),
      links.length && t('Ссылки и их скачанные копии будут удалены с этого устройства.'),
    ].filter(Boolean).join(' ')
    const title = links.length ? t('Удалить из медиатеки?') : t('Переместить в корзину?')
    if (!await confirmAction(title, message, { confirm: links.length ? t('Удалить') : t('В корзину'), danger: true })) return
    if (files.length) await store.trashLocal(files)
    for (const track of links) await store.removeWebTrack(track)
  }
  return (
    <div className="space-y-6">
      <Title>{t('На компьютере')}</Title>
      <div className="flex flex-wrap gap-2">
        <button onClick={() => void store.importMusic('files')} disabled={importing} className={button}>
          <Icon name="add" size={14} />
          {t('Добавить файлы')}
        </button>
        <button onClick={() => void store.importMusic('folder')} disabled={importing} className={button}>
          <Icon name="folder" size={14} />
          {t('Добавить папку')}
        </button>
        <button className={button} disabled={importing} onClick={() => void store.importPlaylist((name, tracks) =>
          confirmAction(t('Импортировать плейлист?'), t('«{name}» · треков: {n}. Уже добавленные файлы будут использованы повторно.', {name, n: tracks}), {confirm:t('Импортировать')}))}>{t('Импортировать плейлист')}</button>
        <button ref={linkButton} aria-expanded={addingLink} className={button} onClick={() => setAddingLink(value => !value)}>{t('Добавить по ссылке')}</button>
        {!!failedImportSources.length && <button onClick={() => { store.dismissError(); void store.importPaths(failedImportSources) }} disabled={importing} className={button}>{t('Повторить импорт')}</button>}
        <button onClick={() => store.openMusicFolder()} className={button}>
          <Icon name="folderOpen" size={14} />
          {isWindows ? t('Открыть в проводнике') : isMac ? t('Показать в Finder') : t('Открыть папку')}
        </button>
        <button onClick={() => void store.loadOnDisk()} className={button}>
          <Icon name="refresh" size={14} />
          {t('Пересканировать')}
        </button>
      </div>
      {addingLink && <WebTrackForm onClose={closeLink} />}
      {importing && <p className="text-sm text-secondary">{t('Добавляю музыку…')}</p>}
      <div role="group" aria-label={t('На компьютере')} className="device-library-tabs">
        <button aria-pressed={!showAlbums} onClick={() => { setCreatingAlbum(false); store.showLocalAlbums(false) }}>{t('Треки')}</button>
        <button aria-pressed={!!showAlbums} onClick={() => store.showLocalAlbums(true)}>{t('Альбомы')}</button>
      </div>
      {showAlbums ? (
        <>
          {creatingAlbum ? <DeviceAlbumCreator songs={local} onClose={() => setCreatingAlbum(false)} /> :
            <button className="btn btn-accent" disabled={!local.length} onClick={() => setCreatingAlbum(true)}>{t('Создать альбом')}</button>}
          {groups.size ? <AlbumGrid albums={[...groups.values()].map(group => group.album)} device /> :
            !creatingAlbum && <p className="text-sm text-secondary">{t(local.length ? 'Локальных альбомов пока нет.' : 'Добавьте музыку, чтобы создать альбом.')}</p>}
        </>
      ) : local.length ? (
        <>
          <p className="text-xs text-secondary">{t('Треков: {n}', { n: local.length })}</p>
          <SongList songs={local} showAlbum renderPlayButtons={songs => <PlayButtons songs={songs} />}
            onRemove={removeSelection} removeLabel={local.some(song => isWebTrack(song.id)) ? t('Удалить') : t('В корзину')} />
        </>
      ) : <LocalEmpty />}
    </div>
  )
}

export function DownloadsView() {
  const { serverless, downloadedSongs, downloading, savedPlaylists, downloads, offline, activeDownload, downloadWait, failedDownloads, webTracks } = useStore()
  const pending = Object.keys(downloading).length
  return (
    <div className="space-y-6">
      <Title action={<PlayButtons songs={downloadedSongs} />}>{t('Загрузки')}</Title>
      <WebDownloadHistory />
      {!serverless && <p className="text-sm text-secondary">{t('Треки с сервера, сохранённые для прослушивания без сети.')}</p>}
      {serverless && !Object.values(webTracks).some(track => track.transfer) && <p className="text-sm text-secondary">{t('Здесь появятся аудиофайлы, которые вы скачаете по ссылке.')}</p>}
      {Object.values(savedPlaylists).map(({ playlist, songs }) => <button key={playlist.id} className="card list-row flex w-full items-center justify-between p-3" onClick={() => store.open({ kind: 'playlist', playlist })}>
        <strong>{playlist.name}</strong><span>{t('Готово {ready} из {total}', { ready: songs.filter((song) => downloads[song.id]).length, total: songs.length })}</span>
      </button>)}
      {pending > 0 && <div className="flex flex-wrap items-center gap-2 text-sm" role="status">
        <span>{t('В очереди: {n}', { n: pending })}</span>
        {offline ? <span>{t('Ожидает подключения')}</span> : <>
          {activeDownload && <span>{t('Скачиваю «{title}»', { title: activeDownload.title })}</span>}
          {downloadWait && <span>{t(({ network: 'Ожидание безлимитной сети', space: 'Достигнут лимит места для загрузок', disabled: 'Подготовка очереди выключена' })[downloadWait])}</span>}
          {failedDownloads.length > 0 && <span>{t('Не удалось скачать: {n}', { n: failedDownloads.length })}</span>}
          {!activeDownload && <button className="btn btn-subtle" onClick={() => void store.processDownloads()}>{t('Повторить')}</button>}
        </>}
      </div>}
      {!serverless && <SongList songs={downloadedSongs} showAlbum onRemove={(songs) => songs.forEach((song) => void store.removeDownload(song))} removeLabel={t('Удалить загрузку')} />}
    </div>
  )
}
