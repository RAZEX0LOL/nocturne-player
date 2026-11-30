import { expect, test } from 'bun:test'
import type { LocalTrack } from '../platform'
import { indexDeviceAlbums } from './device-albums'

test('одинаковые названия альбомов, разные артисты, сборник и старые id очереди', () => {
  const tracks: LocalTrack[] = [
    { id:'local:b', title:'B', album:'Night', path:'/music/b.flac', albumArtist:'One', artist:'Guest', disc:2, track:1 },
    { id:'local:a', title:'A', album:'Night', path:'/music/a.flac', albumArtist:'One', artist:'One', disc:1, track:2 },
    { id:'local:c', title:'C', album:'Night', path:'/music/c.flac', albumArtist:'Two' },
    { id:'local:n', title:'Single', path:'/music/single.wav' },
  ]
  const { albums, bySong } = indexDeviceAlbums(tracks, tracks, '/music')
  expect(albums.size).toBe(2)
  expect(bySong.get('local:b')?.songs.map(song => song.id)).toEqual(['local:a','local:b'])
  expect(bySong.get('local:a')?.album.artist).toBe('One')
  expect(bySong.has('local:n')).toBe(false)
})
