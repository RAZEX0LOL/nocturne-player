import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { createServer } from 'node:http'
import { chromium, webkit } from 'playwright-core'

const base = process.env.BASE ?? 'http://localhost:1431'
const wav = Buffer.from(await (await fetch((process.env.SERVER ?? 'http://127.0.0.1:4533') + '/radio')).arrayBuffer())
assert.equal(wav.toString('ascii', 0, 4), 'RIFF')
let fail = true
const server = createServer((request, response) => {
  const invalid = request.url.startsWith('/invalid') || (request.url.startsWith('/retry') && fail)
  const body = invalid ? Buffer.from('<html>Sign in</html>') : wav
  response.writeHead(200, { 'Content-Type': invalid ? 'text/html' : 'audio/wav', 'Content-Length': body.length })
  response.end(body)
})
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
const origin = 'http://127.0.0.1:' + server.address().port
const url = origin + '/Song.wav?case=A'
const id = 'local:web:' + createHash('sha256').update(url).digest('hex')
const engine = process.env.ENGINE ?? 'chromium'
const browser = engine === 'webkit' ? await webkit.launch({ executablePath: process.env.WEBKIT }) : await chromium.launch({ executablePath: process.env.CHROME ?? process.env.HOME + '/Library/Caches/ms-playwright/chromium_headless_shell-1228/chrome-headless-shell-mac-arm64/chrome-headless-shell', args: ['--autoplay-policy=no-user-gesture-required'] })
const page = await browser.newPage({ locale: 'ru-RU' })
page.setDefaultTimeout(20000)
const btn = name => page.getByRole('button', { name, exact: true })
const files = new Map()
// Браузерный прогон подменяет только границу файловой системы. Тот же HTTP→файл путь на Rust проверяет cargo test.
await page.exposeFunction('diskCommand', async (command, args) => {
  if (command === 'local_library') return { tracks: [] }
  if (command === 'downloads') return [...files.values()].filter(item => item.account === args.account)
  if (command === 'download_track') {
    const body = Buffer.from(await (await fetch(args.url)).arrayBuffer())
    if (body.toString('ascii', 0, 4) !== 'RIFF') throw new Error('not audio')
    const copy = { id: args.id, path: '/saved/' + args.id, song: args.song, measuredDuration: (body.length - 44) / 44100, account: args.account }
    files.set(args.id, copy)
    return copy
  }
  return null
})
await page.route('**/saved/**', route => route.fulfill({ contentType: 'audio/wav', body: wav }))
await page.addInitScript(() => {
  window.__TAURI_INTERNALS__ = {
    invoke: (cmd, args) => window.diskCommand(cmd, args), convertFileSrc: path => location.origin + path,
    transformCallback: () => 1, metadata: { currentWindow: { label: 'main' }, currentWebview: { label: 'main' } },
  }
})
const add = async (address, action) => {
  if (!await page.getByLabel('Ссылка на аудиофайл').isVisible()) await btn('Добавить по ссылке').click()
  await page.getByLabel('Ссылка на аудиофайл').fill(address)
  await page.getByLabel('Ссылка на аудиофайл').locator('xpath=ancestor::form').getByRole('button', { name: action, exact: true }).click()
}
const bind = () => page.evaluate(async () => {
  const resource = performance.getEntriesByType('resource').find(item => new URL(item.name).pathname === '/src/state/store.ts')
  window.testStore = (await import(resource.name)).store
})
try {
  await page.goto(base)
  await btn('Начать без сервера').click()
  await bind()
  await add(origin + '/invalid', 'Слушать')
  await page.getByText('Не удалось открыть аудиофайл. Проверьте ссылку и подключение к интернету.').waitFor()
  assert.equal(await page.locator('[data-song-id]').count(), 0)
  await add(url + '#part', 'В очередь')
  const row = page.locator('main [data-song-id="' + id + '"]')
  await row.waitFor()
  assert.equal(await page.evaluate(() => window.testStore.snapshot().playing), false)
  await row.getByRole('button', { name: 'В избранное' }).click()
  const playlist = await page.evaluate(async () => (await window.testStore.createPlaylist('Проверка', window.testStore.snapshot().local, true)).id)
  await add(url, 'Слушать')
  await page.waitForFunction(() => window.testStore.engine.element.currentTime > 0.15 && window.testStore.snapshot().playing)
  const output = await page.evaluate(() => {
    const engine = window.testStore.engine
    return { direct: engine.outputInfo(engine.deck.songID).path, cors: engine.element.crossOrigin, volume: engine.element.volume, muted: engine.element.muted, bytes: engine.element.webkitAudioDecodedByteCount, duration: engine.duration }
  })
  assert.equal(output.direct, 'direct'); assert.equal(output.cors, null); assert.equal(output.muted, false)
  assert.ok(output.volume > 0 && output.duration > 1)
  if (engine === 'chromium') assert.ok(output.bytes > 0)
  await page.evaluate(() => window.testStore.seek(1.3))
  await page.waitForFunction(() => window.testStore.engine.element.currentTime >= 1.3)
  await add(url, 'Скачать')
  await page.waitForFunction(id => window.testStore.snapshot().webTracks[id].transfer?.state === 'ready', id)
  assert.equal(await row.count(), 1)
  await add(origin + '/retry.wav', 'Скачать')
  await page.getByText('Не удалось скачать аудиофайл. Проверьте ссылку и повторите загрузку.').waitFor()
  await page.reload(); await btn('Настройки').waitFor(); await bind()
  await btn('Загрузки').click()
  await page.getByText('Не удалось скачать', { exact: true }).waitFor()
  fail = false
  await btn('Повторить').click()
  await page.waitForFunction(() => Object.values(window.testStore.snapshot().webTracks).every(item => item.transfer?.state === 'ready'))
  await page.route(origin + '/**', route => route.abort())
  await btn('На компьютере').click()
  await row.dblclick()
  await page.waitForFunction(() => window.testStore.snapshot().playing && window.testStore.engine.element.currentSrc.includes('/saved/') && window.testStore.engine.element.currentTime > 0.15)
  const persisted = await page.evaluate(({ id, playlist }) => {
    const s = window.testStore.snapshot()
    return [s.deviceCollection.favorites.includes(id), s.deviceCollection.lists[playlist].songs[0].id, s.queue.current.song.id]
  }, { id, playlist })
  assert.deepEqual(persisted, [true, id, id])
  console.log('PASS real cross-origin WAV without CORS decodes on direct, unmuted output; finite duration and seeking; queue starts paused; stable identity through favorite, playlist, download and offline playback; HTML rejection; failed history survives relaunch and retry succeeds')
} finally { await browser.close(); await new Promise(resolve => server.close(resolve)) }
