// Сервер меняет состав старого альбома; проверяем настоящий store, UI и сохранённый кэш.
import assert from 'node:assert/strict'
import { chromium } from 'playwright-core'

const executablePath = process.env.CHROME ?? `${process.env.HOME}/Library/Caches/ms-playwright/chromium-1228/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing`
const browser = await chromium.launch({ executablePath })
const page = await browser.newPage({
  locale: 'ru-RU',
  viewport: { width: 1280, height: 800 },
  userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/146.0.0.0 Safari/537.36 Edg/146.0.0.0',
})
const errors = []
page.on('pageerror', (error) => errors.push(error.message))
let count = 1
let trackListRequests = 0
let unavailable = false
let invalidCatalog = false
let albumUnavailable = false
let noConnection = false
let catalog
let holdPage = false
let pageEntered, releasePage
const entered = new Promise((resolve) => { pageEntered = resolve })
const gate = new Promise((resolve) => { releasePage = resolve })
const album = { id: 'album', name: 'Growing album', artist: 'Artist' }
const songs = () => Array.from({ length: count }, (_, i) => ({
  id: `s${i}`, title: `Track ${i + 1}`, albumId: album.id, duration: 100, created: new Date(Date.UTC(2026, 10, i + 1)).toISOString(),
}))
await page.route('**/rest/*.view?**', async (route) => {
  if (unavailable) return route.fulfill({ status: 503, body: 'Unavailable' })
  const url = new URL(route.request().url())
  const endpoint = url.pathname.split('/').pop()
  if (endpoint === 'getAlbum.view') trackListRequests++
  if (albumUnavailable && endpoint === 'getAlbum.view') return route.fulfill({ status: 503, body: 'Unavailable' })
  if (noConnection) return route.abort('internetdisconnected')
  if (invalidCatalog && endpoint === 'getAlbumList2.view' && url.searchParams.get('type') === 'newest') {
    return route.fulfill({ json: { 'subsonic-response': { status: 'ok' } } })
  }
  const offset = Number(url.searchParams.get('offset') ?? 0)
  const albums = catalog ?? [album, ...(count > 2 ? [{ id: 'new-album', name: 'New album' }] : [])]
  const body = endpoint === 'getAlbum.view' ? { album: { ...album, song: songs() } }
    : endpoint === 'getAlbumList2.view' ? { albumList2: { album: albums.slice(offset, offset + Number(url.searchParams.get('size'))) } }
    : {}
  if (holdPage && endpoint === 'getAlbumList2.view' && offset === 60) {
    holdPage = false
    pageEntered()
    await gate
  }
  await route.fulfill({ json: { 'subsonic-response': { status: 'ok', ...body } } })
})
let activeStore
async function bindStore() {
  // После HMR Vite подставляет версию в URL импорта. Второй импорт без версии создал бы другой store.
  activeStore = await page.evaluateHandle(async () => {
    const module = performance.getEntriesByType('resource').find((entry) => new URL(entry.name).pathname === '/src/state/store.ts')
    return (await import(module.name)).store
  })
}
const call = (fn) => activeStore.evaluate((store, source) => Function('store', `return (${source})(store)`)(store), fn.toString())
const connect = () => call((store) => store.connect('http://127.0.0.1:4533', 'test', 'demo'))
const open = () => call((store) => store.open({ kind: 'album', album: { id: 'album', name: 'Growing album' } }))
const rows = page.locator('main .song-row')
try {
  await page.goto('http://localhost:1431/')
  await page.getByRole('button', { name: 'Начать без сервера' }).waitFor()
  await bindStore()
  assert.equal(await page.evaluate(async () => (await import('/src/native.ts')).platformName), 'windows')
  await connect()
  const homeRefresh = page.locator('main').getByRole('button', { name: 'Обновить', exact: true })
  const checkedAt = () => call((store) => store.snapshot().catalogCheckedAt)
  const homeStamp = page.locator('main').getByRole('status')
  await rows.filter({ hasText: 'Track 1' }).waitFor()
  await page.waitForLoadState('networkidle')
  assert.equal(trackListRequests, 1)
  const initialStamp = await checkedAt()
  count = 2
  await homeRefresh.click()
  await rows.filter({ hasText: 'Track 2' }).waitFor()
  await page.waitForLoadState('networkidle')
  assert.equal(trackListRequests, 2)
  assert.match(await rows.first().innerText(), /Track 2/)
  assert.ok(await checkedAt() > initialStamp)
  const savedStamp = await checkedAt()
  const checkedText = (await homeStamp.filter({ hasText: 'Обновлено' }).innerText()).replace('Обновлено ', '')
  console.log('PASS: Windows home refresh keeps the album ID and shows its newly added track first')

  albumUnavailable = true
  await homeRefresh.click()
  await homeStamp.filter({ hasText: 'Сохранённая версия' }).waitFor({ timeout: 5000 })
  assert.equal(await checkedAt(), savedStamp)
  assert.equal(await rows.count(), 2)
  albumUnavailable = false
  console.log('PASS: a failed track list keeps the previous time even when the album catalog itself responds')

  invalidCatalog = true
  await homeRefresh.click()
  await homeStamp.filter({ hasText: 'Не удалось обновить медиатеку' }).waitFor()
  assert.ok((await homeStamp.filter({ hasText: 'Сохранённая версия' }).innerText()).includes(checkedText))
  assert.equal(await checkedAt(), savedStamp)
  assert.equal(await rows.count(), 2)
  invalidCatalog = false
  noConnection = true
  await homeRefresh.click()
  await homeStamp.filter({ hasText: 'Нет связи с сервером' }).waitFor()
  assert.ok((await homeStamp.filter({ hasText: 'Сохранённая версия' }).innerText()).includes(checkedText))
  assert.equal(await checkedAt(), savedStamp)
  await page.locator('main').getByText('Growing album', { exact: true }).waitFor()
  console.log('PASS: malformed responses and a disconnected Windows home retain the last successful time and cached catalog')

  noConnection = false
  invalidCatalog = true
  await call((store) => store.connect('http://127.0.0.1:4533', 'another', 'demo'))
  await homeStamp.filter({ hasText: 'Ещё не обновлялось' }).waitFor()
  assert.equal(await checkedAt(), undefined)
  assert.equal(await call((store) => store.snapshot().recent.length), 0)
  await connect()
  await homeStamp.filter({ hasText: 'Сохранённая версия' }).waitFor()
  assert.equal(await checkedAt(), savedStamp)
  assert.deepEqual(await call((store) => store.snapshot().recent.map((item) => item.id)), [album.id])
  console.log('PASS: a second account starts without the first account’s timestamp or albums; returning restores its own cache')

  invalidCatalog = false
  await page.locator('nav').getByRole('button', { name: 'Альбомы', exact: true }).click()
  count = 3
  catalog = [album]
  const beforeReturn = trackListRequests
  await page.locator('nav').getByRole('button', { name: 'Главная', exact: true }).click()
  await rows.filter({ hasText: 'Track 3' }).waitFor()
  await page.waitForLoadState('networkidle')
  assert.equal(trackListRequests, beforeReturn + 1)
  console.log('PASS: returning to Windows home fetches the current track list exactly once, as do sign-in and manual refresh')

  count = 1
  catalog = undefined
  await homeRefresh.click()
  await page.waitForFunction(() => document.querySelectorAll('main .song-row').length === 1)
  await open()
  await page.waitForFunction(() => document.querySelectorAll('main .song-row').length === 1)
  count = 2
  await page.getByRole('button', { name: 'Обновить', exact: true }).click()
  await page.waitForFunction(() => document.querySelectorAll('main .song-row').length === 2)
  console.log('PASS: refresh reveals a new track in an already cached album')
  count = 3
  await call((store) => store.section({ kind: 'home' }))
  await open()
  await page.waitForFunction(() => document.querySelectorAll('main .song-row').length === 3)
  console.log('PASS: reopening an album revalidates its songs')
  await page.waitForTimeout(300)
  await page.reload()
  await page.getByRole('button', { name: 'Настройки', exact: true }).waitFor()
  await bindStore()
  count = 4
  await connect()
  await open()
  await page.waitForFunction(() => document.querySelectorAll('main .song-row').length === 4)
  console.log('PASS: persisted catalog does not hide tracks after restart')
  await call(async (store) => { store.section({ kind: 'albums' }); await store.moreAlbums() })
  await page.waitForFunction((store) => store.snapshot().albums.length === 2, activeStore)
  count = 2
  await call((store) => store.refresh())
  assert.deepEqual(await call((store) => store.snapshot().albums.map((a) => a.id)), ['album'])
  console.log('PASS: refresh replaces the album catalog without retaining removed albums')
  await open()
  await page.waitForFunction(() => document.querySelectorAll('main .song-row').length === 2)
  unavailable = true
  await call((store) => store.refresh())
  assert.equal(await rows.count(), 2)
  assert.equal(await call((store) => store.snapshot().albums.length), 1)
  console.log('PASS: server failure preserves cached songs and albums')
  unavailable = false
  await call((store) => store.section({ kind: 'home' }))
  catalog = Array.from({ length: 65 }, (_, i) => ({ id: `a${i}`, name: `Album ${i}` }))
  await call((store) => store.refresh())
  assert.equal(await call((store) => store.snapshot().albums.length), 60)
  holdPage = true
  await call((store) => { void store.moreAlbums() })
  await entered
  catalog.unshift({ id: 'inserted', name: 'A new first album' })
  await call((store) => store.refresh())
  releasePage()
  await page.waitForTimeout(200)
  assert.deepEqual(await call((store) => store.snapshot().albums.map((a) => a.id)), catalog.slice(0, 60).map((a) => a.id))
  await call((store) => Promise.all([store.moreAlbums(), store.moreAlbums()]))
  assert.deepEqual(await call((store) => store.snapshot().albums.map((a) => a.id)), catalog.map((a) => a.id))
  console.log('PASS: a late page cannot mix old offsets into the refreshed catalog; parallel pagination does not duplicate albums')
  catalog.unshift({ id: 'another', name: 'Another first album' })
  await call((store) => store.refresh())
  assert.deepEqual(await call((store) => store.snapshot().albums.map((a) => a.id)), catalog.map((a) => a.id))
  console.log('PASS: refresh revalidates all previously loaded pages')
  assert.deepEqual(errors, [])
} catch (error) {
  if (activeStore) console.error(await call((store) => ({ status: store.snapshot().status, view: store.snapshot().view.kind, songs: store.snapshot().songs, error: store.snapshot().error })))
  console.error('UI:', await page.locator('body').innerText(), 'Runtime errors:', errors)
  throw error
} finally { await browser.close() }
