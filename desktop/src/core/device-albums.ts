import type { Album, Song } from './models'

export interface SavedDeviceAlbum {
  id: string
  name: string
  songIds: string[]
}

export interface DeviceAlbum {
  album: Album
  songs: Song[]
}

export function indexDeviceAlbums(saved: SavedDeviceAlbum[], library: Song[]) {
  const albums = new Map<string, DeviceAlbum>()
  const bySong = new Map<string, DeviceAlbum[]>()
  const available = new Map(library.map(song => [song.id, song]))
  for (const { id, name, songIds } of saved) {
    // Файл может временно исчезнуть с диска; сохранённое членство пригодится при следующем сканировании.
    const songs: Song[] = []
    for (const songId of songIds) {
      const song = available.get(songId)
      if (song) songs.push({ ...song, deviceAlbumId: id })
    }
    const artists = new Set(songs.map(song => song.artist))
    const album = {
      id, name, artist: artists.size === 1 ? songs[0]?.artist : undefined,
      coverArt: songs.find(song => song.coverArt)?.coverArt, songCount: songs.length,
    }
    const group = { album, songs }
    albums.set(id, group)
    for (const song of songs) {
      const groups = bySong.get(song.id)
      if (groups) groups.push(group)
      else bySong.set(song.id, [group])
    }
  }
  return { albums, bySong, tracks: available }
}
