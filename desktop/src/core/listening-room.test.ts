import { expect, test } from 'bun:test'
import { PlaybackQueue, playlistTrackIndex, playlistTracks } from './queue'
import { waveformPeaks } from '../audio/waveform'

const songs = ['a', 'b', 'a', 'c'].map((id) => ({ id, title: id }))

test('источник различает повторы после перемешивания, правки плейлиста и восстановления', () => {
  const origins = playlistTracks('p', songs)
  const queue = new PlaybackQueue(songs, 2, true, origins)
  queue.setShuffle(false)
  const restored = PlaybackQueue.restore(JSON.parse(JSON.stringify(queue.snapshot())))
  expect(restored.current?.origin).toEqual({ playlistId: 'p', songId: 'a', occurrence: 1 })
  expect(playlistTrackIndex(restored.current!.origin!, [songs[3]!, ...songs])).toBe(3)
  restored.updatePlaylistOrigins('p', songs, [2, 0, 1, 3])
  expect(restored.current?.origin?.occurrence).toBe(0)
  restored.updatePlaylistOrigins('p', [songs[2]!, songs[0]!, songs[1]!, songs[3]!], [1, 2, 3])
  expect(playlistTrackIndex(restored.current!.origin!, songs.slice(1))).toBe(-1)
})

test('источник сохраняется у добавленных треков, а старые очереди по-прежнему читаются', () => {
  const origins = playlistTracks('p', songs)
  const queue = new PlaybackQueue(songs.slice(1, 2), 0, false)
  queue.append([songs[2]!], [origins[2]])
  queue.insertNext([songs[0]!], [origins[0]])
  expect(PlaybackQueue.restore(queue.snapshot()).items.map((entry) => entry.origin?.occurrence)).toEqual([undefined, 0, 1])
  const snapshot = JSON.parse(JSON.stringify(queue.snapshot()))
  for (const entry of snapshot.natural) delete entry.origin
  expect(PlaybackQueue.restore(snapshot).items.length).toBe(3)
})

test('тишина и отдельный правый канал сохраняются на волновой форме', () => {
  const silent = new Float32Array(4)
  expect(waveformPeaks([silent, Float32Array.from([0, 0, .6, 0])], 2)).toEqual([0, 1])
  expect(waveformPeaks([silent], 2)).toEqual([0, 0])
})
