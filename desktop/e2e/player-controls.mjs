import { openServerForm } from './server-form.mjs'
import assert from 'node:assert/strict'
import { mkdir } from 'node:fs/promises'
import { chromium, webkit } from 'playwright-core'

const engine = process.env.ENGINE ?? 'chromium'
const base = process.env.BASE ?? 'http://localhost:1431'
const server = process.env.SERVER ?? 'http://127.0.0.1:4533'
const platform = process.env.PLATFORM ?? 'macos'
const userAgent = platform === 'windows' ? 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/144.0 Safari/537.36' : undefined
const browser = engine === 'webkit' ? await webkit.launch({ executablePath: process.env.WEBKIT }) : await chromium.launch({
  executablePath: process.env.CHROME, args: ['--autoplay-policy=no-user-gesture-required'],
})
try {
  const page = await browser.newPage({ viewport: { width: 1380, height: 840 }, locale: 'ru-RU', userAgent, reducedMotion: 'reduce' })
  page.setDefaultTimeout(60000)
  const errors = []
  page.on('pageerror', error => errors.push(error.message))
  // Один и тот же куплет приходит сначала через обычный Subsonic, потом с таймкодами OpenSubsonic.
  const verse = [
    'В окнах напротив погасли огни,', 'Кто-то оставил окно приоткрытым.',
    'Ночью вдоль берега ходят трамваи,', 'В каждом по лампе над крайней ступенью.',
    '', 'Первый гудок разбудил переправу,', 'Снова вода отражает дома.', '',
  ]
  const lines = [...verse, ...verse, ...verse, ...verse]
  let synced = false
  await page.route(/\/rest\/getLyrics(BySongId)?\.view\?/, async route => {
    const structured = route.request().url().includes('getLyricsBySongId')
    const lyric = structured ? { lyricsList: { structuredLyrics: synced ? [{
      synced: true, lang: 'rus', line: lines.map((value, index) => ({ start: index * 500, value })),
    }] : [] } } : { lyrics: { value: lines.join('\n') } }
    await route.fulfill({ json: { 'subsonic-response': { status: 'ok', version: '1.16.1', ...lyric } } })
  })
  await page.goto(base)
  await openServerForm(page)
  const inputs = page.locator('form input')
  await inputs.nth(0).fill(server)
  await inputs.nth(1).fill('test')
  await inputs.nth(2).fill('demo')
  await page.locator('button[type=submit]').click()
  await page.locator('.featured-actions .btn-accent').click()
  const footer = page.locator('footer')
  await footer.getByRole('button', { name: 'Пауза', exact: true }).click()
  await footer.getByRole('button', { name: 'Сейчас играет', exact: true }).click()
  const room = page.getByRole('dialog', { name: 'Сейчас играет' })
  const tools = room.locator('.stage-tools')
  const shuffle = room.getByRole('button', { name: 'Перемешивать', exact: true })
  const repeat = room.getByRole('button', { name: 'Режим повтора', exact: true })
  await shuffle.press('Space')
  assert.equal(await shuffle.getAttribute('aria-pressed'), 'true')
  await shuffle.press('Space')
  assert.equal(await shuffle.getAttribute('aria-pressed'), 'false')
  for (const [mode, pressed] of [['все', 'true'], ['один трек', 'true'], ['откл.', 'false']]) {
    await repeat.press('Enter')
    assert.equal(await repeat.getAttribute('title'), 'Повтор: ' + mode)
    assert.equal(await repeat.getAttribute('aria-pressed'), pressed)
  }
  assert.ok(await room.getByRole('button', { name: 'Воспроизвести', exact: true }).isVisible())
  const update = values => page.evaluate(async values => {
    const url = performance.getEntriesByType('resource').find(entry => new URL(entry.name).pathname === '/src/state/store.ts')?.name
    const { store } = await import(url)
    store.update(values)
  }, values)
  const capture = async name => {
    if (!process.env.SHOTS) return
    await mkdir(process.env.SHOTS, { recursive: true })
    await page.mouse.move(4,4)
    await page.evaluate(() => document.fonts.ready)
    await page.screenshot({ path: process.env.SHOTS + '/' + platform + '-' + name + '.png' })
  }
  await tools.getByRole('combobox', { name: 'Скорость воспроизведения' }).selectOption('1.5')
  await page.waitForFunction(() => window.__engine.decks.every(deck => deck.element.playbackRate === 1.5))
  await tools.getByRole('button', { name: 'Вывод звука' }).click()
  const outputMenu = room.getByRole('dialog', { name: 'Вывод звука' })
  await outputMenu.getByRole('button', { name: 'Восстановить звук' }).waitFor()
  await outputMenu.getByRole('button', { name: 'Выбрать устройство в системе' }).click()
  await room.getByRole('status').getByText(/Выберите устройство/).waitFor()
  await outputMenu.getByRole('button', { name: 'Закрыть' }).click()
  await tools.getByRole('tab', { name: 'Плеер' }).click()
  await capture('player')
  await tools.getByRole('tab', { name: 'Текст' }).click()
  const lyrics = room.locator('.song-lyrics-large')
  await lyrics.locator('p').first().waitFor()
  assert.equal(await lyrics.locator('p').count(), lines.length)
  assert.ok((await lyrics.locator('p').nth(4).innerText()).trim() === '')
  const typography = () => lyrics.evaluate(node => {
    const s = getComputedStyle(node)
    return { size: parseFloat(s.fontSize), leading: parseFloat(s.lineHeight), align: s.textAlign, width: node.clientWidth }
  })
  const plain = await typography()
  assert.ok(plain.size >= 19 && plain.leading / plain.size >= 1.48 && plain.width > 320, JSON.stringify(plain))
  await capture('plain-lyrics')
  synced = true
  await room.getByRole('button', { name: 'Следующий трек' }).click()
  await room.getByRole('button', { name: 'Пауза', exact: true }).click()
  const timed = lyrics.getByRole('button').first()
  await timed.waitFor()
  assert.deepEqual(await typography(), plain)
  await lyrics.locator('[data-line="11"]').evaluate(node => node.click())
  await page.waitForFunction(() => window.__engine.element.currentTime >= 5.4)
  await lyrics.locator('[aria-current=time]').waitFor()
  await capture('synced-lyrics')
  const layouts = []
  for (const [width, height, scale] of [[1024,640,1], [720,560,1], [720,560,1.25]]) {
    await page.setViewportSize({ width, height })
    await update({ uiScale: scale, lyricsAlign: 'center', lyricsScale: 1.45 })
    await page.waitForFunction(scale => document.documentElement.style.zoom === String(scale), scale)
    for (const tab of ['Плеер', 'Очередь', 'Текст']) {
      await tools.getByRole('tab', { name: tab }).click()
      const buttons = await room.locator('.stage-play').evaluate(play =>
        [...play.parentElement.children].map(button => {
          const box = button.getBoundingClientRect()
          return { name: button.getAttribute('aria-label'), x: box.x, right: box.right, height: box.height, midY: box.y + box.height / 2 }
        }))
      const context = JSON.stringify({ width, height, scale, tab, buttons })
      assert.deepEqual(buttons.map(b => b.name), ['Перемешивать', 'Предыдущий трек', 'Воспроизвести', 'Следующий трек', 'Режим повтора'], context)
      for (const [index, button] of buttons.entries()) {
        assert.ok(button.height > 0 && button.right > button.x, context)
        assert.ok(Math.abs(button.midY - buttons[2].midY) <= 1, context)
        if (index > 0) assert.ok(button.x >= buttons[index - 1].right - 1, context)
      }
      const result = await room.evaluate(node => {
        const box = node.getBoundingClientRect()
        const main = node.querySelector('.stage-main'), body = node.querySelector('.stage-body')
        const cs = [...node.querySelectorAll('.stage-tools button, .stage-tools input, .stage-tools select, .stage-main button, .stage-main input')].filter(el => el.getClientRects().length)
        const lost = cs.filter(el => {const r = el.getBoundingClientRect(); return r.left < -1 || r.top < -1 || r.right > box.right + 1 || r.bottom > box.bottom + 1 || (main.contains(el) && (r.bottom > body.getBoundingClientRect().bottom + 1 || r.top < body.getBoundingClientRect().top - 1))}).map(el => el.textContent || el.getAttribute('aria-label'))
        const rect = (el) => [...['x','y','width','height']].map(k => Math.round(el.getBoundingClientRect()[k]))
        const boxes = Object.fromEntries(['.now-playing','.stage-header','.stage-tools','.stage-body','.stage-main','.stage-art','.stage-art-options','.stage-title','.stage-notes'].map(k => [k,rect(document.querySelector(k))]))
        return { boxes, lost, mainOverflow: main.scrollHeight - main.clientHeight, windowScroll: Math.round(node.scrollHeight - node.clientHeight) }
      })
      if (result.lost.length || result.mainOverflow > 1) await capture('short-' + tab)
      assert.deepEqual(result.lost, [], JSON.stringify({ width,height,scale,tab,result }))
      assert.ok(result.mainOverflow <= 1 && result.windowScroll <= 1, JSON.stringify({ width,height,scale,tab,result }))
    }
    const large = await typography()
    assert.equal(large.align,'center')
    assert.ok(large.size >= 27)
    layouts.push([width,height,scale])
    if (scale === 1.25) await capture('lyrics-125')
  }
  assert.deepEqual(errors,[])
  console.log('PASS five transport buttons in order on Player, Queue and Lyrics; keyboard shuffle and all repeat modes')
  console.log(JSON.stringify({ result:'PASS', platform, engine, plainAndSynced:plain, layouts, actualDeckPlaybackRate:1.5 }))
} finally { await browser.close() }
