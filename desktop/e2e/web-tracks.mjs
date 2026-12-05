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
  const range = !invalid && /^bytes=(\d+)-(\d*)$/.exec(request.headers.range ?? '')
  const start = range ? Number(range[1]) : 0
  const end = range && range[2] ? Math.min(Number(range[2]), body.length - 1) : body.length - 1
  const headers = { 'Content-Type': invalid ? 'text/html' : 'audio/wav', 'Content-Length': end + 1 - start, 'Accept-Ranges': 'bytes' }
  if (range) headers['Content-Range'] = `bytes ${start}-${end}/${body.length}`
  response.writeHead(range ? 206 : 200, headers)
  response.end(body.subarray(start, end + 1))
})
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
const origin = 'http://127.0.0.1:' + server.address().port
const url = origin + '/Song.wav?case=A'
const id = 'local:web:' + createHash('sha256').update(url).digest('hex')
const engine = process.env.ENGINE ?? 'chromium'
const browser = engine === 'webkit' ? await webkit.launch({ executablePath: process.env.WEBKIT }) : await chromium.launch({ executablePath: process.env.CHROME ?? process.env.HOME + '/Library/Caches/ms-playwright/chromium_headless_shell-1228/chrome-headless-shell-mac-arm64/chrome-headless-shell', args: ['--autoplay-policy=no-user-gesture-required'] })
const page = await browser.newPage({ locale: 'ru-RU', reducedMotion: 'reduce' })
page.setDefaultTimeout(20000)
const btn = name => page.getByRole('button', { name, exact: true })
const files = new Map()
const localFiles = []
// Браузерный прогон подменяет только границу файловой системы. Тот же HTTP→файл путь на Rust проверяет cargo test.
await page.exposeFunction('diskCommand', async (command, args) => {
  if (command === 'local_library') return { tracks: localFiles }
  if (command === 'downloads') return [...files.values()].filter(item => item.account === args.account)
  if (command === 'remove_local') {
    const index = localFiles.findIndex(song => song.path === args.path)
    assert.ok(index >= 0)
    localFiles.splice(index, 1)
  }
  if (command === 'remove_download') files.delete(args.id)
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
  await btn('Добавить музыку').click()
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
  await page.evaluate(() => {
    const s = window.testStore
    s.pause()
    s.append([s.snapshot().queue.current.song])
    sessionStorage.setItem('test.noNetwork', '1')
  })
  const savedQueue = () => page.evaluate(() => JSON.parse(localStorage.getItem('nocturne.v2.queue.on-device')).data)
  const beforeOffline = await savedQueue()
  assert.ok(beforeOffline.position >= 1.3)
  const unreachable = origin + '/**'
  await page.route(unreachable, route => route.abort('internetdisconnected'))
  // Окно Tauri и JS-бандл остаются на устройстве; сеть недоступна только медиассылке.
  await page.addInitScript(() => {
    if (sessionStorage.getItem('test.noNetwork')) Object.defineProperty(navigator, 'onLine', { get: () => !sessionStorage.getItem('test.noNetwork'), configurable: true })
  })
  for (let restart = 0; restart < 2; restart++) {
    await page.reload()
    await page.getByRole('heading', { name: 'Музыка недоступна без сети' }).waitFor()
    await bind()
    await page.waitForFunction(() => window.testStore.snapshot().queue?.current)
    assert.equal((await savedQueue()).position, beforeOffline.position)
    assert.equal(await page.evaluate(() => window.testStore.snapshot().playing), false)
    await page.evaluate(() => window.testStore.pause())
    assert.equal((await savedQueue()).position, beforeOffline.position)
  }
  await page.unroute(unreachable)
  await page.evaluate(() => { sessionStorage.removeItem('test.noNetwork'); window.dispatchEvent(new Event('online')) })
  const resume = page.getByRole('main').getByRole('button', { name: 'Продолжить', exact: true })
  await resume.waitFor()
  assert.equal(await page.evaluate(() => window.testStore.snapshot().playing), false)
  assert.equal(await page.evaluate(() => window.testStore.snapshot().position), beforeOffline.position)
  await page.evaluate(() => {
    for (const deck of window.testStore.engine.decks) deck.element.addEventListener('playing', () => {
      window.firstResumedPosition ??= deck.element.currentTime
    }, { once: true })
  })
  await resume.click()
  await page.waitForFunction(({ url, position }) => {
    const s = window.testStore
    return s.snapshot().playing && s.engine.element.currentSrc === url && s.engine.element.currentTime > position + 0.1
  }, { url, position: beforeOffline.position })
  assert.ok(await page.evaluate(() => window.firstResumedPosition) >= beforeOffline.position - 0.1)
  assert.deepEqual((await savedQueue()).queueState.order, beforeOffline.queueState.order)
  assert.equal((await savedQueue()).queueState.current, beforeOffline.queueState.current)
  console.log('PASS streaming-only track survives two offline restarts, retains queue occurrence and position, and resumes only on request after reconnection')
  await btn('Медиатека').click()
  await add(url, 'Скачать')
  await page.waitForFunction(id => window.testStore.snapshot().webTracks[id].transfer?.state === 'ready', id)
  assert.equal(await row.count(), 1)
  await add(origin + '/retry.wav', 'Скачать')
  await page.getByText('Не удалось скачать аудиофайл. Проверьте ссылку и повторите загрузку.').waitFor()
  await page.reload(); await btn('Медиатека').click(); await bind()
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

  localFiles.push(
    { id: 'local:first', title: 'A Local', album: 'Album A', path: '/saved/first.wav' },
    { id: 'local:last', title: 'Z Local', album: 'Album Z', path: '/saved/last.wav' },
  )
  await btn('Пересканировать').click()
  await page.locator('[data-song-id="local:first"]').waitFor()
  assert.equal(await page.getByRole('grid').count(), 1)
  await page.getByRole('main').getByRole('button', { name: 'Название', exact: true }).click()
  const rows = page.locator('main [data-song-row]')
  const ids = await rows.evaluateAll(elements => elements.map(el => el.dataset.songId))
  assert.equal(ids.length, 4)
  assert.equal(ids[0], 'local:first')
  assert.equal(ids.at(-1), 'local:last')
  const queue = () => page.evaluate(() => {
    const q = window.testStore.snapshot().queue
    return { ids: q.items.map(entry => entry.song.id), current: q.current.song.id, shuffle: q.shuffle }
  })
  await btn('Перемешать').click()
  await page.waitForFunction(() => window.testStore.snapshot().queue.shuffle)
  await rows.first().dblclick()
  assert.deepEqual(await queue(), { ids, current: ids[0], shuffle: false })
  await page.waitForFunction(() => window.testStore.engine.element.currentTime > 0.1)
  await page.evaluate(() => window.testStore.seek(window.testStore.engine.duration - 0.35))
  await page.waitForFunction(next => window.testStore.snapshot().queue.current.song.id === next && window.testStore.engine.element.currentTime > 0.1, ids[1])
  await btn('Слушать').click()
  assert.deepEqual(await queue(), { ids, current: ids[0], shuffle: false })
  const views = page.getByRole('group', { name: 'На компьютере' })
  await views.getByRole('button', { name: 'Альбомы' }).click()
  await page.getByText('Локальных альбомов пока нет.').waitFor()
  await btn('Создать альбом').click()
  const creator = page.getByRole('form', { name: 'Создать альбом' })
  await creator.getByLabel('Название альбома').fill('My album')
  await creator.getByRole('button', { name: 'Выбрать все' }).click()
  assert.equal(await creator.locator('input:checked').count(), 4)
  await creator.getByRole('button', { name: 'Снять выбор' }).click()
  assert.equal(await creator.getByRole('button', { name: 'Сохранить' }).isDisabled(), true)
  const tracks = creator.getByRole('checkbox')
  await tracks.last().check()
  await tracks.first().check()
  const albumIds = await page.evaluate(() => {
    const songs = window.testStore.snapshot().local
    return [songs[0].id, songs.at(-1).id]
  })
  await creator.getByRole('button', { name: 'Сохранить' }).click()
  await page.getByRole('heading', { name: 'My album' }).waitFor()
  assert.deepEqual(await rows.evaluateAll(elements => elements.map(el => el.dataset.songId)), albumIds)
  await btn('Слушать').click()
  assert.deepEqual(await queue(), { ids: albumIds, current: albumIds[0], shuffle: false })
  await btn('Назад').click()
  await btn('Создать альбом').click()
  await creator.getByLabel('Название альбома').fill('All four')
  await creator.getByRole('button', { name: 'Выбрать все' }).click()
  await creator.getByRole('button', { name: 'Сохранить' }).click()
  await page.getByRole('heading', { name: 'All four' }).waitFor()
  await btn('Слушать').click()
  await page.locator('footer').getByRole('button', { name: 'Открыть альбом «All four»' }).waitFor()
  await page.reload()
  await page.getByRole('heading', { name: 'Обзор' }).waitFor()
  await bind()
  await btn('Поиск').click()
  const search = page.getByRole('searchbox')
  await search.fill('Album Z')
  await page.locator('[data-song-id="local:last"]').waitFor()
  assert.equal(await page.getByRole('heading', { name: 'Альбомы на компьютере' }).count(), 0)
  await search.fill('my alb')
  await page.getByRole('heading', { name: 'Альбомы на компьютере' }).waitFor()
  await page.locator('[data-nav-anchor]').filter({ hasText: 'My album' }).click()
  assert.deepEqual(await rows.evaluateAll(elements => elements.map(el => el.dataset.songId)), albumIds)
  await page.keyboard.press('Control+k')
  const palette = page.getByRole('dialog', { name: 'Командная палитра' })
  await palette.getByRole('textbox').fill('My album')
  await palette.getByRole('option').filter({ hasText: 'My album' }).click()
  await page.getByRole('heading', { name: 'My album' }).waitFor()
  await btn('Удалить альбом').click()
  await page.getByRole('dialog').getByRole('button', { name: 'Отмена' }).click()
  await page.getByRole('heading', { name: 'My album' }).waitFor()
  await btn('Удалить альбом').click()
  await page.getByRole('dialog').getByRole('button', { name: 'Удалить' }).click()
  await page.locator('[data-nav-anchor]').filter({ hasText: 'All four' }).waitFor()
  assert.equal(await page.locator('[data-nav-anchor]').filter({ hasText: 'My album' }).count(), 0)
  assert.equal(await page.evaluate(({ id, playlist }) => {
    const c = window.testStore.snapshot().deviceCollection
    return c.favorites.includes(id) && c.lists[playlist].songs[0].id === id
  }, { id, playlist }), true)
  await views.getByRole('button', { name: 'Треки' }).click()
  assert.equal(await rows.count(), 4)
  console.log('PASS explicit album creation, partial and select-all membership, preserved order, contextual artwork link, persistence, search and command palette, safe album deletion')
  console.log('PASS one local library grid for files and saved links, natural advance across sources, sorted playback order and explicit shuffle, album view retained')
  const grid = page.getByRole('grid', { name: 'Треки' })
  await grid.focus()
  await page.keyboard.press('Control+a')
  await page.keyboard.press('Delete')
  const dialog = page.getByRole('dialog')
  await dialog.getByText('Выбрано файлов: 2.', { exact: false }).waitFor()
  await dialog.getByText('Ссылки и их скачанные копии', { exact: false }).waitFor()
  await dialog.getByRole('button', { name: 'Отмена' }).click()
  assert.equal(await rows.count(), 4)
  await grid.focus()
  await page.keyboard.press('Delete')
  await dialog.getByRole('button', { name: 'Удалить' }).click()
  await page.getByText('На компьютере пока нет музыки').waitFor()
  assert.equal(localFiles.length, 0)
  assert.equal(files.size, 0)
  console.log('PASS mixed selection can be canceled and confirmed removal handles both file sources')
} finally { await browser.close(); await new Promise(resolve => server.close(resolve)) }
