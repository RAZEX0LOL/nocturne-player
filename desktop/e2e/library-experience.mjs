// Настоящее окно React, временный профиль и подменные диск/сервер: данные слушателя не затрагиваются.
import assert from 'node:assert/strict'
import { mkdir } from 'node:fs/promises'
import { join } from 'node:path'
import { chromium } from 'playwright-core'

const executablePath = process.env.CHROME ?? `${process.env.HOME}/Library/Caches/ms-playwright/chromium-1228/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing`
const browser = await chromium.launch({ executablePath })
const page = await browser.newPage({
  locale: 'ru-RU', viewport: { width: 1090, height: 620 },
  userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/141.0.0.0 Safari/537.36',
})
const evidence = process.env.EVIDENCE_DIR
if (evidence) await mkdir(evidence, { recursive: true })
const capture = (name) => evidence ? page.screenshot({ path: join(evidence, name + '.png') }) : undefined
const errors = []
page.on('pageerror', (error) => errors.push(error.message))
const albums = Array.from({ length: 85 }, (_, id) => ({ id: 'al' + id, name: 'Album ' + id }))
const playlist = { id: 'road', name: 'В дорогу' }
let playlistTracks = ['A', 'B', 'A', 'C']
let disconnected = false
let rejectEdit = false
let deleted = false
let enteredWrite, releaseWrite
const writeStarted = new Promise((resolve) => { enteredWrite = resolve })
const writeReleased = new Promise((resolve) => { releaseWrite = resolve })
let enteredSearch, releaseSearch, enteredLateSearch, releaseLateSearch
const lateSearch = new Promise((resolve) => { enteredLateSearch = resolve })
const releaseLate = new Promise((resolve) => { releaseLateSearch = resolve })
const pendingSearch = new Promise((resolve) => { enteredSearch = resolve })
const released = new Promise((resolve) => { releaseSearch = resolve })
await page.route('**/rest/*.view?**', async (route) => {
  if (disconnected) return route.abort('connectionrefused')
  const url = new URL(route.request().url())
  const endpoint = url.pathname.split('/').pop()
  if (endpoint === 'search3.view') {
    const query = url.searchParams.get('query')
    if (query === 'previous') {
      enteredLateSearch()
      await releaseLate
      return route.fulfill({ json: { 'subsonic-response': { status: 'ok', searchResult3: { song: [{ id: 'stale', title: 'Late old song' }] } } } })
    }
    if (query === 'Another') return route.fulfill({ json: { 'subsonic-response': { status: 'ok', searchResult3: {} } } })
    enteredSearch()
    await released
    return route.fulfill({ status: 503, body: 'Unavailable' })
  }
  const params = url.searchParams
  if (['updatePlaylist.view', 'createPlaylist.view', 'deletePlaylist.view'].includes(endpoint)) {
    if (rejectEdit) return route.fulfill({ status: 503, body: 'Rejected edit' })
    if (params.getAll('songIdToAdd').includes('delayed')) {
      enteredWrite()
      await writeReleased
    }
    if (endpoint === 'deletePlaylist.view') deleted = true
    if (endpoint === 'createPlaylist.view') playlistTracks = params.getAll('songId')
    if (endpoint === 'updatePlaylist.view') {
      const removed = params.getAll('songIndexToRemove').map(Number)
      playlistTracks = [...playlistTracks.filter((_, i) => !removed.includes(i)), ...params.getAll('songIdToAdd')]
    }
    return route.fulfill({ json: { 'subsonic-response': { status: 'ok' } } })
  }
  const offset = Number(url.searchParams.get('offset') ?? 0)
  const body = endpoint === 'getAlbumList2.view' ? { albumList2: { album: albums.slice(offset, offset + Number(url.searchParams.get('size'))) } }
    : endpoint === 'getAlbum.view' ? { album: { id: url.searchParams.get('id'), song: [{ id: 'r1', title: 'Remote', duration: 100 }] } }
    : endpoint === 'getPlaylists.view' ? { playlists: { playlist: deleted ? [] : [playlist] } }
    : endpoint === 'getPlaylist.view' ? { playlist: { ...playlist, entry: playlistTracks.map((id) => ({ id, title: id, duration: 100 })) } }
    : {}
  await route.fulfill({ json: { 'subsonic-response': { status: 'ok', ...body } } })
})
const call = (fn, arg) => page.evaluate(async ({ source, arg }) => {
  const loaded = performance.getEntriesByType('resource').find((entry) => new URL(entry.name).pathname === '/src/state/store.ts')
  const { store } = await import(loaded?.name ?? '/src/state/store.ts')
  return Function('store', 'arg', `return (${source})(store, arg)`)(store, arg)
}, { source: fn.toString(), arg })
const installDisk = async () => page.evaluate(() => {
  const local = [{ id: 'local:a', title: 'Device track', path: '/fixture/a.wav' }, { id: 'local:b', title: 'Another track', path: '/fixture/b.wav' }]
  window.trashed = []
  window.__TAURI_INTERNALS__ = {
    invoke: async (command, args) => {
      if (command === 'local_library') return { tracks: local.filter((song) => !window.trashed.includes(song.path)) }
      if (command === 'remove_local') return window.trashed.push(args.path)
      if (command === 'load_credentials') return JSON.parse(sessionStorage.getItem('fixture-credentials') ?? 'null')
      if (command === 'save_credentials') sessionStorage.setItem('fixture-credentials', JSON.stringify(args.credentials))
      if (command === 'network_unmetered') return true
      const key = 'fixture-downloads-' + args?.account
      const files = JSON.parse(sessionStorage.getItem(key) ?? '{}')
      if (command === 'downloads') return Object.values(files)
      if (command === 'download_track') {
        if (args.id === 'C' && !window.allowLast) throw new Error('fixture disk unavailable')
        files[args.id] = { id: args.id, song: args.song, path: '/fixture/' + args.id, automatic: false, size: 10 }
        sessionStorage.setItem(key, JSON.stringify(files))
        return files[args.id]
      }
      return null
    },
    convertFileSrc: (path) => path,
  }
})
try {
  await page.goto(process.env.APP_URL ?? 'http://localhost:1431/')
  await page.getByRole('button', { name: 'Слушать музыку с компьютера — без сервера' }).click()
  const settings = page.getByRole('button', { name: 'Настройки', exact: true })
  await settings.focus()
  await page.keyboard.press('Space')
  await page.getByRole('tablist', { name: 'Настройки' }).waitFor()
  console.log('PASS: Space activates the focused settings button')

  await installDisk()
  await call((store) => store.connect('http://127.0.0.1:4533', 'test', 'demo'))
  await page.getByRole('button', { name: 'Альбомы', exact: true }).click()
  const album = page.locator('[data-nav-anchor="album:al40"]')
  await album.scrollIntoViewIfNeeded()
  const before = await page.locator('main').evaluate((area) => area.scrollTop)
  assert(before > 1000)
  await album.click()
  await page.getByRole('heading', { name: 'Album 40' }).waitFor()
  await page.locator('.album-metadata').filter({ hasText: 'Треков: 1 · 1:40' }).waitFor()
  await page.keyboard.press('Alt+ArrowLeft')
  await album.waitFor()
  const after = await page.locator('main').evaluate((area) => area.scrollTop)
  assert(Math.abs(before - after) < 4, `before=${before}, after=${after}`)
  assert(await album.evaluate((el) => document.activeElement === el))
  console.log(`PASS: Album 40 returns to its focus and scroll position (${before} → ${after})`)

  await page.getByRole('button', { name: 'Поиск', exact: true }).click()
  await page.locator('main input').fill('Device')
  await pendingSearch
  await page.locator('main .song-row', { hasText: 'Device track' }).waitFor()
  releaseSearch()
  await page.getByText('Сервер недоступен', { exact: false }).waitFor()
  assert.equal(await page.locator('main .song-row').count(), 1)
  await page.locator('main input').fill('previous')
  await lateSearch
  await page.locator('main input').fill('Another')
  await page.locator('main .song-row', { hasText: 'Another track' }).waitFor()
  const lateResponse = page.waitForResponse((response) => response.url().includes('query=previous'))
  releaseLateSearch()
  await lateResponse
  assert.deepEqual(await call((store) => store.snapshot().search.songs.map((song) => song.id)), ['local:b'])
  console.log('PASS: local search survives a slow response and a 503, and a late result cannot replace a new query')

  await page.getByRole('button', { name: 'На компьютере', exact: true }).click()
  const grid = page.getByRole('grid')
  await call((store) => {
    const toggle = store.toggle.bind(store)
    window.transportCalls = 0
    store.toggle = () => { window.transportCalls++; return toggle() }
  })
  await grid.focus()
  await page.keyboard.press('Space')
  assert.equal(await page.evaluate(() => window.transportCalls), 1)
  const metrics = await page.context().newCDPSession(page)
  await page.emulateMedia({ forcedColors: 'active' })
  for (const scale of [1.5, 2]) {
    await metrics.send('Emulation.setDeviceMetricsOverride', { width: Math.floor(1920 / scale), height: Math.floor(1080 / scale), deviceScaleFactor: scale, mobile: false })
    await grid.focus()
    await page.keyboard.press('ArrowDown')
    const styles = await page.evaluate(() => {
      const nav = document.querySelector('.room-section[aria-current="page"]')
      const selected = document.querySelector('.song-row[aria-selected="true"]')
      const grid = document.querySelector('.song-table')
      return {
        nav: getComputedStyle(nav).borderInlineStartWidth,
        selected: getComputedStyle(selected).outlineStyle,
        focus: getComputedStyle(grid).outlineStyle,
        fits: document.documentElement.scrollWidth <= window.innerWidth,
      }
    })
    assert.deepEqual(styles, { nav: '4px', selected: 'solid', focus: 'dashed', fits: true })
  }
  await capture('desktop-windows-high-contrast')
  await metrics.send('Emulation.clearDeviceMetricsOverride')
  await page.emulateMedia({ forcedColors: 'none' })
  console.log('PASS: focused grid, selected track and active section remain distinct at 150% and 200% in forced colors')
  await grid.focus()
  await page.keyboard.press('Control+a')
  await page.keyboard.press('Delete')
  const confirmation = page.getByRole('dialog')
  await confirmation.getByText('Выбрано файлов: 2.', { exact: false }).waitFor()
  await capture('desktop-trash-confirmation')
  await page.keyboard.press('Escape')
  assert.deepEqual(await page.evaluate(() => window.trashed), [])
  await grid.focus()
  await page.keyboard.press('Control+a')
  await page.keyboard.press('Delete')
  await confirmation.getByRole('button', { name: 'В корзину' }).click()
  await page.getByText('На компьютере пока нет музыки').waitFor()
  assert.deepEqual(await page.evaluate(() => window.trashed.sort()), ['/fixture/a.wav', '/fixture/b.wav'])
  console.log('PASS: Delete confirms the selection, Escape preserves both files and confirm sends them to trash')

  await call((store, playlist) => store.open({ kind: 'playlist', playlist }), playlist)
  await page.getByRole('button', { name: 'Хранить на устройстве' }).click()
  await page.getByText('Готово 3 из 4').waitFor()
  disconnected = true
  await page.reload()
  await page.getByRole('button', { name: 'Подключиться', exact: true }).waitFor()
  await installDisk()
  await call((store) => store.restore())
  await page.getByRole('button', { name: 'Плейлисты', exact: true }).click()
  await page.getByRole('button', { name: /В дорогу/ }).click()
  await page.getByText('Готово 3 из 4').waitFor()
  assert.deepEqual(await page.locator('main [data-song-id]').evaluateAll((nodes) => nodes.map((el) => el.dataset.songId)), playlistTracks)
  await capture('desktop-playlist-offline')
  console.log('PASS: a cold offline playlist keeps its order, duplicates and partial availability')

  disconnected = false
  playlistTracks = [...playlistTracks, 'D']
  await page.evaluate(() => { window.allowLast = true })
  await call((store) => store.reconnect())
  await page.getByText('Готово 5 из 5').waitFor()
  await call((store) => store.section({ kind: 'local' }))
  const contents = () => call((store) => {
    const key = 'nocturne.v2.savedPlaylists.' + encodeURIComponent(store.snapshot().client.credentials.account)
    return JSON.parse(localStorage.getItem(key)).data.road.songs.map((song) => song.id)
  })
  playlistTracks.push('external')
  await call((store, playlist) => store.addToPlaylist(playlist, [{ id: 'E', title: 'E' }, { id: 'E', title: 'E' }]), playlist)
  assert.deepEqual(await contents(), ['A', 'B', 'A', 'C', 'D', 'external', 'E', 'E'])
  await call((store, playlist) => store.removeFromPlaylist(playlist, [2]), playlist)
  assert.deepEqual(await contents(), ['A', 'B', 'C', 'D', 'external', 'E', 'E'])
  await call((store, playlist) => store.reorderPlaylist(playlist, [6], 1), playlist)
  assert.deepEqual(await contents(), ['A', 'E', 'B', 'C', 'D', 'external', 'E'])
  console.log('PASS: edits outside the playlist persist additions, server changes and the selected duplicate occurrence')

  rejectEdit = true
  const expected = [...playlistTracks]
  await call(async (store, playlist) => {
    await store.addToPlaylist(playlist, [{ id: 'rejected', title: 'Rejected' }])
    await store.removeFromPlaylist(playlist, [1])
    await store.reorderPlaylist(playlist, [4], 0)
    await store.deletePlaylist(playlist)
  }, playlist)
  assert.deepEqual(await contents(), expected)
  assert.deepEqual(await call((store) => store.snapshot().songs.road.map((song) => song.id)), expected)
  assert(await call((store) => !!store.snapshot().error && !store.snapshot().notice))
  rejectEdit = false
  console.log('PASS: rejected add, remove, reorder and delete leave the saved list intact without a success notice')
  await call(async (store) => {
    const shared = store.snapshot().savedPlaylists.road.songs[0]
    store.savePlaylist({ id: 'second', name: 'Second playlist' }, [shared])
    store.unpinPlaylist('road')
    await store.loadOnDisk()
  })
  assert.deepEqual(await call((store) => Object.keys(store.snapshot().savedPlaylists)), ['second'])
  assert(await call((store) => !!store.snapshot().downloads.A))
  await call((store) => store.connect('http://127.0.0.1:4533', 'another', 'demo'))
  assert.deepEqual(await call((store) => Object.keys(store.snapshot().savedPlaylists)), [])
  await call((store) => store.connect('http://127.0.0.1:4533', 'test', 'demo'))
  await call((store, playlist) => store.open({ kind: 'playlist', playlist }), playlist)
  await page.getByRole('button', { name: 'Хранить на устройстве' }).click()
  await page.locator('button[aria-pressed="true"]', { hasText: 'Хранить на устройстве' }).waitFor()
  const oldWrite = call((store, playlist) => store.addToPlaylist(playlist, [{ id: 'delayed', title: 'Delayed' }]), playlist)
  await writeStarted
  await call((store) => store.connect('http://127.0.0.1:4533', 'another', 'demo'))
  releaseWrite()
  await oldWrite
  assert.deepEqual(await call((store) => Object.keys(store.snapshot().savedPlaylists)), [])
  assert.equal(await call((store) => store.snapshot().songs.road), undefined)
  assert(!(await call((store) => store.snapshot().notice ?? '')).includes('Добавлено'))
  await call((store) => store.connect('http://127.0.0.1:4533', 'test', 'demo'))
  await call((store, playlist) => store.deletePlaylist(playlist), playlist)
  assert(!await call((store) => !!store.snapshot().savedPlaylists.road || !!store.snapshot().songs.road))
  assert(await call((store) => !!store.snapshot().downloads.A))
  console.log('PASS: switching accounts ignores an old write; confirmed deletion removes the pin and preserves shared audio')
  console.log('PASS: reconnect retries missing tracks, adds new tracks and isolates another account')
  console.log('PASS: unpinning one playlist preserves the file used by another')
  assert.deepEqual(errors, [])
} catch (err) {
  const state = await call((store) => ({ error: store.snapshot().error, status: store.snapshot().status, offline: store.snapshot().offline, view: store.snapshot().view.kind })).catch(() => null)
  console.error({ state, errors, screen: (await page.locator('body').innerText()).slice(0, 360) })
  throw err
} finally {
  await browser.close()
}
