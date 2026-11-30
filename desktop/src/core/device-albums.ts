import type { Album, Song } from './models'
import type { LocalTrack } from '../platform'

export interface DeviceAlbum {
  album: Album
  songs: Song[]
}

/** Один альбом сборника может содержать разных исполнителей; одноимённые релизы разных артистов разделяем. */
export function indexDeviceAlbums(tracks: LocalTrack[], songs: Song[], root?: string) {
  const albums = new Map<string, DeviceAlbum>()
  const bySong = new Map<string, DeviceAlbum>()
  const files = new Map(tracks.map(track => [track.id, track]))
  const folder = root?.replaceAll('\\', '/').replace(/\/$/, '')
  for (const song of songs) {
    const file = files.get(song.id)
    const name = file?.album?.trim()
    if (!file || !name) continue
    const path = file.path.replaceAll('\\', '/')
    const parent = path.slice(0, Math.max(0, path.lastIndexOf('/')))
    const albumArtist = file.albumArtist?.trim()
    const source = albumArtist ?? (parent && parent !== folder && !file.id.startsWith('local:legacy:') ? parent : file.artist?.trim() ?? '')
    const key = JSON.stringify([name.normalize('NFC').toLowerCase(), source.normalize('NFC').toLowerCase()])
    const group = albums.get(key) ?? { album: { id: key, name, artist: albumArtist ?? file.artist }, songs: [] }
    if (!albumArtist && group.songs.length && group.album.artist !== file.artist) group.album.artist = undefined
    group.songs.push(song)
    group.album.coverArt ??= song.coverArt
    group.album.songCount = group.songs.length
    albums.set(key, group)
    bySong.set(song.id, group)
  }
  for (const group of albums.values()) group.songs.sort((a, b) =>
    (files.get(a.id)?.disc ?? 1) - (files.get(b.id)?.disc ?? 1) || (a.track ?? Infinity) - (b.track ?? Infinity) || a.title.localeCompare(b.title))
  return { albums, bySong }
}
