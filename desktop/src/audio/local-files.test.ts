import { expect, spyOn, test } from 'bun:test'
import { AudioEngine } from './engine'

test('локальный звук WebKitGTK освобождает обе деки, ошибки и устаревшие загрузки', async () => {
  const elements: AudioStub[] = []
  class AudioStub extends EventTarget {
    src = ''
    currentTime = 0
    paused = true
    error?: Error
    constructor() { super(); elements.push(this) }
    load() {}
    pause() { this.paused = true }
    hasAttribute(name: string) { return name === 'src' && !!this.src }
    removeAttribute(name: string) { if (name === 'src') this.src = '' }
  }
  const oldAudio = Object.getOwnPropertyDescriptor(globalThis, 'Audio')
  const oldDocument = Object.getOwnPropertyDescriptor(globalThis, 'document')
  Object.defineProperty(globalThis, 'Audio', { value: AudioStub, configurable: true })
  Object.defineProperty(globalThis, 'document', { value: new EventTarget(), configurable: true })
  const fetcher = spyOn(globalThis, 'fetch')
  const revoke = spyOn(URL, 'revokeObjectURL')
  const response = () => new Response('audio bytes', { headers: { 'content-type': 'audio/wav' } })
  const asset = (id: string) => 'asset://localhost/Music/Nocturne/' + id + '.wav'
  const song = (id: string) => ({ id, title: id })
  try {
    const engine = new AudioEngine()
    fetcher.mockResolvedValueOnce(response()).mockResolvedValueOnce(response())
    await engine.load(asset('one'), song('one'), 'off', false)
    engine.prepare(asset('two'), song('two'), 'off')
    await Bun.sleep(0)
    const [first, second] = elements
    expect(first!.src).toStartWith('blob:')
    expect(second!.src).toStartWith('blob:')
    const urls = [first!.src, second!.src]
    expect(urls[0]).not.toBe(urls[1])
    expect(fetcher.mock.calls.map(([url]) => url)).toEqual([asset('one'), asset('two')])

    second!.error = new Error('codec')
    second!.dispatchEvent(new Event('error'))
    expect(revoke).toHaveBeenCalledWith(urls[1])
    engine.reset()
    expect(revoke).toHaveBeenCalledWith(urls[0])

    let finish: (response: Response) => void = () => {}
    fetcher.mockReturnValueOnce(new Promise<Response>((resolve) => { finish = resolve }))
    const stale = engine.load(asset('stale'), song('stale'), 'off', false)
    const signal = fetcher.mock.lastCall?.[1]?.signal
    const remote = 'https://music.example.test/stream'
    await engine.load(remote, song('stream'), 'off', false)
    expect(signal?.aborted).toBe(true)
    finish(response())
    await stale
    expect(first!.src).toBe(remote)
    expect(fetcher).toHaveBeenCalledTimes(3)
  } finally {
    fetcher.mockRestore()
    revoke.mockRestore()
    if (oldAudio) Object.defineProperty(globalThis, 'Audio', oldAudio)
    else Reflect.deleteProperty(globalThis, 'Audio')
    if (oldDocument) Object.defineProperty(globalThis, 'document', oldDocument)
    else Reflect.deleteProperty(globalThis, 'document')
  }
})
