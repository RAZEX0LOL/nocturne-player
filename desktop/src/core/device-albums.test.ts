import { expect, test } from 'bun:test'
import { indexDeviceAlbums } from './device-albums'

test('теги и путь файла сами по себе не создают локальный альбом', () => {
  const songs = [{ id: 'local:a', title: 'A', album: 'Tagged', path: '/music/Tagged/a.wav' }]
  expect(indexDeviceAlbums([], songs).albums.size).toBe(0)
  expect(indexDeviceAlbums([], songs).bySong.size).toBe(0)
})

test('ручной состав сохраняет порядок, общие треки, пропавшие файлы и исходные теги', () => {
  const a = { id: 'local:a', title: 'A', album: 'Original', track: 9, coverArt: 'file:a.jpg' }
  const b = { id: 'local:web:b', title: 'B' }
  const c = { id: 'local:c', title: 'C' }
  const saved = [{ id: 'first', name: 'Mix', songIds: [b.id, c.id, a.id] }, { id: 'second', name: 'Mix', songIds: [a.id] }]
  const indexed = indexDeviceAlbums(saved, [a, b])
  expect(indexed.albums.size).toBe(2)
  expect(indexed.albums.get('first')?.songs.map(song => song.id)).toEqual([b.id, a.id])
  expect(indexed.albums.get('first')?.album).toMatchObject({ name: 'Mix', coverArt: 'file:a.jpg', songCount: 2 })
  expect(indexed.bySong.get(a.id)?.map(group => group.album.id)).toEqual(['first', 'second'])
  expect(indexed.albums.get('second')?.songs[0]).toMatchObject({ deviceAlbumId: 'second', album: 'Original', track: 9 })
  expect(a).not.toHaveProperty('deviceAlbumId')
  expect(indexDeviceAlbums(saved, [a, b, c]).albums.get('first')?.songs.map(song => song.id)).toEqual([b.id, c.id, a.id])
  expect(indexDeviceAlbums(saved, []).albums.get('first')?.album.songCount).toBe(0)
})
