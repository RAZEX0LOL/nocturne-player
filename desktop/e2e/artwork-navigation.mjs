import { openServerForm } from './server-form.mjs'
import assert from 'node:assert/strict'
import { mkdir } from 'node:fs/promises'
import { chromium, webkit } from 'playwright-core'

const engine = process.env.ENGINE ?? 'chromium'
const platform = process.env.PLATFORM ?? (engine === 'webkit' ? 'macos' : 'windows')
const browser = engine === 'webkit'
  ? await webkit.launch({ executablePath: process.env.WEBKIT })
  : await chromium.launch({ executablePath: process.env.CHROME, args: ['--autoplay-policy=no-user-gesture-required'] })
try {
  const page = await browser.newPage({
    viewport: { width: 1280, height: 800 }, locale: 'ru-RU', reducedMotion: 'reduce', hasTouch: true,
    userAgent: platform === 'windows' ? 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/144.0 Safari/537.36' : undefined,
  })
  page.setDefaultTimeout(60000)
  const errors = []
  const remoteAlbums = []
  page.on('pageerror', error => errors.push(error.message))
  page.on('request', request => {
    const url = new URL(request.url())
    if (url.pathname.endsWith('/getAlbum.view')) remoteAlbums.push(url.searchParams.get('id'))
  })
  const capture = async name => {
    if (!process.env.SHOTS) return
    await mkdir(process.env.SHOTS, { recursive: true })
    await page.mouse.move(2,2)
    await page.evaluate(() => document.fonts.ready)
    await page.screenshot({ path: process.env.SHOTS + '/' + platform + '-' + name + '.png' })
  }
  const base = process.env.BASE ?? 'http://localhost:1431'
  await page.goto(base)
  await openServerForm(page)
  const fields = page.locator('form input')
  await fields.nth(0).fill(process.env.SERVER ?? 'http://127.0.0.1:4533')
  await fields.nth(1).fill('test')
  await fields.nth(2).fill('demo')
  await page.locator('button[type=submit]').click()
  const title = await page.locator('.featured-copy h1').innerText()
  const hero = page.locator('button.featured-art')
  await hero.click({ position: { x: 8, y: 8 } })
  assert.equal(await page.locator('.album-title').innerText(), title)
  assert.equal(await page.locator('footer').count(), 0)
  await page.getByRole('button', { name: 'Назад', exact: true }).click()
  await page.locator('.featured-actions .btn-accent').click()
  const footer = page.locator('footer')
  await footer.getByRole('button', { name: 'Пауза', exact: true }).click()
  await footer.locator('[data-album-art]').click()
  assert.equal(await page.locator('.album-title').innerText(), title)
  const room = page.getByRole('dialog', { name: 'Сейчас играет' })
  const openPlayer = () => footer.getByRole('button', { name: 'Сейчас играет', exact: true }).click()
  const grip = room.locator('.stage-grip')
  await openPlayer()
  await room.getByRole('button',{name:'Обложка',exact:true}).click()
  await room.locator('button.stage-cover').click()
  assert.equal(await page.locator('.album-title').innerText(), title)
  await openPlayer()
  await room.getByRole('button',{name:'Пластинка',exact:true}).click()
  await room.locator('button.stage-record').waitFor()
  const box = await grip.boundingBox()
  const x = box.x + box.width / 2
  const y = box.y + box.height / 2
  async function swipe(dx,dy) {
    await page.mouse.move(x,y)
    await page.mouse.down()
    await page.mouse.move(x+dx,y+dy,{ steps:6 })
    await page.mouse.up()
  }
  await swipe(75,22)
  assert.ok(await room.isVisible())
  await swipe(1,14)
  assert.ok(await room.isVisible())
  await swipe(1,94)
  await room.waitFor({state:'hidden'})
  assert.ok(await footer.getByRole('button', { name:'Воспроизвести', exact:true }).isVisible())
  if (engine === 'chromium') {
    await openPlayer()
    const cdp = await page.context().newCDPSession(page)
    await cdp.send('Input.dispatchTouchEvent',{ type:'touchStart',touchPoints:[{x,y}] })
    await cdp.send('Input.dispatchTouchEvent',{ type:'touchMove',touchPoints:[{x,y:y+90}] })
    await cdp.send('Input.dispatchTouchEvent',{ type:'touchEnd',touchPoints:[] })
    await room.waitFor({state:'hidden'})
  }
  await page.getByRole('button',{name:'Медиатека',exact:true}).click()
  await page.locator('.collection-grid .group img').first().waitFor()
  await capture('library')
  await page.getByRole('button',{name:/^Поиск/}).first().click()
  const search = page.getByRole('searchbox')
  await search.fill(title)
  await page.locator('.search-page .collection-grid .group button').first().waitFor()
  await capture('search')
  await page.getByRole('button',{name:'Настройки',exact:true}).click()
  const tabs = page.getByRole('tablist',{name:'Настройки'})
  await tabs.getByRole('tab',{name:'Звук и воспроизведение'}).click()
  assert.ok(await page.getByRole('tabpanel').getByText('Качество потока',{exact:true}).isVisible())
  await tabs.getByRole('tab',{name:'Звук и воспроизведение'}).press('Home')
  await page.getByRole('radiogroup',{name:'Тема',exact:true}).waitFor()
  await capture('settings')
  await page.setViewportSize({width:720,height:560})
  const outside = await page.getByRole('tabpanel').evaluate(n => n.scrollWidth > n.clientWidth+1)
  assert.equal(outside,false)
  await capture('settings-compact')
  await page.getByRole('button',{name:'Настройки',exact:true}).click()
  await page.getByRole('button',{name:'На компьютере',exact:true}).click()
  await page.evaluate(async () => {
    const url = performance.getEntriesByType('resource').find(entry => new URL(entry.name).pathname === '/src/state/store.ts').name
    const { store } = await import(url)
    const tracks = [
      { id:'local:b', path:'/fixture/Collection/B.wav',title:'Второй файл',album:'На диске',artist:'Гость',albumArtist:'Автор',track:2 },
      { id:'local:a', path:'/fixture/Collection/A.wav',title:'Первый файл',album:'На диске',artist:'Автор',albumArtist:'Автор',track:1 },
      { id:'local:solo',path:'/fixture/raw.wav',title:'Без альбома' },
    ]
    window.__TAURI_INTERNALS__ = {invoke: async cmd => cmd==='local_library' ? {folder:'/fixture',tracks} : []}
    try { await store.loadOnDisk() } finally { delete window.__TAURI_INTERNALS__ }
    if (store.albumRoute({ id:'local:solo',title:'Без альбома' })) throw Error('Unlinked standalone file')
    if (store.albumTag({id:'local:solo',title:'Без альбома',album:'Old folder'}) !== undefined) throw Error('Stale folder tag in restored queue')
    const archived = {id:'local:a',title:'Старая очередь'}
    if (store.albumRoute(archived) || store.deviceLibrary.albums.size) throw Error('Imported tags created an album')
    store.createDeviceAlbum('На диске', new Set(['local:a', 'local:b']))
    if (store.albumRoute(archived)?.album?.name !== 'На диске') throw Error('Restored local queue link')
  })
  const requestsBefore = remoteAlbums.length
  const localPage = page.locator('main')
  await localPage.getByRole('button',{name:'Альбомы',exact:true}).click()
  await localPage.locator('.collection-grid .group > button').first().click()
  assert.equal(await page.locator('.album-title').innerText(),'На диске')
  assert.equal(await page.locator('[data-song-row="0"]').getAttribute('data-song-id'),'local:a')
  assert.ok((await page.locator('[data-song-row="0"]').textContent()).includes('Первый файл'))
  assert.equal(await page.locator('[data-song-row]').count(),2)
  assert.equal(remoteAlbums.length,requestsBefore)
  assert.deepEqual(errors,[])
  console.log('PASS '+platform+'/'+engine+': home, player and footer album links; independent play and artwork modes; down drag, horizontal and short cancellation; library, search and settings; local album, track order, restored queue, and no link for standalone files.')
} finally { await browser.close() }
