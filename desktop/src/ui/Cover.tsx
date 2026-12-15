import { useEffect, useState } from 'react'
import { coverUrl, store, useStore } from '../state/store'
import { Icon } from './Icon'
import type { Song } from '../core/models'
import { t } from '../i18n'

/** Обложка: адрес подписывается токеном, поэтому получается асинхронно и кешируется в памяти. */
const cache = new Map<string, string>()

export function Cover({
  id,
  size = 180,
  rounded = 'rounded-[var(--radius-card)]',
  fluid = false,
  imageOnly = false,
}: {
  id?: string
  size?: number
  rounded?: string
  /** Во всю ширину плитки, квадратом: в сетке альбомов ширина колонки меняется вместе с окном. */
  fluid?: boolean
  /** Для декоративных обложек фон уже нарисован под изображением. */
  imageOnly?: boolean
}) {
  const { client, offline, coverFiles } = useStore()
  const key = `${client?.credentials.account ?? "on-device"}:${id}:${size}:${coverFiles[id ?? ""] ?? ""}`
  const [url, setUrl] = useState<string | undefined>(id ? cache.get(key) : undefined)

  useEffect(() => {
    setUrl(cache.get(key))
    if (!id || cache.has(key)) return
    let cancelled = false
    // Свои обложки лежат на диске и доступны всегда, серверные — только при связи.
    void coverUrl(id, offline ? undefined : client, size > 200 ? 600 : 300).then((address) => {
      if (!address || cancelled) return
      cache.set(key, address)
      if (cache.size > 512) cache.delete(cache.keys().next().value!)
      setUrl(address)
    })
    return () => {
      cancelled = true
    }
  }, [id, key, client, offline, size])

  if (!url) {
    if (imageOnly) return null
    return (
      <div
        className={`flex shrink-0 items-center justify-center bg-surface-strong text-secondary ${rounded} ${fluid ? 'aspect-square w-full' : ''}`}
        style={fluid ? undefined : { width: size, height: size }}
      >
        <Icon name="note" size={Math.max(14, Math.round(size / 4))} />
      </div>
    )
  }
  return (
    <img
      src={url}
      onError={imageOnly ? event => { event.currentTarget.hidden = true } : undefined}
      onLoad={imageOnly ? event => { event.currentTarget.hidden = false } : undefined}
      alt=""
      draggable={false}
      width={size}
      height={size}
      className={`shrink-0 object-cover ${rounded} ${fluid ? 'aspect-square w-full' : ''}`}
      style={fluid ? undefined : { width: size, height: size }}
    />
  )
}

/** У локального файла и радио может не быть альбома, к которому можно перейти. */
export function SongArtwork({ song, size, beforeOpen }: { song: Song; size: number; beforeOpen?: () => void }) {
  const cover = <Cover id={song.coverArt} size={size} rounded="rounded-[var(--radius-control)]" />
  const route = store.albumRoute(song)
  if (!route) return cover
  const label = albumArtworkLabel(route.album.name)
  return <button data-album-art className="song-art-link" aria-label={label} title={label}
    onClick={() => { beforeOpen?.(); store.openAlbumOf(song) }}>{cover}</button>
}

export function albumArtworkLabel(album?: string) {
  return album ? t('Открыть альбом «{name}»', { name: album }) : t('Открыть альбом')
}
