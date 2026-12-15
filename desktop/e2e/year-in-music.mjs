import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { chromium } from 'playwright-core'

const browser = await chromium.launch({executablePath:process.env.CHROME, args:['--autoplay-policy=no-user-gesture-required']})
const page = await browser.newPage({locale:'ru-RU',timezoneId:'Europe/Saratov',viewport:{width:1080,height:850}, acceptDownloads:true})
page.setDefaultNavigationTimeout(120_000)
const failures = []
page.on('pageerror',error => failures.push(error.message))
const origin = process.env.BASE ?? 'http://127.0.0.1:1431'
const mock = process.env.NOCTURNE_MOCK ?? 'http://127.0.0.1:4533/recap-desktop'
const output = process.env.OUTPUT
const button = name => page.getByRole('button',{name,exact:true})
const recap = page.locator('[data-year-recap]')
let storeURL
page.on('response', response => {
  if (new URL(response.url()).pathname === '/src/state/store.ts') storeURL = response.url()
})
const call = (fn,arg) => page.evaluate(async ({fn,arg,url}) => {
  if (!url) throw new Error('Store module not loaded')
  const {store} = await import(url)
  return Function('store','arg','return (' + fn + ')(store,arg)')(store,arg)
},{fn:fn.toString(),arg,url:storeURL})
async function enter() {
  await page.locator('button.year-entry').click()
}
async function setYear(year) {
  while (Number(await recap.locator('.year-selector span').innerText()) > year) await button('Предыдущий год').click()
  while (Number(await recap.locator('.year-selector span').innerText()) < year) await button('Следующий год').click()
}
async function capture(name) { if (output) await page.screenshot({path:output + '/' + name + '.png'}) }
try {
  const december = new Date('2026-12-15T12:00:00+04:00')
  await page.clock.install({time:december})
  await page.route('https://nocturne.razex.online/recap-time?*', route => route.fulfill({
    status:204, headers:{Date:december.toUTCString(), 'Cache-Control':'no-store',
      'Access-Control-Allow-Origin':'*', 'Access-Control-Expose-Headers':'Date, Age'}
  }))
  // В headless Chrome системное меню общего доступа нельзя закрыть. Проверяем файловую ветку.
  await page.addInitScript(() => Object.defineProperty(navigator,'canShare',{value:()=>false,configurable:true}))
  await page.goto(origin, {waitUntil:'domcontentloaded'})
  await button('Начать без сервера').click()
  await enter()
  await page.getByRole('heading',{name:'Здесь появится твой трек года'}).waitFor()
  console.log('PASS new device opens empty December recap from overview')
  await capture('desktop-empty')

  const error = await call((s,server)=>s.connect(server,'test','demo'),mock)
  assert.equal(error, undefined)
  assert.equal(await call(s=>s.snapshot().client?.supportsListeningHistory),true)
  await enter()
  await setYear(2026)
  await button('Добавить историю Navidrome').click()
  await recap.locator('.year-hero h2').waitFor()
  assert.match(await recap.locator('.year-hero').innerText(),/Тестовый трек 1/)
  await capture('desktop-track')
  await button('Год по месяцам').click()
  assert.equal(await recap.locator('.year-months li').count(),4)
  assert.equal(await recap.getByText('Минут на этом устройстве',{exact:true}).count(),0)
  await recap.locator('.year-months li').first().getByRole('button').click()
  assert.equal(await call(s=>s.snapshot().queue.current.song.id),'t2')
  await call(s=>s.pause())
  await capture('desktop-months')
  await button('Плейлист года').click()
  // В релизном WebView img-src запрещает blob:. Даже с правильным размером PNG могла исчезнуть обложка.
  const tauriConfig = JSON.parse(await readFile(new URL('../src-tauri/tauri.conf.json', import.meta.url), 'utf8'))
  const imagePolicy = tauriConfig.app.security.csp.split(';').map(rule => rule.trim()).find(rule => rule.startsWith('img-src '))
  assert.ok(imagePolicy)
  await page.evaluate(policy => {
    const meta = document.createElement('meta')
    meta.httpEquiv = 'Content-Security-Policy'; meta.content = policy
    document.head.append(meta)
  }, imagePolicy)
  const download = page.waitForEvent('download')
  await button('Поделиться карточкой').click()
  const card = await download
  assert.equal(card.suggestedFilename(),'Nocturne-2026.png')
  const bytes = await readFile(await card.path())
  assert.equal(bytes.subarray(1,4).toString(),'PNG')
  assert.equal(bytes.readUInt32BE(16),1080); assert.equal(bytes.readUInt32BE(20),1920)
  const albumColorPresent = await page.evaluate(async base64 => {
    const image = new Image()
    image.src = 'data:image/png;base64,' + base64
    await image.decode()
    const canvas = document.createElement('canvas')
    canvas.width = 108; canvas.height = 192
    const ctx = canvas.getContext('2d')
    ctx.drawImage(image, 0, 0, canvas.width, canvas.height)
    const {data} = ctx.getImageData(0, 0, canvas.width, canvas.height)
    let matches = 0
    for (let i=0; i<data.length; i+=4) if (data[i] === 140 && data[i+1] === 90 && data[i+2] === 200) matches++
    return matches > 12
  }, bytes.toString('base64'))
  assert.ok(albumColorPresent, 'Exported PNG must include album art under the release image policy')
  if (output) await card.saveAs(output+'/desktop-year-card.png')
  await recap.getByRole('button',{name:'Слушать',exact:true}).click()
  assert.deepEqual(await call(s=>s.snapshot().queue.items.map(i=>i.song.id)),['t0','s9','t2'])
  await call(s=>s.pause())
  await button('Сохранить плейлист').click()
  await page.getByRole('heading',{name:'Мой 2026'}).waitFor()
  assert.deepEqual(await page.locator('main [data-song-row]').evaluateAll(rows=>rows.map(row=>row.dataset.songId)),['t0','s9','t2'])
  console.log('PASS real Navidrome API, year ranking, four months, playback and ranked playlist; shared PNG 1080x1920')

  await call((s)=>s.section({kind:'home'}))
  await enter()
  await setYear(2025)
  await button('Добавить историю Navidrome').click()
  await recap.locator('.year-hero h2').waitFor()
  assert.match(await recap.locator('.year-hero').innerText(),/Прослушиваний: 1/)
  await call((s,server)=>s.connect(server,'other-listener','demo'),mock)
  assert.ok(!(await call(s=>s.visiblePlaylists().map(p=>p.name))).includes('Мой 2026'))
  await enter()
  await setYear(2026)
  await button('Добавить историю Navidrome').click()
  await button('Обновить историю Navidrome').waitFor()
  await recap.getByRole('heading',{name:'Здесь появится твой трек года'}).waitFor()
  console.log('PASS archive, empty second account, no previous account playlist or rankings')
  const legacy = new URL('/legacy-year',mock).href
  await call((s,server)=>s.connect(server,'test','demo'),legacy)
  await enter()
  await recap.getByRole('heading',{name:'Здесь появится твой трек года'}).waitFor()
  assert.equal(await button('Добавить историю Navidrome').count(),0)
  const other = new URL('/other-subsonic',mock).href
  await page.route('**/other-subsonic/rest/ping.view?**',route=>route.fulfill({contentType:'application/json',
    body:JSON.stringify({'subsonic-response':{status:'ok',version:'1.16.1',type:'other',serverVersion:'1.0.0'}})}))
  let nativeLogin = false
  page.on('request',req=>{ if (req.url() === other + '/auth/login') nativeLogin = true })
  await call((s,server)=>s.connect(server,'test','demo'),other)
  await enter()
  await recap.getByRole('heading',{name:'Здесь появится твой трек года'}).waitFor()
  assert.equal(await button('Добавить историю Navidrome').count(),0)
  assert.equal(nativeLogin,false)
  console.log('PASS older Navidrome and other Subsonic servers use local history; no native login sent to another vendor')
  await call(s=>s.disconnect())

  // Достаточно длинная запись для квалификации реального локального прослушивания.
  const length = 32 * 8000, audio = Buffer.alloc(44+length*2)
  audio.write('RIFF'); audio.writeUInt32LE(audio.length-8,4); audio.write('WAVEfmt ',8)
  audio.writeUInt32LE(16,16); audio.writeUInt16LE(1,20); audio.writeUInt16LE(1,22)
  audio.writeUInt32LE(8000,24); audio.writeUInt32LE(16000,28); audio.writeUInt16LE(2,32); audio.writeUInt16LE(16,34)
  audio.write('data',36); audio.writeUInt32LE(length*2,40)
  for(let i=0;i<length;i++) audio.writeInt16LE(Math.round(600*Math.sin(i/8)),44+i*2)
  await page.route('**/Local-Recap.wav',route=>route.fulfill({contentType:'audio/wav',body:audio}))
  // История на устройстве пополняется и когда сами итоги закрыты.
  await page.clock.setSystemTime(new Date('2026-11-15T12:00:00+04:00'))
  await page.evaluate(() => window.dispatchEvent(new Event('focus')))
  await call((s,url) => s.addWebTrack(url,'play'),origin+'/Local-Recap.wav')
  await page.waitForFunction(()=>window.__engine?.element.currentTime > .5)
  await call(s=>s.seek(23))
  await page.waitForTimeout(500)
  await call(s=>s.pause())
  await page.waitForFunction(async () => {
    const {readYear} = await import('/src/state/listening-history.ts')
    return (await readYear('on-device',2026)).some(play => play.seconds > 0)
  })
  const partial=await call(async () => {
    const {readYear} = await import('/src/state/listening-history.ts')
    const plays = await readYear('on-device',2026)
    return [plays.filter(play => play.counted).length, plays.reduce((seconds,play) => seconds + play.seconds, 0)]
  })
  assert.equal(partial[0],0); assert.ok(partial[1] > 0 && partial[1] < 5)
  await call(s=>{s.seek(0);s.resume()})
  await page.waitForFunction(()=>window.__engine?.element.currentTime > 17,{},{timeout:25000})
  await call(s=>s.pause())
  await page.clock.setSystemTime(december)
  await page.reload()
  await page.getByRole('button',{name:'Настройки',exact:true}).waitFor()
  await enter()
  await setYear(2026)
  await recap.getByRole('heading',{name:'Local-Recap'}).waitFor()
  await button('Плейлист года').click()
  await button('Сохранить плейлист').click()
  await page.getByRole('heading',{name:'Мой 2026'}).waitFor()
  assert.equal(await page.locator('main [data-song-row]').count(),1)
  const mixed = new URL('/recap-mixed-desktop',mock).href
  await call((s,server)=>s.connect(server,'test','demo'), mixed)
  await enter()
  await setYear(2026)
  await recap.getByRole('heading',{name:'Local-Recap'}).waitFor()
  await button('Плейлист года').click()
  assert.equal(await recap.locator('.year-list li').count(),1)
  const gate = Promise.withResolvers()
  await page.route('**/recap-mixed-desktop/api/scrobble?**',async route => {
    await gate.promise
    await route.continue()
  })
  const requested = page.waitForRequest(request => new URL(request.url()).pathname === '/recap-mixed-desktop/api/scrobble')
  await button('Добавить историю Navidrome').click()
  await requested
  try {
    assert.equal(await button('Сохранить плейлист').isDisabled(), true)
    assert.equal(await button('Поделиться карточкой').isDisabled(), true)
    assert.equal(await call(s=>!!s.savedYearPlaylist(2026)), false)
  } finally { gate.resolve() }
  await recap.locator('.year-list li').nth(3).waitFor()
  assert.equal(await button('Поделиться карточкой').isEnabled(),true)
  await button('Сохранить плейлист').click()
  await page.getByRole('heading',{name:'Мой 2026'}).waitFor()
  const combinedIds = await page.locator('main [data-song-row]').evaluateAll(rows=>rows.map(row=>row.dataset.songId))
  assert.equal(combinedIds.length,4)
  assert.deepEqual(combinedIds.filter(id=>!id.startsWith('local:')),['t0','s9','t2'])
  assert.match(combinedIds.find(id=>id.startsWith('local:')),/^local:web:/)
  console.log('PASS mixed recap blocks playlist save and PNG throughout native import; all four songs are saved afterwards')
  await call(s=>{s.update({language:'en'});s.section({kind:'home'})})
  await button('Settings').click()
  await page.getByRole('tab',{name:'Library',exact:true}).click()
  await button('Open year in music').click()
  await recap.getByRole('button',{name:'Track of the year',exact:true}).waitFor()
  console.log('PASS English archive through Settings → Library → Statistics')
  await page.clock.setSystemTime(new Date('2027-01-01T00:00:00+04:00'))
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')))
  await recap.waitFor({state:'detached'})
  await call(s => s.section({kind:'playlists'}))
  await page.locator('main [data-nav-anchor="playlist:year-account:2026"]').click()
  await page.getByRole('heading',{name:'Мой 2026'}).waitFor()
  assert.deepEqual(await page.locator('main [data-song-row]').evaluateAll(rows => rows.map(row => row.dataset.songId)), combinedIds)
  console.log('PASS saved year playlist remains available in January; November playback is included in December')
  assert.deepEqual(failures,[])
  console.log('PASS serverless actual playback, seek, pause/resume, disk persistence, local year playlist')
} catch(error) {
  console.error((await page.locator('main').innerText().catch(()=>'' )).slice(0,2000))
  console.error(await call(s=>({status:s.snapshot().status,type:s.snapshot().client?.isNavidrome,cap:s.snapshot().client?.supportsListeningHistory,offline:s.snapshot().offline})).catch(()=>undefined))
  throw error
} finally { await browser.close() }
