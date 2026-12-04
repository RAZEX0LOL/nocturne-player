import { describe, expect, test } from 'bun:test'
import { makeWebTrack } from './web-track'

describe('web track identity', () => {
  test('fragments share an ID, path case and query parameters remain significant', async () => {
    const url = 'https://example.test/Music/Tone.wav?token=sample'
    const track = await makeWebTrack(url)
    expect(track?.song.title).toBe('Tone')
    expect(track?.url).toBe(url)
    expect((await makeWebTrack(' ' + url + '#start '))?.song.id).toBe(track?.song.id)
    expect((await makeWebTrack(url.replace('Tone', 'tone')))?.song.id).not.toBe(track?.song.id)
    expect((await makeWebTrack(url.replace('sample', 'other')))?.song.id).not.toBe(track?.song.id)
    expect(JSON.stringify(track?.song)).not.toContain('token')
  })

  test('only HTTP audio addresses without embedded credentials are accepted', async () => {
    for (const address of ['file:///music.flac', 'https://person:pass@example.test/Music.wav', 'https:broken', 'https://example.test/a b']) {
      expect(await makeWebTrack(address)).toBeUndefined()
    }
  })
})
