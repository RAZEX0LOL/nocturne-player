// Проверяет одинаковый путь через основной поиск, доступные офлайн-треки и коллекцию на устройстве.
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { chromium, webkit } from 'playwright-core'

const base = process.env.NOCTURNE_UI ?? process.env.VITE_URL ?? 'http://localhost:1431'
const root = process.env.NOCTURNE_MOCK ?? process.env.MOCK_URL ?? 'http://127.0.0.1:4533'
const server = root + '/collection-capped-' + randomUUID()
const browser = process.env.ENGINE === 'webkit' ? await webkit.launch({ executablePath: process.env.WEBKIT }) : await chromium.launch({
  executablePath: process.env.CHROME ?? process.env.HOME + '/Library/Caches/ms-playwright/chromium-1228/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing',
})
async function open() {
  const page = await browser.newPage({ locale: 'ru-RU', viewport: { width: 1290, height: 850 } })
  page.setDefaultTimeout(10000)
  await page.goto(base)
  await page.getByRole('button', { name: 'Начать без сервера' }).waitFor()
  await page.evaluate(async () => {
    const url = performance.getEntriesByType('resource').find((entry) => new URL(entry.name).pathname === '/src/state/store.ts').name
    window.appStore = (await import(url)).store
  })
  return page
}
try {
  const page = await open()
  await page.getByRole('button', { name: 'Подключить сервер' }).click()
  await page.getByLabel('Адрес сервера').fill(server)
  await page.getByLabel('Логин').fill('test')
  await page.getByLabel('Пароль', { exact: true }).fill('demo')
  await page.getByRole('button', { name: 'Подключиться', exact: true }).click()
  await page.locator('header').waitFor()
  await page.waitForFunction(() => window.appStore.snapshot().newestSongs.length === 50)
  const route = new URL(server).pathname
  await page.request.post(root + '/__test/append-album-track' + route)
  await page.getByRole('button', { name: 'Обновить', exact: true }).first().click()
  await page.waitForFunction(() => window.appStore.snapshot().newestSongs[0]?.id === 's9')
  const shelf = page.getByRole('heading', { name: 'Недавно добавленные треки', exact: true }).locator('..').locator('..')
  await shelf.getByRole('button', { name: 'Все', exact: true }).click()
  assert.equal(await shelf.locator('[data-song-row]').count(), 50)
  console.log('PASS 50 albums, capped song pages, newly added track in an old album appears first; All shows 50 rows')

  await page.request.post(root + '/__test/search-offline' + route)
  await shelf.getByRole('button', { name: 'Обновить', exact: true }).click()
  await shelf.getByRole('status').filter({ hasText: /Сохран[её]н/ }).first().waitFor()
  assert.equal(await shelf.locator('[data-song-id]').first().getAttribute('data-song-id'), 's9')
  await page.request.post(root + '/__test/online' + route)
  console.log('PASS the feed retains its newest song when the server cannot refresh song metadata')

  const name = 'Прогулка ' + randomUUID().slice(0, 8)
  const id = await page.evaluate(async (name) => {
    const store = window.appStore
    const song = (await store.snapshot().client.albumSongs('al-1'))[1]
    const created = await store.createPlaylist(name, [song])
    store.savePlaylist(created, [song])
    return created.id
  }, name)
  await page.keyboard.press('Control+f')
  await page.getByRole('searchbox').fill(name)
  await page.locator('main').getByRole('button', { name, exact: true }).click()
  await page.getByRole('heading', { name, exact: true }).waitFor()
  await page.keyboard.press('Control+k')
  const palette = page.getByRole('dialog', { name: 'Командная палитра' })
  await palette.getByRole('textbox').fill(name)
  await palette.getByRole('option').filter({ hasText: name }).click()
  assert.equal(await page.evaluate(() => window.appStore.snapshot().view.playlist.id), id)
  console.log('PASS main search and command palette open the same playlist')

  const searchPages = []
  await page.route(/\/rest\/search3\.view\?.*query=capped-search/, async (route) => {
    const params = new URL(route.request().url()).searchParams
    const pageOf = (kind, total, cap, key) => {
      const offset = Number(params.get(kind + 'Offset'))
      const rows = Array.from({ length: total }, (_, n) => ({ id: kind + n, [key]: 'capped-search ' + n }))
      if (kind === 'song' && offset >= total) return rows.slice(-1)
      return rows.slice(offset, offset + cap)
    }
    searchPages.push(Number(params.get('songOffset')))
    await route.fulfill({ json: { 'subsonic-response': { status: 'ok', searchResult3: {
      song: pageOf('song', 7, 3, 'title'), album: pageOf('album', 5, 2, 'name'), artist: pageOf('artist', 1, 1, 'name'),
    } } } })
  })
  await page.keyboard.press('Control+f')
  await page.getByRole('searchbox').fill('capped-search')
  for (const count of [3, 6, 7]) {
    await page.waitForFunction(count => window.appStore.snapshot().search?.songs.length === count, count)
    await page.getByRole('button', { name: 'Показать ещё', exact: true }).click()
  }
  await page.getByRole('button', { name: 'Показать ещё', exact: true }).waitFor({ state: 'hidden' })
  const totals = await page.evaluate(() => {
    const { songs, albums, artists } = window.appStore.snapshot().search
    return [songs.length, albums.length, artists.length]
  })
  assert.deepEqual(totals, [7, 5, 1])
  assert.deepEqual(searchPages, [0, 3, 6, 7])
  console.log('PASS capped search pages advance songs, albums and artists independently and stop on a repeated page')

  await page.getByRole('button', { name: 'Загрузки', exact: true }).click()
  await page.evaluate(() => {
    const downloaded = []
    window.diskMode = 'failed'
    window.__TAURI_INTERNALS__ = { convertFileSrc: path => path, invoke: async (cmd, args) => {
      if (cmd === 'local_library') return { tracks: [] }
      if (cmd === 'downloads') return downloaded
      if (cmd === 'download_track') {
        if (window.diskMode === 'failed') throw 'server error'
        if (window.diskMode === 'space') throw 'download_limit'
        if (window.diskMode === 'network') throw 'download_metered'
        await new Promise(resolve => { window.completeJob = resolve })
        downloaded.push({ id: args.id, song: args.song, path: '/fixture/offline.wav', size: 8192 })
      }
    } }
    void window.appStore.processDownloads()
  })
  const pending = page.locator('main').getByRole('status')
  await pending.getByText('Не удалось скачать: 1').waitFor()
  for (const [mode, label] of [['space', 'Достигнут лимит места для загрузок'], ['network', 'Ожидание безлимитной сети']]) {
    await page.evaluate(mode => { window.diskMode = mode }, mode)
    await pending.getByRole('button', { name: 'Повторить' }).click()
    await pending.getByText(label).waitFor()
    assert(!await pending.getByText('Не удалось скачать: 1').count())
  }
  await page.evaluate(() => { window.diskMode = 'working' })
  await pending.getByRole('button', { name: 'Повторить' }).click()
  await pending.getByText(/Скачиваю «/).waitFor()
  await page.waitForFunction(() => typeof window.completeJob === 'function')
  await page.evaluate(() => window.completeJob())
  await page.locator('main').getByText('Готово 1 из 1').waitFor()
  await pending.waitFor({ state: 'hidden' })
  console.log('PASS pinned playlist shows the failed job, quota and network waits, active title and completed count')

  const offlineAudio = await (await page.request.get(root + '/radio')).body()
  await page.route('**/__fixture/offline.wav', (route) => route.fulfill({ contentType: 'audio/wav', body: offlineAudio }))
  const albumIDs = await page.evaluate(async () => {
    const store = window.appStore
    const album = store.snapshot().recent.find((item) => item.id === 'al-1') ?? { id: 'al-1', name: 'Mock Album' }
    store.open({ kind: 'album', album })
    await store.checkAlbum('al-1')
    const songs = store.snapshot().songs['al-1']
    window.testCopies = []
    window.__TAURI_INTERNALS__ = {
      invoke: async (cmd) => cmd === 'local_library' ? { tracks: [] } : cmd === 'downloads'
        ? songs.filter((song) => window.testCopies.includes(song.id)).map((song) => ({ id: song.id, song, path: '/__fixture/offline.wav' })) : null,
      convertFileSrc: (path) => path,
    }
    await store.loadOnDisk()
    return songs.map((song) => song.id)
  })
  await page.route(root + '/**', (request) => request.abort())
  await page.evaluate(() => window.appStore.reconnect())
  const setCopies = (ids) => page.evaluate(async (ids) => {
    window.testCopies = ids
    await window.appStore.loadOnDisk()
  }, ids)
  await page.getByRole('button', { name: /^Слушать доступные · 0 из / }).waitFor()
  assert(await page.getByRole('button', { name: /^Слушать доступные · 0 из / }).isDisabled())
  assert(await page.locator('main').getByRole('button', { name: 'Перемешать', exact: true }).isDisabled())
  await setCopies(['t1'])
  const launch = page.getByRole('button', { name: /^Слушать доступные · 1 из / })
  await launch.click()
  assert.deepEqual(await page.evaluate(() => window.appStore.snapshot().queue.items.map(({ song }) => song.id)), ['t1'])
  await page.waitForFunction(() => window.appStore.snapshot().position > 0)
  await setCopies(albumIDs)
  await page.locator('main').getByRole('button', { name: 'Слушать', exact: true }).click()
  assert.deepEqual(await page.evaluate(() => window.appStore.snapshot().queue.items.map(({ song }) => song.id)), albumIDs)
  console.log('PASS offline album with zero, one, or all tracks: disabled controls, advancing playback, original order')
  await page.keyboard.press('Control+f')
  await page.getByRole('searchbox').fill(name)
  await page.locator('main').getByRole('button', { name, exact: true }).click()
  await page.getByRole('heading', { name, exact: true }).waitFor()
  console.log('PASS partial album starts its second track, offline pinned playlist remains searchable')

  const local = await open()
  await local.getByRole('button', { name: 'Начать без сервера' }).click()
  await local.locator('header').waitFor()
  await local.keyboard.press('Control+k')
  const commands = local.getByRole('dialog')
  await commands.getByRole('textbox').fill('Жанры')
  assert.equal(await commands.getByRole('option').filter({ hasText: 'Жанры' }).count(), 0)
  await local.keyboard.press('Escape')

  const installDisk = () => {
    const tracks = Array.from({ length: 10_000 }, (_, i) => ({ id: 'local:' + i, path: '/fixture/' + i + '.wav', title: 'Track ' + i, album: 'Album ' + (i % 90), artist: 'Artist', duration: 180 }))
    window.__TAURI_INTERNALS__ = { invoke: async (cmd) => cmd === 'local_library' ? { tracks } : cmd === 'downloads' ? [] : null, convertFileSrc: (path) => path }
  }
  await local.addInitScript(installDisk)
  await local.evaluate(installDisk)
  await local.evaluate(() => window.appStore.loadOnDisk())
  await local.getByRole('button', { name: 'Медиатека', exact: true }).click()
  const grid = local.locator('main [role=grid]').first()
  await grid.locator('[data-song-row]').first().waitFor()
  assert.equal(await grid.getAttribute('aria-rowcount'), '10001')
  assert((await grid.locator('[data-song-row]').count()) < 95)
  await grid.focus()
  await local.keyboard.press('End')
  await grid.locator('[data-song-row="9999"]').waitFor()
  assert.equal(await grid.evaluate((el) => document.getElementById(el.getAttribute('aria-activedescendant'))?.getAttribute('aria-rowindex')), '10001')
  await local.evaluate(() => window.appStore.update({ uiScale: 1.25, density: 'compact' }))
  await local.keyboard.press('Home')
  await grid.locator('[data-song-row="0"]').waitFor()
  await local.keyboard.press('End')
  const last = grid.locator('[data-song-row="9999"]')
  await last.waitFor()
  assert(await last.evaluate(row => {
    const bounds = row.getBoundingClientRect()
    const main = row.closest('main').getBoundingClientRect()
    return bounds.top >= main.top - 1 && bounds.bottom <= main.bottom + 1
  }), 'last row is visible at 125% zoom and compact density')
  console.log('PASS 10,000 local tracks, windowed DOM, End announces and reveals last row')

  const fixture = await local.evaluate(async () => {
    const s = window.appStore
    const song = s.snapshot().local[0]
    await s.toggleStar(song)
    const playlist = await s.createPlaylist('На прогулку', [song, song])
    return { id: song.id, list: playlist.id }
  })
  await local.reload()
  await local.locator('header').waitFor()
  const persisted = await local.evaluate(async ({ id, list }) => {
    const path = performance.getEntriesByType('resource').find((entry) => new URL(entry.name).pathname === '/src/state/store.ts').name
    const { store } = await import(path)
    await store.loadOnDisk()
    const result = () => ({ favorite: store.isFavorite({ id }), sequence: store.snapshot().deviceCollection.lists[list].songs.map((item) => item.id) })
    const before = result()
    return { before, list: store.visiblePlaylists().find((item) => item.id === list).name }
  }, fixture)
  assert.deepEqual(persisted, { before: { favorite: true, sequence: [fixture.id, fixture.id] }, list: 'На прогулку' })
  console.log('PASS local favorites and duplicate playlist entries survive a cold reload')
} finally {
  await browser.close()
}
